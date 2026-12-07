<script setup lang="ts">
// 概览: how much was used and by whom, and what needs a look. The opening
// figure is every node's traffic over the last 30 days (what the servers
// count, everyone included); the chart splits it by person, in their key
// colours. What no person accounts for — shared links, nodes that cannot
// count per user, people past the eighth colour — is "other", so the parts
// always add up to the whole.
import { computed, onMounted, ref } from 'vue'
import { api, beijingToday, errorText, formatBytes, lastDays, slotColor, SERIES_SLOTS, userSlots, userState, type PanelUser, type Server } from '../api'
import { joinList, t } from '../i18n'
import { toast, usePoll } from '../ui'
import StackedBars, { type StackSeries } from '../components/StackedBars.vue'
import Fob from '../components/Fob.vue'
import Icon from '../components/Icon.vue'
import RkMark from '../components/RkMark.vue'

const DAYS = 30
type UserTraffic = { days: number; today: string; rows: { user_id: number; name: string; day: string; bytes: number }[] }
type NodeTraffic = { daily: { day: string; bytes: number }[] }
type Overview = { problems: { type: 'node'; id: number; name: string; server: string; error: string | null }[] }
type Updates = { panel: { newer: boolean; latest: { version: string } | null }; servers: { name: string }[] }

const users = ref<PanelUser[]>([])
const servers = ref<Server[]>([])
const userTraffic = ref<UserTraffic | null>(null)
const nodeTraffic = ref<NodeTraffic | null>(null)
const overview = ref<Overview | null>(null)
const updates = ref<Updates | null>(null)
const loaded = ref(false)

async function load() {
  try {
    ;[users.value, servers.value, userTraffic.value, nodeTraffic.value, overview.value] = await Promise.all([
      api<PanelUser[]>('/api/users'), api<Server[]>('/api/servers'), api<UserTraffic>(`/api/users/traffic?days=${DAYS}`),
      api<NodeTraffic>(`/api/traffic?days=${DAYS}`), api<Overview>('/api/overview')])
  } catch (e) {
    toast(errorText(e), 'err')
  } finally {
    days.value = lastDays(DAYS)
    loaded.value = true
  }
  updates.value = await api<Updates>('/api/updates').catch(() => null)
}
onMounted(load)
usePoll(load, 60000)

// the window, moved on at each load: a page left open past midnight gets the new day
const days = ref(lastDays(DAYS))
const slots = computed(() => userSlots(users.value.map((u) => u.id)))

const series = computed<StackSeries[]>(() => {
  const byUser = new Map<number, number[]>()
  for (const r of userTraffic.value?.rows ?? []) {
    const i = days.value.indexOf(r.day)
    if (i < 0) continue
    const v = byUser.get(r.user_id) ?? days.value.map(() => 0)
    v[i] += r.bytes
    byUser.set(r.user_id, v)
  }
  const named: StackSeries[] = []
  const rest = days.value.map(() => 0)
  for (const u of [...users.value].sort((a, b) => a.id - b.id)) {
    const v = byUser.get(u.id)
    if (!v) continue
    const slot = slots.value.get(u.id) ?? 0
    if (slot) named.push({ key: `u${u.id}`, name: u.name, color: slotColor(slot), values: v })
    else v.forEach((b, i) => { rest[i] += b })
  }
  // every node's count, less what the people account for (never below zero:
  // the two are sampled a few minutes apart)
  const nodes = new Map((nodeTraffic.value?.daily ?? []).map((d) => [d.day, d.bytes]))
  days.value.forEach((d, i) => {
    const people = named.reduce((a, s) => a + s.values[i], 0) + rest[i]
    rest[i] += Math.max(0, (nodes.get(d) ?? 0) - people)
  })
  return rest.some((v) => v > 0) ? [...named, { key: 'other', name: t('其他'), color: slotColor(0), values: rest }] : named
})
const total = computed(() => series.value.reduce((a, s) => a + s.values.reduce((x, v) => x + v, 0), 0))
const today = computed(() => series.value.reduce((a, s) => a + (s.values[days.value.indexOf(beijingToday())] ?? 0), 0))
// everyone with use in the window, past the eighth colour too
const people = computed(() => new Set((userTraffic.value?.rows ?? []).filter((r) => r.bytes > 0 && days.value.includes(r.day)).map((r) => r.user_id)).size)
const online = computed(() => users.value.filter((u) => u.online > 0).length)
const serversOnline = computed(() => servers.value.filter((s) => s.status === 'online').length)
const otherNote = computed(() => series.value.some((s) => s.key === 'other')
  ? t('灰色是没有记到某个人名下的流量：共享订阅、sing-box / mihomo 运行的节点{more}。', { more: users.value.length > SERIES_SLOTS ? t('，以及第 9 位起的用户') : '' })
  : '')

