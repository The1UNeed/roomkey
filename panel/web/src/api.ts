// Calls the panel's own API (/api/*), same origin, and the types it answers with.
import { lang, locale, t } from './i18n'

export class ApiError extends Error {
  constructor(message: string, public errors: string[] = [], public status = 0) {
    super(message)
  }
}

export async function api<T = unknown>(path: string, init: RequestInit = {}): Promise<T> {
  const r = await fetch(path, {
    ...init,
    headers: { 'content-type': 'application/json', ...(init.headers as Record<string, string> | undefined) },
  })
  // something may be on its way to a server now: the task ring looks (TaskDock.vue)
  if (r.ok && init.method && init.method !== 'GET') window.dispatchEvent(new Event('roomkey:changed'))
  if (r.status === 204) return undefined as T
  // the session ended (expired, signed out elsewhere, the password changed): back to the sign-in page
  if (r.status === 401 && path !== '/api/login') window.dispatchEvent(new Event('roomkey:signed-out'))
  const body = await r.json().catch(() => ({}))
  if (!r.ok) throw new ApiError(body?.error?.message ?? `HTTP ${r.status}`, body?.error?.errors ?? [], r.status)
  return body as T
}

/** The message to show for a failed call: the list of problems, or the one message. */
export const errorText = (e: unknown) =>
  e instanceof ApiError && e.errors.length ? e.errors.join('；') : e instanceof Error ? e.message : String(e)

export type ServerStatus = 'pending' | 'online' | 'offline' | 'leaving'
export type Server = {
  id: number; name: string; status: ServerStatus
  hostname: string | null; agent_version: string | null; stack_version: string | null; leave_error: string | null
  /** the roomkey-agent release the panel expects; a server reporting another can be upgraded */
  agent_latest?: string
  note: string; last_seen: string | null; created_at: string; status_at: string | null
  node_count: number; traffic_used: number
  /** the cores that count each user's traffic there (JSON list; null: not said yet, Xray only) */
  metered_cores?: string | null
  /** where the agent last synced from, and that network (Cloudflare's view) */
  last_ip: string | null; last_ipv4: string | null; asn: number | null; country: string | null
  /** roomkey: the host name kept on the server's IPv4 address, and why users did not reach it */
  dns_name: string | null; dns_ip: string | null; dns_error: string | null; users_error: string | null
}

export type NodeStatus = 'waiting' | 'queued' | 'applied' | 'failed' | 'deleting'

/** A node as the list has it (no settings: GET /api/nodes/:id has those). */
export type PanelNode = {
  id: number; server_id: number; protocol: string; variant: string; engine: string; core_protocol: string
  name: string; address: string; port: number; public_port: number | null; traffic_limit_gb: number
  labels: string[]; status: NodeStatus
  last_error: string | null; created_at: string; has_link: boolean
  /** shares the public 443 by SNI; fixed when the node is created */
  mount_443: boolean
  /** the name in clients; '' = the server's flag and "<server>-<name>" */
  display_name: string
  traffic_used: number; traffic_paused: boolean; traffic_at: string | null; reset_day: number
  params?: Record<string, unknown>
}

export type Subscription = {
  id: number; name: string; labels: string[]; url: string; last_used: string | null; created_at: string
  /** format → one of the user's templates (absent: the built-in one) */
  templates: Record<string, number>
  /** the rule set it routes with (null: none) */
  rule_set_id: number | null
}

/** A named rule set (shared/rules.ts), with how many rules it has and who routes with it. */
export type RuleSet = {
  id: number; name: string; body: string; created_at: string; updated_at: string | null
  rules: number; users: number; subscriptions: number
}

export type Template = { id: number; name: string; format: string; body: string; created_at: string; updated_at: string | null }
export type Templates = {
  formats: Record<string, string>
  builtin: { format: string; name: string; body: string }[]
  custom: Template[]
}

export type AuditEntry = { id: number; at: string; actor: string; action: string; target: string; detail: string }

export const GB = 1024 ** 3

/** 1536 → "1.5 KB" */
export function formatBytes(n: number): string {
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB']
  let v = Math.max(0, n || 0), i = 0
  while (v >= 1024 && i < units.length - 1) { v /= 1024; i++ }
  return `${i ? v.toFixed(v < 10 ? 2 : 1) : v} ${units[i]}`
}

/**
 * The UTC day this month's counts started on ("2026-10-01"), when every node
 * resets on the same day of the month; null when they differ or there are no
 * nodes. (Each server resets at midnight in its own time zone, so the day can
 * be a few hours off.) The days before it in a chart are last month's.
 */
export function cycleStart(resetDays: number[], now = new Date()): string | null {
  const days = [...new Set(resetDays)]
  if (days.length !== 1) return null
  const y = now.getUTCFullYear(), m = now.getUTCMonth()
  return new Date(Date.UTC(y, now.getUTCDate() >= days[0] ? m : m - 1, days[0])).toISOString().slice(0, 10)
}

/** D1's "2026-09-15 08:00:00" (UTC) or an ISO time → a Date */
export function parseTime(t: string | null | undefined): Date | null {
  if (!t) return null
  const d = new Date(/[TZ]/.test(t) ? t : t.replace(' ', 'T') + 'Z')
  return Number.isNaN(d.getTime()) ? null : d
}

/** → local time */
export function localTime(v: string | null | undefined): string {
  const d = parseTime(v)
  return d ? d.toLocaleString(locale(), { hour12: false }) : v ? String(v) : '—'
}

