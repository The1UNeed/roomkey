<script setup lang="ts">
// 用户: everyone with a key — their state, the last two weeks at a glance,
// this period against their limit, expiry and devices. A row opens the
// person's sheet (also reached as #/users?u=<id> from the overview).
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { api, beijingDate, errorText, formatBytes, lastDays, slotColor, USER_STATE_CLASS, userSlots, userState, type PanelNode, type PanelUser, type Server } from '../api'
import { t } from '../i18n'
import { toast, usePoll } from '../ui'
import Icon from '../components/Icon.vue'
import Fob from '../components/Fob.vue'
import Sparkline from '../components/Sparkline.vue'
import UserDialog from '../components/UserDialog.vue'
import UserSheet from '../components/UserSheet.vue'

const users = ref<PanelUser[]>([])
const servers = ref<Server[]>([])
const nodes = ref<PanelNode[]>([])
const recent = ref<Map<number, number[]>>(new Map())
const loaded = ref(false)
const query = ref('')
const filter = ref<'all' | 'active' | 'paused' | 'online'>('all')
const dialog = ref<{ user: PanelUser | null } | null>(null)
const openId = ref<number | null>(null)
const sheet = ref<InstanceType<typeof UserSheet> | null>(null)
const SPARK = 14
let days = lastDays(SPARK)

async function load() {
  try {
    const [u, s, n, tr] = await Promise.all([
      api<PanelUser[]>('/api/users'), api<Server[]>('/api/servers'), api<PanelNode[]>('/api/nodes'),
      api<{ rows: { user_id: number; day: string; bytes: number }[] }>(`/api/users/traffic?days=${SPARK}`)])
    users.value = u; servers.value = s; nodes.value = n
    days = lastDays(SPARK)   // a page left open past midnight moves on
    const m = new Map<number, number[]>()
    for (const r of tr.rows) {
      const i = days.indexOf(r.day)
      if (i < 0) continue
      const v = m.get(r.user_id) ?? days.map(() => 0)
      v[i] += r.bytes
      m.set(r.user_id, v)
    }
    recent.value = m
  } catch (e) {
    toast(errorText(e), 'err')
  } finally {
    loaded.value = true
  }
}
usePoll(load, 30000)

// #/users?u=3 opens that person; #/users?new=1 the new-user form
function readQuery() {
  const q = new URLSearchParams(location.hash.split('?')[1] ?? '')
  const id = Number(q.get('u'))
  openId.value = Number.isInteger(id) && id > 0 ? id : null
  if (q.get('new')) { dialog.value = { user: null }; history.replaceState(null, '', '#/users') }
}
onMounted(() => { load(); readQuery(); addEventListener('hashchange', readQuery) })
onUnmounted(() => removeEventListener('hashchange', readQuery))
const open = (u: PanelUser) => { location.hash = `#/users?u=${u.id}` }
const closeSheet = () => { history.replaceState(null, '', '#/users'); openId.value = null }

const slots = computed(() => userSlots(users.value.map((u) => u.id)))
const colorOf = (id: number) => slotColor(slots.value.get(id))
const PAUSED = ['over_quota', 'expired', 'devices']
const shown = computed(() => {
  const q = query.value.trim().toLowerCase()
  return users.value.filter((u) => (!q || u.name.includes(q) || u.note.toLowerCase().includes(q)) &&
    (filter.value === 'all' || (filter.value === 'active' && u.state === 'active') ||
      (filter.value === 'paused' && (PAUSED.includes(u.state) || u.state === 'disabled')) || (filter.value === 'online' && u.online > 0)))
})
const counts = computed(() => ({
  all: users.value.length,
  active: users.value.filter((u) => u.state === 'active').length,
  paused: users.value.filter((u) => PAUSED.includes(u.state) || u.state === 'disabled').length,
  online: users.value.filter((u) => u.online > 0).length,
}))
const FILTERS = [['all', '全部'], ['active', '正常'], ['paused', '已暂停'], ['online', '在线']] as const
const pct = (u: PanelUser) => (u.quota_total_bytes ? Math.min(100, Math.round((u.used_total_bytes / u.quota_total_bytes) * 100)) : 0)
const daysLeft = (u: PanelUser) => u.expires_at ? Math.ceil((Date.parse(u.expires_at.replace(' ', 'T') + 'Z') - Date.now()) / 86_400_000) : null
const expiryText = (u: PanelUser) => u.expires_at ? beijingDate(u.expires_at) : u.first_use_days ? t('首次使用后 {n} 天', { n: u.first_use_days }) : t('长期')
const recentOf = (u: PanelUser) => recent.value.get(u.id) ?? days.map(() => 0)
const recentTotal = (u: PanelUser) => recentOf(u).reduce((a, v) => a + v, 0)

function saved(u: PanelUser) {
  dialog.value = null
  load()
  if (openId.value === u.id) sheet.value?.reload()
  else open(u)
}
</script>