// ── this period, person by person ────────────────────────────────────────────
const ranked = computed(() => [...users.value].sort((a, b) => b.used_total_bytes - a.used_total_bytes || a.name.localeCompare(b.name)))
const most = computed(() => Math.max(1, ...users.value.map((u) => u.used_total_bytes)))
const share = (u: PanelUser) => Math.min(100, (u.used_total_bytes / (u.quota_total_bytes || most.value)) * 100)

// ── what needs a look ────────────────────────────────────────────────────────
type Item = { kind: 'err' | 'warn' | 'info'; text: string; detail?: string; href: string }
const daysLeft = (u: PanelUser) => u.expires_at ? Math.ceil((Date.parse(u.expires_at.replace(' ', 'T') + 'Z') - Date.now()) / 86_400_000) : null
const attention = computed<Item[]>(() => {
  const out: Item[] = []
  for (const s of servers.value) {
    if (s.status === 'offline') out.push({ kind: 'err', text: t('{name} 离线', { name: s.name }), href: '#/servers' })
    if (s.users_error) out.push({ kind: 'warn', text: t('{name} 没有收下用户名单', { name: s.name }), detail: s.users_error, href: '#/servers' })
    if (s.dns_error) out.push({ kind: 'warn', text: t('{name} 的域名没跟上 IP', { name: s.name }), detail: s.dns_error, href: '#/servers' })
  }
  for (const p of overview.value?.problems ?? [])
    out.push({ kind: 'err', text: t('节点 {name} 出错', { name: `${p.server}/${p.name}` }), detail: p.error ?? '', href: '#/nodes' })
  for (const u of users.value) {
    if (['over_quota', 'expired', 'devices'].includes(u.state))
      out.push({ kind: 'warn', text: t('{name}：{state}', { name: u.name, state: userState(u.state) }), detail: u.blocked_reason ?? '', href: `#/users?u=${u.id}` })
    const d = daysLeft(u)
    if (u.state === 'active' && d !== null && d >= 0 && d <= 7)
      out.push({ kind: 'info', text: t('{name} 还剩 {n} 天到期', { name: u.name, n: d }), href: `#/users?u=${u.id}` })
  }
  const up = updates.value
  if (up?.panel.newer && up.panel.latest) out.push({ kind: 'info', text: t('面板有新版本 {v}', { v: up.panel.latest.version }), href: '#/settings' })
  if (up?.servers.length) out.push({ kind: 'info', text: t('{n} 台服务器可更新', { n: up.servers.length }), detail: joinList(up.servers.map((s) => s.name)), href: '#/settings' })
  return out
})
const ICON = { err: 'alert', warn: 'alert', info: 'info' } as const
</script>