/** → "3 分钟前" / "3 min ago", "2 天后" / "in 2 days" */
export function ago(v: string | null | undefined): string {
  const d = parseTime(v)
  if (!d) return '—'
  const s = Math.round((Date.now() - d.getTime()) / 1000)
  const a = Math.abs(s), past = s >= 0
  if (a < 45) return past ? t('刚刚') : t('马上')
  const [n, unit] = a < 3600 ? [Math.round(a / 60), 'm'] : a < 86400 ? [Math.round(a / 3600), 'h'] : [Math.round(a / 86400), 'd']
  if (lang.value === 'zh') return `${n} ${unit === 'm' ? '分钟' : unit === 'h' ? '小时' : '天'}${past ? '前' : '后'}`
  const word = unit === 'm' ? 'min' : unit === 'h' ? (n === 1 ? 'hour' : 'hours') : (n === 1 ? 'day' : 'days')
  return past ? `${n} ${word} ago` : `in ${n} ${word}`
}

const NODE_STATUS_ZH: Record<string, string> = {
  waiting: '待安装', queued: '下发中', applied: '运行中', failed: '失败', deleting: '删除中', pending: '等待出口', deleted: '已删除',
}
export const nodeStatus = (s: string) => t(NODE_STATUS_ZH[s] ?? s)

// ── roomkey: users ───────────────────────────────────────────────────────────
export type UserState = 'active' | 'disabled' | 'expired' | 'over_quota' | 'devices' | 'not_started'
export type UserAccess = { kind: 'all' | 'label' | 'node'; value: string }
export type PanelUser = {
  id: number; name: string; note: string; enabled: boolean; state: UserState; state_label: string
  expires_at: string | null; first_use_days: number | null; first_used_at: string | null
  quota_total_bytes: number | null; used_total_bytes: number
  reset_period: 'daily' | 'weekly' | 'monthly' | 'never'; reset_day: number; period_start: string | null; period_end: string | null
  device_limit: number; unmetered: boolean; blocked_until: string | null; blocked_reason: string | null
  last_sub_at: string | null; created_at: string
  access: UserAccess[]
  /** synced: that server has this user's current credentials (its nodes are in the subscription) */
  servers: { server_id: number; name: string; quota_bytes: number | null; used_bytes: number; nodes: number; synced: boolean; paused_here: boolean }[]
  online: number
  /** of the nodes they get: how many do not count their traffic, and how many count it by sampling (mihomo) */
  unmetered_nodes: number; sampled_nodes: number
  /** routing: the rule set they get (null: none), and their own template per format */
  rule_set_id: number | null; templates: Record<string, number>
  /** the detail only */
  subscription?: string
  daily?: { day: string; bytes: number }[]
  online_ips?: { server: string; ips: string[] }[]
}
/** A UTC time from the panel ("YYYY-MM-DD HH:MM:SS") as its Beijing date: the panel's days are Beijing days. */
export function beijingDate(v: string | null | undefined): string {
  if (!v) return ''
  if (/^\d{4}-\d{2}-\d{2}$/.test(v)) return v   // already a date
  const ms = Date.parse(v.replace(' ', 'T') + (/[TZ+]/.test(v.slice(10)) ? '' : 'Z'))
  return Number.isNaN(ms) ? v : new Date(ms + 8 * 3600_000).toISOString().slice(0, 10)
}
export const USER_STATE_CLASS: Record<UserState, string> = {
  active: 'ok', disabled: 'pending', expired: 'err', over_quota: 'err', devices: 'err', not_started: 'pending',
}
const USER_STATE_ZH: Record<UserState, string> = {
  active: '正常', disabled: '已停用', expired: '已过期', over_quota: '流量用完', devices: '设备超限', not_started: '未开始',
}
export const userState = (s: UserState) => t(USER_STATE_ZH[s] ?? s)

/**
 * Each user's colour, the same on every chart and list: the categorical slots
 * in order of the users' ids (oldest first), so a user keeps theirs whatever
 * is filtered or sorted. Past the eighth there is no new hue: the rest share
 * the neutral one and fold into "others" on the charts.
 */
export const SERIES_SLOTS = 8
export function userSlots(ids: number[]): Map<number, number> {
  const m = new Map<number, number>()
  ;[...ids].sort((a, b) => a - b).forEach((id, i) => m.set(id, i < SERIES_SLOTS ? i + 1 : 0))
  return m
}
/** a slot's colour as a CSS value (0: the neutral one) */
export const slotColor = (slot: number | undefined) => (slot ? `var(--series-${slot})` : 'var(--series-other)')

/** Today as the panel counts days (Beijing). */
export const beijingToday = () => new Date(Date.now() + 8 * 3600_000).toISOString().slice(0, 10)
/** The last `n` Beijing days, oldest first. */
export function lastDays(n: number): string[] {
  const out: string[] = []
  for (let i = n - 1; i >= 0; i--) out.push(new Date(Date.now() + 8 * 3600_000 - i * 86_400_000).toISOString().slice(0, 10))
  return out
}
/** "11-28" / "28 Nov" */
export function shortDay(day: string): string {
  const d = new Date(`${day}T00:00:00Z`)
  return lang.value === 'zh' ? day.slice(5) : d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' })
}
/** "周五" / "Fri" */
export function weekday(day: string): string {
  const d = new Date(`${day}T00:00:00Z`)
  return lang.value === 'zh' ? `周${'日一二三四五六'[d.getUTCDay()]}` : d.toLocaleDateString('en-GB', { weekday: 'short', timeZone: 'UTC' })
}
