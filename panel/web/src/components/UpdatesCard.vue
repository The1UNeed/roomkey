<script setup lang="ts">
// 系统设置 → 更新: what runs now and what the newest release is, automatic
// updates in one window (hours and a time zone, from dropdowns), and the
// buttons to update the panel or every server now. The panel's own update
// goes in steps (worker/src/updates.ts): tasks.ts asks for the next one until
// it is done, whatever page is open; this one then reloads into the new panel.
import { computed, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { api, errorText } from '../api'
import { isRunning, panelUpdate, runAction, runPanelUpdate, tasksEnded, underWay, type PanelJob } from '../tasks'
import { confirmAction, toast } from '../ui'
import { t } from '../i18n'
import RkMark from './RkMark.vue'

type State = {
  auto: boolean; window: { start: number; end: number; tz: string }; local_hour: number; in_window: boolean
  panel: { version: string; agent_version: string; latest: null | { version: string; tag: string; published_at: string | null; notes_url: string }
    newer: boolean; checked_at: string; check_error: string | null; missing: string[]; job: PanelJob | null; repo: string }
  servers: { id: number; name: string; agent_version: string | null; stack_version: string | null; online: boolean; asked: boolean }[]
}
const st = ref<State | null>(null)
const form = reactive({ auto: false, start: 4, end: 6, tz: 'Asia/Shanghai' })
const busy = computed(() => panelUpdate.value?.running ? 'panel' : (['check', 'save', 'servers'] as const).find((k) => isRunning(`updates:${k}`)) ?? '')
const error = ref('')
function take(s: State) {
  st.value = s
  Object.assign(form, { auto: s.auto, start: s.window.start, end: s.window.end, tz: s.window.tz })
}
async function load() {
  try { take(await api<State>('/api/updates')) } catch (e) { error.value = errorText(e) }
}
onMounted(load)

const HOURS = Array.from({ length: 24 }, (_, h) => h)
const pad = (h: number) => `${String(h).padStart(2, '0')}:00`
// the zones people here use, and the browser's own
const ZONES = [...new Set([Intl.DateTimeFormat().resolvedOptions().timeZone, 'Asia/Shanghai', 'Asia/Hong_Kong', 'Asia/Taipei', 'Asia/Singapore',
  'Asia/Tokyo', 'Asia/Seoul', 'Pacific/Auckland', 'Australia/Sydney', 'Europe/London', 'Europe/Berlin', 'America/Los_Angeles', 'America/New_York', 'UTC'])]
// the window cannot start and end on the same hour: moving the start onto the end moves the end on
watch(() => form.start, (s) => { if (form.end === s) form.end = (s + 2) % 24 })
const dirty = computed(() => !!st.value && (form.auto !== st.value.auto || form.start !== st.value.window.start || form.end !== st.value.window.end || form.tz !== st.value.window.tz))
// the hour there now, for the zone picked (before it is saved too)
const hourIn = (tz: string) => { try { return Number(new Intl.DateTimeFormat('en-GB', { timeZone: tz, hour: '2-digit', hourCycle: 'h23' }).format(new Date())) } catch { return st.value?.local_hour ?? 0 } }
const nowHour = computed(() => hourIn(form.tz))
const nowInWindow = computed(() => form.start < form.end ? nowHour.value >= form.start && nowHour.value < form.end : nowHour.value >= form.start || nowHour.value < form.end)
const windowText = computed(() => `${pad(form.start)}–${pad(form.end)}${form.end < form.start ? t('（次日）') : ''}`)

async function save() {
  await runAction('updates:save', t('保存 {name}', { name: t('更新') }), async () => {
    error.value = ''
    try {
      take(await api<State>('/api/updates/settings', { method: 'PUT', body: JSON.stringify({ auto: form.auto, window: { start: form.start, end: form.end, tz: form.tz } }) }))
      toast(t('已保存'))
    } catch (e) { error.value = errorText(e) }
  })
}
async function check() {
  await runAction('updates:check', t('检查更新'), async () => {
    error.value = ''
    try { take(await api<State>('/api/updates/check', { method: 'POST' })) } catch (e) { error.value = errorText(e) }
  })
}

let alive = true
onUnmounted(() => { alive = false })
const job = computed(() => panelUpdate.value?.job ?? st.value?.panel.job ?? null)
// servers that can be asked now: online, and not being updated already
const updating = (s: { id: number }) => underWay('agent.update', s.id)
const ready = computed(() => st.value?.servers.filter((s) => s.online && !updating(s)) ?? [])
// only the list: a form being filled in keeps what was typed
watch(tasksEnded, async () => {
  try { const s = await api<State>('/api/updates'); if (st.value) st.value.servers = s.servers } catch { /* the list stays as it was */ }
})
async function updatePanel() {
  const l = st.value?.panel.latest
  if (!l || !(await confirmAction({ title: t('更新面板到 {v}', { v: l.version }), body: t('面板会下载新版本，上传到你的 Cloudflare 账号，再换上新代码。数据和设置都保留；换代码的一瞬间正在打开的页面会刷新。'), ok: t('更新') }))) return
  error.value = ''
  const j = await runPanelUpdate(l.version)
  if (panelUpdate.value?.error) error.value = panelUpdate.value.error
  // on another page by now: the ring offers the reload, so nothing typed there is lost
  else if (alive && j?.stage === 'done') { toast(t('面板已更新到 {v}，正在重新载入', { v: j.version })); setTimeout(() => location.reload(), 1500) }
}
async function updateServers() {
  const n = ready.value.length
  if (!(await confirmAction({ title: t('更新 {n} 台服务器', { n }), body: t('每台服务器会更新 roomkey 和 roomkey-agent，运行中的节点会短暂重启（几秒）。'), ok: t('全部更新') }))) return
  await runAction('updates:servers', t('更新所有服务器'), async () => {
    error.value = ''
    try {
      const r = await api<{ asked: number; already: number }>('/api/updates/servers', { method: 'POST' })
      toast(r.asked ? t('已通知 {n} 台服务器更新', { n: r.asked }) : r.already ? t('这些服务器已经在更新') : t('没有在线、需要更新的服务器'))
      await load()
    } catch (e) { error.value = errorText(e) }
  })
}
const ago = (iso: string) => { const m = Math.round((Date.now() - Date.parse(iso)) / 60000); return m < 1 ? t('刚刚') : m < 60 ? t('{n} 分钟前', { n: m }) : t('{n} 小时前', { n: Math.round(m / 60) }) }
</script>

<template>
  <div data-test="updates">
    <div class="hstack" style="margin-bottom: 12px">
      <span v-if="st?.panel.newer" class="badge accent" style="margin: 0" data-test="update-available">{{ t('有新版本 {v}', { v: st.panel.latest?.version ?? '' }) }}</span>
      <span v-else-if="st?.panel.latest" class="badge ok" style="margin: 0">{{ t('面板是最新版本') }}</span>
      <span v-if="st?.servers.length" class="badge warn" style="margin: 0">{{ t('{n} 台服务器待更新', { n: st.servers.length }) }}</span>
    </div>
    <div v-if="error" class="errors" data-test="updates-error">{{ error }}</div>
    <div v-if="!st" class="skeleton" style="height: 120px" />
    <template v-else>
      <div class="grid-2">
        <dl class="facts">
          <dt>{{ t('面板') }}</dt><dd>{{ st.panel.version }}<template v-if="st.panel.latest"> · {{ t('最新') }} <a :href="st.panel.latest.notes_url" target="_blank" rel="noopener noreferrer">{{ st.panel.latest.version }}</a></template></dd>
          <dt>{{ t('服务器') }}</dt><dd>roomkey-agent {{ st.panel.agent_version }}<template v-if="st.servers.length">{{ t('；待更新：') }}{{ st.servers.map((s) => s.name + (s.online ? '' : t('（离线）')) + (updating(s) ? t('（更新中）') : s.asked ? t('（已通知）') : '')).join(', ') }}</template><template v-else>{{ t('，全部已是最新') }}</template></dd>
          <dt>{{ t('上次检查') }}</dt><dd>{{ ago(st.panel.checked_at) }}<span v-if="st.panel.check_error" class="err-text">: {{ st.panel.check_error }}</span>
            · <button type="button" class="link-btn" :disabled="!!busy" data-test="update-check" @click="check">{{ busy === 'check' ? t('检查中…') : t('立即检查') }}</button></dd>
          <dt>{{ t('发布来源') }}</dt><dd><a :href="`https://github.com/${st.panel.repo}/releases`" target="_blank" rel="noopener noreferrer">github.com/{{ st.panel.repo }}</a></dd>
        </dl>
        <div>
          <label class="check" style="margin-bottom: 10px"><input v-model="form.auto" type="checkbox" data-test="update-auto"> <b>{{ t('在更新时段内自动更新') }}</b></label>
          <div class="update-window" :class="{ off: !form.auto }">
            <select v-model.number="form.start" class="select" data-test="update-start" :aria-label="t('开始')" :disabled="!form.auto">
              <option v-for="h in HOURS" :key="h" :value="h">{{ t('从 {h}', { h: pad(h) }) }}</option>
            </select>
            <select v-model.number="form.end" class="select" data-test="update-end" :aria-label="t('结束')" :disabled="!form.auto">
              <option v-for="h in HOURS" :key="h" :value="h" :disabled="h === form.start">{{ t('到 {h}', { h: pad(h) }) }}</option>
            </select>
            <select v-model="form.tz" class="select tz" data-test="update-tz" :aria-label="t('时区')" :disabled="!form.auto">
              <option v-for="z in ZONES" :key="z" :value="z">{{ z }}</option>
            </select>
          </div>
          <div v-if="form.auto" class="help">
            {{ t('每天 {w}（{tz}）之间：先更新面板，再逐台更新服务器（每 5 分钟最多 3 台）。现在那里是 {now}{inw}。', { w: windowText, tz: form.tz, now: pad(nowHour), inw: nowInWindow ? t('，在时段内') : '' }) }}
          </div>
          <div v-else class="help">{{ t('关着：有新版本时只在这里提示，由你点下面的按钮更新。') }}</div>
          <button class="btn primary" type="button" style="margin-top: 10px" :disabled="!dirty || !!busy" data-test="update-save" @click="save">{{ busy === 'save' ? t('保存中…') : t('保存') }}</button>
        </div>
      </div>

      <div v-if="st.panel.missing.length" class="notice warn" style="margin: 14px 0 0" data-test="update-missing">
        {{ t('面板还不能自己更新，缺：{m}。在部署面板的电脑上重新运行一键脚本、选「让面板自动更新」即可；服务器的自动更新不受影响。', { m: st.panel.missing.join(', ') }) }}
      </div>
      <div v-if="job && job.stage !== 'done'" class="notice" :class="job.stage === 'failed' ? 'err' : 'info'" style="margin: 14px 0 0" data-test="update-job">
        <template v-if="job.stage === 'failed'">{{ t('更新到 {v} 失败：{e}。面板仍是旧版本，可以再试一次。', { v: job.version, e: job.error ?? '' }) }}</template>
        <template v-else-if="job.stage === 'assets'">{{ t('正在更新到 {v}：上传文件 {a}/{b}…', { v: job.version, a: job.uploaded ?? 0, b: job.total ?? '?' }) }}</template>
        <template v-else>{{ t('正在更新到 {v}：换上新代码…', { v: job.version }) }}</template>
      </div>
      <div class="hstack" style="margin-top: 14px">
        <button class="btn" :class="{ primary: st.panel.newer }" type="button" :disabled="!st.panel.newer || !!st.panel.missing.length || !!busy" data-test="update-panel" @click="updatePanel">
          <RkMark v-if="busy === 'panel'" class="inline-mark" state="loading" mono decorative />{{ busy === 'panel' ? t('更新中…') : st.panel.newer ? t('立即更新面板到 {v}', { v: st.panel.latest?.version ?? '' }) : t('面板已是最新') }}
        </button>
        <button class="btn" type="button" :disabled="!ready.length || !!busy" data-test="update-servers" @click="updateServers">
          <RkMark v-if="busy === 'servers'" class="inline-mark" state="loading" mono decorative />{{ !ready.length && st.servers.some(updating) ? t('服务器更新中…') : t('更新所有服务器') }}
        </button>
      </div>
    </template>
  </div>
</template>