<template>
  <section class="block" data-test="overview">
    <div v-if="!loaded" class="skeleton" style="height: 300px" />
    <template v-else>
      <div class="hero">
        <div class="hero-figure" data-test="hero-total">{{ formatBytes(total).split(' ')[0] }}<small>{{ formatBytes(total).split(' ')[1] }}</small></div>
        <div class="hero-text">
          {{ t('最近 30 天的流量。') }}
          <template v-if="people">{{ t('其中 {n} 个人有记录，', { n: people }) }}</template>{{ t('今天 {v}。', { v: formatBytes(today) }) }}
        </div>
        <div class="hero-side">
          <a class="figure" href="#/users" style="color: inherit; text-decoration: none"><span class="v">{{ online }}<span class="faint"> / {{ users.length }}</span></span><span class="l">{{ t('人在线') }}</span></a>
          <a class="figure" href="#/servers" style="color: inherit; text-decoration: none"><span class="v" data-test="online-count">{{ serversOnline }}<span class="faint"> / {{ servers.length }}</span></span><span class="l">{{ t('台服务器在线') }}</span></a>
        </div>
      </div>
      <StackedBars :days="days" :series="series" :height="230" test="overview-chart" />
      <p v-if="otherNote" class="help" style="margin-top: 8px">{{ otherNote }}</p>
    </template>
  </section>

  <div class="cols">
    <section class="block">
      <div class="block-head">
        <h2>{{ t('本周期各用户') }}</h2>
        <a class="small" href="#/users">{{ t('全部用户') }}</a>
      </div>
      <ul v-if="ranked.length" class="rows" data-test="ranked">
        <li v-for="u in ranked" :key="u.id">
          <a class="row rank-row" :href="`#/users?u=${u.id}`" :data-test="`rank-${u.name}`">
            <span class="who"><Fob :color="slotColor(slots.get(u.id))" /><b>{{ u.name }}</b>
              <span v-if="u.state !== 'active'" class="badge" :class="u.state === 'disabled' ? '' : 'warn'">{{ userState(u.state) }}</span></span>
            <span class="bar-track" :title="u.quota_total_bytes ? t('占总流量的 {p}%', { p: Math.round(share(u)) }) : t('不限流量')">
              <span class="bar-fill" :style="{ width: `${share(u)}%`, background: u.quota_total_bytes && share(u) >= 100 ? 'var(--err)' : slotColor(slots.get(u.id)) }" />
            </span>
            <span class="amount">{{ formatBytes(u.used_total_bytes) }}
              <span>{{ u.quota_total_bytes ? t('共 {v}', { v: formatBytes(u.quota_total_bytes) }) : t('不限') }}</span></span>
          </a>
        </li>
      </ul>
      <div v-else class="empty">
        <svg class="big" viewBox="0 0 11 16" aria-hidden="true"><path d="M3.4 .5h4.2l2.9 3.1V14.5a1 1 0 0 1-1 1H1.5a1 1 0 0 1-1-1V3.6z" fill="none" stroke="var(--line-strong)" /><circle cx="5.5" cy="4.3" r="1.35" fill="none" stroke="var(--line-strong)" /></svg>
        <p>{{ t('还没有用户。给每个朋友建一个，他们各拿一个订阅链接，用了多少都记在这里。') }}</p>
        <a class="btn primary" href="#/users?new=1"><Icon name="plus" />{{ t('新建用户') }}</a>
      </div>
    </section>

    <section class="block">
      <div class="block-head"><h2>{{ t('需要留意') }}</h2><span v-if="attention.length" class="muted">{{ t('{n} 项', { n: attention.length }) }}</span></div>
      <ul v-if="attention.length" class="rows" data-test="problems">
        <li v-for="(a, i) in attention" :key="i">
          <a class="row attention" :href="a.href">
            <span class="ico" :class="a.kind"><Icon :name="ICON[a.kind]" /></span>
            <span style="min-width: 0">{{ a.text }}<small v-if="a.detail" :title="a.detail">{{ a.detail }}</small></span>
            <Icon name="chevron" />
          </a>
        </li>
      </ul>
      <div v-else-if="loaded" class="all-clear"><Icon name="check" />{{ t('一切正常：服务器都在线，节点和用户都没有问题。') }}</div>

      <div class="block-head" style="margin-top: 30px"><h2>{{ t('服务器') }}</h2><a class="small" href="#/servers">{{ t('管理') }}</a></div>
      <ul v-if="servers.length" class="rows">
        <li v-for="s in servers" :key="s.id">
          <a class="row" href="#/servers" style="grid-template-columns: minmax(0, 1fr) auto">
            <span class="status" :class="s.status"><RkMark v-if="s.status === 'online'" class="status-mark" state="online" decorative /><span v-else class="dot" /><b style="color: var(--ink); font-weight: 550">{{ s.name }}</b>
              <span class="faint small">{{ t('{n} 个节点', { n: s.node_count }) }}</span></span>
            <span class="num small muted">{{ formatBytes(s.traffic_used) }}</span>
          </a>
        </li>
      </ul>
      <p v-else-if="loaded" class="muted small">{{ t('还没有服务器。') }} <a href="#/servers">{{ t('添加一台') }}</a></p>
    </section>
  </div>
</template>