<template>
  <div class="page-head">
    <div><h1>{{ t('用户') }}</h1>
      <p>{{ t('每人一个订阅链接，在分到的节点上用同一套密钥。流量、期限或设备数到了，会自动暂停。') }}</p></div>
    <button class="btn primary" type="button" data-test="user-new" @click="dialog = { user: null }"><Icon name="plus" />{{ t('新建用户') }}</button>
  </div>

  <div class="toolbar">
    <input v-model="query" class="input search" type="search" :placeholder="t('搜索用户名或备注')" data-test="user-search">
    <div class="segmented" role="radiogroup">
      <button v-for="[id, label] in FILTERS" :key="id" type="button" role="radio" :aria-checked="filter === id" :class="{ on: filter === id }"
              :data-test="`user-filter-${id}`" @click="filter = id">{{ t(label) }} <span class="faint">{{ counts[id] }}</span></button>
    </div>
  </div>

  <div class="table-wrap">
    <table class="cards">
      <thead><tr>
        <th>{{ t('用户') }}</th><th>{{ t('状态') }}</th><th>{{ t('最近 14 天') }}</th><th>{{ t('本周期') }}</th>
        <th>{{ t('到期') }}</th><th class="num">{{ t('设备') }}</th><th class="actions"><span class="sr-only">{{ t('操作') }}</span></th>
      </tr></thead>
      <tbody>
        <tr v-for="u in shown" :key="u.id" class="clickable" :data-test="`user-${u.name}`" @click="open(u)">
          <td><span class="who"><Fob :color="colorOf(u.id)" /><b>{{ u.name }}</b></span>
            <span v-if="u.note" class="sub" style="padding-left: 19px">{{ u.note }}</span></td>
          <td>
            <span class="status" :class="USER_STATE_CLASS[u.state]"><span class="dot" />{{ userState(u.state) }}</span>
            <span v-if="u.blocked_reason && u.state === 'devices'" class="sub">{{ u.blocked_reason }}</span>
          </td>
          <td class="hide-phone" :data-label="t('最近 14 天')">
            <span class="hstack" style="gap: 10px; flex-wrap: nowrap"><Sparkline :values="recentOf(u)" :color="colorOf(u.id)" />
              <span class="small muted num">{{ formatBytes(recentTotal(u)) }}</span></span>
          </td>
          <td style="min-width: 170px" :data-label="t('本周期')">
            <span class="num">{{ formatBytes(u.used_total_bytes) }}</span><span class="faint small"> / {{ u.quota_total_bytes ? formatBytes(u.quota_total_bytes) : t('不限') }}</span>
            <div v-if="u.quota_total_bytes" class="meter" style="margin-top: 5px; max-width: 160px"><span :class="{ over: pct(u) >= 80, full: pct(u) >= 100 }" :style="{ width: `${pct(u)}%` }" /></div>
            <span v-else-if="u.period_end" class="sub">{{ t('{d} 重置', { d: u.period_end }) }}</span>
          </td>
          <td :data-label="t('到期')">
            {{ expiryText(u) }}
            <span v-if="daysLeft(u) !== null && daysLeft(u)! >= 0 && daysLeft(u)! <= 7" class="sub warn-text">{{ t('还剩 {n} 天', { n: daysLeft(u)! }) }}</span>
          </td>
          <td class="num" :data-label="t('设备')">{{ u.online }}<span v-if="u.device_limit" class="faint"> / {{ u.device_limit }}</span></td>
          <td class="actions" @click.stop>
            <span class="row-actions">
              <button class="btn small ghost" :data-test="`user-link-${u.name}`" @click="open(u)"><Icon name="link" />{{ t('链接') }}</button>
              <button class="btn small ghost" :data-test="`user-edit-${u.name}`" @click="dialog = { user: u }"><Icon name="edit" />{{ t('编辑') }}</button>
            </span>
          </td>
        </tr>
      </tbody>
    </table>
    <div v-if="!loaded" class="skeleton-rows"><div v-for="i in 3" :key="i" class="skeleton" style="height: 28px" /></div>
    <div v-else-if="users.length && !shown.length" class="empty" data-test="user-search-empty">{{ t('没有符合条件的用户。') }}</div>
    <div v-else-if="!users.length" class="empty">
      <svg class="big" viewBox="0 0 11 16" aria-hidden="true"><path d="M3.4 .5h4.2l2.9 3.1V14.5a1 1 0 0 1-1 1H1.5a1 1 0 0 1-1-1V3.6z" fill="none" stroke="var(--line-strong)" /><circle cx="5.5" cy="4.3" r="1.35" fill="none" stroke="var(--line-strong)" /></svg>
      <p>{{ t('还没有用户。新建一个，把订阅链接发给对方就能用。') }}</p>
      <button class="btn primary" @click="dialog = { user: null }"><Icon name="plus" />{{ t('新建用户') }}</button>
    </div>
  </div>

  <UserSheet v-if="openId" ref="sheet" :id="openId" :color="colorOf(openId)" @close="closeSheet" @edit="(u) => (dialog = { user: u })" @changed="load" />
  <UserDialog v-if="dialog" :user="dialog.user" :servers="servers" :nodes="nodes" @close="dialog = null" @saved="saved" />
</template>
