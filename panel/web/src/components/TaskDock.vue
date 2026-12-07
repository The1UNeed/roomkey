<script setup lang="ts">
// The circle in the corner while something is under way: the mark in it
// circles and fills to how far along it all is (docs/DESIGN.md), and a click
// opens the list. Waiting for an offline server, it stands still with a clock.
// When everything went well it splashes, then leaves by itself a few seconds
// later. A failure shows a red key and stays until it is cleared.
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { ago } from '../api'
import { t } from '../i18n'
import { actions, clearTasks, isActive, isMoving, isStalled, panelProgress, panelUpdate, refreshTasks, resetTasks, taskDetail, taskProgress, tasks, tasksBusy, taskTitle } from '../tasks'
import { usePoll } from '../ui'
import Icon from './Icon.vue'
import RkMark from './RkMark.vue'
import { dockMark } from '../mark'

const { again } = usePoll(refreshTasks, 60000, () => tasksBusy.value)
watch(tasksBusy, again)   // the new pace starts now, not after the wait already set
onMounted(() => { refreshTasks(); addEventListener('roomkey:changed', refreshTasks) })
onUnmounted(() => { removeEventListener('roomkey:changed', refreshTasks); resetTasks() })

type Item = { key: string; title: string; detail: string; state: 'moving' | 'stalled' | 'done' | 'failed'; progress: number; since?: string; reload?: boolean }
const items = computed<Item[]>(() => {
  const list = tasks.value.map((x): Item => ({
    key: String(x.id), title: taskTitle(x), detail: taskDetail(x), progress: taskProgress(x), since: x.created_at,
    state: isMoving(x) ? 'moving' : isStalled(x) ? 'stalled' : x.status === 'failed' ? 'failed' : 'done',
  }))
  for (const a of actions.value) if (a.slow) list.unshift({ key: a.key, title: a.title, detail: t('正在处理'), state: 'moving', progress: 0 })
  const p = panelUpdate.value
  if (p) {
    const uploading = p.job?.stage === 'assets' && p.job.total
    list.unshift({
      key: 'panel', title: t('更新面板到 {v}', { v: p.version }), progress: p.running ? panelProgress(p.job) : 1,
      state: p.running ? 'moving' : p.error ? 'failed' : 'done', reload: !p.running && !p.error,
      detail: p.error || (!p.running ? t('已更新，重新载入后生效') : uploading ? t('上传文件 {a}/{b}', { a: p.job!.uploaded ?? 0, b: p.job!.total! })
        : p.job?.stage === 'script' ? t('换上新代码') : t('正在准备')),
    })
  }
  return list
})
const count = (state: Item['state']) => items.value.filter((x) => x.state === state).length
const moving = computed(() => count('moving'))
const failed = computed(() => count('failed'))
const stalled = computed(() => count('stalled'))
const done = computed(() => count('done'))
// what has failed, or cannot start yet, says nothing about how far the rest is
const progress = computed(() => {
  if (!moving.value && !failed.value && stalled.value) return 0   // all that is left is waiting: not nearly done
  const list = items.value.filter((x) => x.state === 'moving' || x.state === 'done')
  return list.length ? list.reduce((sum, x) => sum + x.progress, 0) / list.length : failed.value ? 1 : 0
})
const summary = computed(() => moving.value ? t('{n} 个任务进行中', { n: moving.value })
  : failed.value ? t('{n} 个任务失败', { n: failed.value })
  : stalled.value ? t('{n} 个任务在等服务器上线', { n: stalled.value }) : t('全部完成'))
const mood = computed(() => moving.value ? 'moving' : failed.value ? 'failed' : stalled.value ? 'stalled' : 'done')
const ICONS = { failed: 'alert', stalled: 'clock', done: 'check' } as const

const open = ref(false)
watch(() => items.value.length, (n) => { if (!n) open.value = false })
function clear() {
  clearTasks(() => true)
  if (!panelUpdate.value?.running) panelUpdate.value = null
}
let leave: ReturnType<typeof setTimeout> | undefined
watch([moving, done, open], () => {
  clearTimeout(leave)
  if (!moving.value && done.value && !open.value) leave = setTimeout(() => clearTasks((x) => x.status === 'done'), 6000)
})
const clearable = computed(() => tasks.value.some((x) => !isActive(x)) || (!!panelUpdate.value && !panelUpdate.value.running))

// toasts sit above the circle (and its list): --dock-h is the room it takes
const dock = ref<HTMLElement | null>(null)
const room = (px: number) => document.documentElement.style.setProperty('--dock-h', `${px}px`)
const sizes = new ResizeObserver(() => room(dock.value ? dock.value.offsetHeight + 10 : 0))
watch(dock, (el) => {
  sizes.disconnect()
  if (el) sizes.observe(el)
  else room(0)
}, { flush: 'post' })
onUnmounted(() => { clearTimeout(leave); sizes.disconnect(); room(0) })
const reload = () => location.reload()
</script>

<template>
  <div v-if="items.length" ref="dock" class="task-dock" @keydown.esc="open = false">
    <section v-if="open" id="task-list" class="task-card" :aria-label="t('任务')" data-test="task-list">
      <header>
        <b>{{ summary }}</b>
        <button v-if="clearable" type="button" class="link-btn" data-test="tasks-clear" @click="clear">{{ t('清除已结束的') }}</button>
      </header>
      <ul>
        <li v-for="x in items" :key="x.key" :class="x.state" :data-state="x.state" data-test="task">
          <RkMark v-if="x.state === 'moving'" state="progress" :progress="x.progress" decorative />
          <Icon v-else :name="ICONS[x.state]" />
          <div>
            <span class="task-title">{{ x.title }}</span>
            <span class="task-detail">{{ x.detail }}</span>
            <button v-if="x.reload" type="button" class="link-btn" @click="reload">{{ t('重新载入') }}</button>
          </div>
          <span v-if="x.since" class="task-since">{{ ago(x.since) }}</span>
        </li>
      </ul>
    </section>
    <button type="button" class="task-button" :class="mood" :aria-expanded="open" aria-controls="task-list"
            :aria-label="summary" :title="summary" data-test="tasks-toggle" @click="open = !open">
      <RkMark :state="dockMark(mood)" :progress="progress" decorative />
      <span v-if="mood === 'moving'" class="task-count">{{ moving }}</span>
    </button>
  </div>
</template>
