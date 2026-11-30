// What is under way, shared by every page: the servers' tasks
// (worker/src/tasks.ts), the panel's own update and the requests the pages
// make. The ring in the corner (TaskDock.vue) shows it. Every request that
// changes something goes through runAction() (actions.test.ts checks); a
// button is disabled while isRunning(), underWay() or inProgress() says so.
// AGENTS.md has the rules.
import { computed, ref } from 'vue'
import { api, errorText, parseTime } from './api'
import { t } from './i18n'
import { toast } from './ui'

export type TaskStatus = 'queued' | 'running' | 'installing' | 'done' | 'failed'
export type PanelTask = {
  id: number; kind: string; status: TaskStatus; error: string | null; created_at: string
  server_id: number; server: string; online: number; node_id: number | null; node: string | null
}

// ── one request ──────────────────────────────────────────────────────────────
/** Requests under way; `slow` ones have taken long enough to be shown. */
export const actions = ref<{ key: string; title: string; slow: boolean }[]>([])
const SLOW_MS = 1000

/** Whether a request with this key is under way, whatever page started it. */
export const isRunning = (key: string) => actions.value.some((x) => x.key === key)

/**
 * Runs a request that changes something, one at a time per key: while one is
 * under way another with its key does nothing (undefined). The key names what
 * is changed ("user:3"), so two different changes to it do not cross either.
 * It is kept here, not in the component: closing a dialog does not lose it.
 * Ask for confirmation first, and call this with the answer.
 */
export async function runAction<T>(key: string, title: string, run: () => Promise<T>): Promise<T | undefined> {
  if (isRunning(key)) return undefined
  actions.value.push({ key, title, slow: false })
  const timer = setTimeout(() => { actions.value = actions.value.map((x) => (x.key === key ? { ...x, slow: true } : x)) }, SLOW_MS)
  try {
    return await run()
  } finally {
    clearTimeout(timer)
    actions.value = actions.value.filter((x) => x.key !== key)
  }
}

// ── one task ─────────────────────────────────────────────────────────────────
export const isActive = (x: PanelTask) => x.status !== 'done' && x.status !== 'failed'
/** Waiting for a server that is offline. (One installing restarts: its wait has an end.) */
export const isStalled = (x: PanelTask) => isActive(x) && !x.online && x.status !== 'installing'
export const isMoving = (x: PanelTask) => isActive(x) && !isStalled(x)

/** How far along a task is, 0 to 1: the steps it has reported, never a guess from the clock. */
export function taskProgress(x: PanelTask): number {
  if (!isActive(x)) return 1
  if (x.status === 'queued') return 0
  if (x.kind !== 'agent.update') return 1 / 2
  return x.status === 'running' ? 1 / 3 : 2 / 3
}

export const TASK_ZH: Record<string, string> = {
  'agent.update': '更新 {server}', 'agent.leave': '移除 {server}', status: '诊断 {server}',
  'check.run': '检测 {server} 的 IP', 'reality.probe': '从 {server} 探测网站',
  'node.add': '安装节点 {node}', 'standalone.install': '安装节点 {node}', 'node.update': '修改节点 {node}',
  'node.delete': '删除节点 {node}', 'standalone.remove': '删除节点 {node}', 'traffic.reset': '重置节点 {node} 的流量',
  'traffic.set': '设置节点 {node} 的流量限额', 'traffic.report': '刷新 {server} 的流量',
  'user.sync': '下发用户到 {server}', 'local.code': '发送 {server} 的本机页面代码',
}
export const taskTitle = (x: PanelTask) => t(TASK_ZH[x.kind] ?? x.kind, { server: x.server, node: x.node ?? x.server })

export function taskDetail(x: PanelTask): string {
  if (isStalled(x)) return t('{server} 离线，恢复连接后继续', { server: x.server })
  switch (x.status) {
    case 'queued': return t('等 {server} 下次同步', { server: x.server })
    case 'running': return t('正在 {server} 上执行', { server: x.server })
    case 'installing': return t('正在安装，等它报告新版本')
    case 'failed': return x.error === 'no_new_version' ? t('10 分钟内没有报告新版本。确认服务器在线后再试一次') : x.error || t('失败')
    case 'done':
      if (x.kind === 'agent.leave') return t('已移除')
      if (x.kind !== 'agent.update') return t('已完成')
      return x.error === 'unchanged' ? t('版本没有变化，可能已经是最新') : t('已更新')
  }
}

// ── the list ─────────────────────────────────────────────────────────────────
/**
 * The list after an answer: what is under way, and how the tasks in `asked`
 * ended. One asked about and not in the answer went with its server, which is
 * how a removal ends. Tasks that had ended stay until they are cleared, or
 * the same thing is started again.
 */
export function mergeTasks(before: PanelTask[], fresh: PanelTask[], asked: Set<number>): PanelTask[] {
  const byId = new Map(fresh.map((x) => [x.id, x]))
  const kept = before.flatMap((x): PanelTask[] => {
    if (!isActive(x)) return [x]
    const now = byId.get(x.id)
    // a deleted node's name is only known from before
    if (now) return [{ ...now, node: now.node ?? x.node }]
    if (!asked.has(x.id)) return [x]
    return x.kind === 'agent.leave' ? [{ ...x, status: 'done', error: null }] : []
  })
  const known = new Set(before.map((x) => x.id))
  const started = fresh.filter((x) => !known.has(x.id) && isActive(x))
  const again = (x: PanelTask) => started.some((y) => y.kind === x.kind && y.server_id === x.server_id && y.node_id === x.node_id)
  return [...kept.filter((x) => isActive(x) || !again(x)), ...started]
}

export const tasks = ref<PanelTask[]>([])
/** Goes up when a task ends: pages that show its result load again. */
export const tasksEnded = ref(0)

let asking = 0, taken = 0
export async function refreshTasks() {
  const turn = ++asking
  const asked = tasks.value.filter(isActive).map((x) => x.id)
  let fresh: PanelTask[]
  try { fresh = await api<PanelTask[]>(`/api/tasks?follow=${asked.join(',')}`) } catch { return }   // the next poll tries again
  if (turn < taken) return   // a later question has been answered already
  taken = turn
  const was = new Set(tasks.value.filter(isActive).map((x) => x.id))
  tasks.value = mergeTasks(tasks.value, fresh, new Set(asked))
  const ended = tasks.value.filter((x) => was.has(x.id) && !isActive(x))
  for (const x of ended) {
    // a user list that failed goes again every few minutes: the ring says so, once is enough
    if (x.status === 'failed' && x.kind !== 'user.sync') toast(`${taskTitle(x)}: ${taskDetail(x)}`, 'err')
    else if (x.status === 'done' && x.kind === 'agent.update') toast(x.error === 'unchanged' ? `${taskTitle(x)}: ${taskDetail(x)}` : t('{name} 已更新完成', { name: x.server }), x.error ? 'info' : 'ok')
  }
  if (ended.length) tasksEnded.value++
}

/** Whether this kind of task is under way for a server (or one of its nodes). */
export const underWay = (kind: string, serverId: number, nodeId: number | null = null) =>
  tasks.value.some((x) => x.kind === kind && x.server_id === serverId && x.node_id === nodeId && isActive(x))

const recent = (x: PanelTask) => Date.now() - (parseTime(x.created_at)?.getTime() ?? 0) < 15 * 60_000
/**
 * As underWay, but only while it can be expected to end: not for a server that
 * is offline, nor after 15 minutes. For a way out (强制移除), which must not
 * be used on something that is working, and must be there when it is stuck.
 */
export const inProgress = (kinds: string[], serverId: number, nodeId: number | null = null) =>
  tasks.value.some((x) => kinds.includes(x.kind) && x.server_id === serverId && x.node_id === nodeId && isMoving(x) && recent(x))
export const anyUnderWay = (kind: string) => tasks.value.some((x) => x.kind === kind && isMoving(x))

/** Worth asking about every few seconds. One that has gone on for long is asked about less often. */
export const tasksBusy = computed(() => tasks.value.some((x) => isMoving(x) && recent(x)))

export function clearTasks(which: (x: PanelTask) => boolean) {
  tasks.value = tasks.value.filter((x) => isActive(x) || !which(x))
}
export function resetTasks() {
  taken = ++asking   // an answer still on its way belongs to the session that ended
  tasks.value = []
}

// ── the panel updating itself ────────────────────────────────────────────────
export type PanelJob = { version: string; stage: 'assets' | 'script' | 'done' | 'failed'; error?: string; uploaded?: number; total?: number; finished_at?: string }
/** The update this tab is running or has run. It goes on while other pages are open. */
export const panelUpdate = ref<{ running: boolean; version: string; job: PanelJob | null; error: string } | null>(null)

/** Runs the panel's update, one step per request, until it is done. */
export async function runPanelUpdate(version: string): Promise<PanelJob | null> {
  if (panelUpdate.value?.running) return null   // its own lock: it is many requests, with its own line in the list
  panelUpdate.value = { running: true, version, job: null, error: '' }
  const state = panelUpdate.value
  try {
    state.job = await api<PanelJob>('/api/updates/panel', { method: 'POST' })
    while (state.job.stage === 'assets' || state.job.stage === 'script') {
      const next = await api<PanelJob>('/api/updates/panel/step', { method: 'POST' })
      // no further: another tab (or the cron) is on this step
      if (JSON.stringify(next) === JSON.stringify(state.job)) await new Promise((r) => setTimeout(r, 2000))
      state.job = next
    }
    if (state.job.stage === 'failed') state.error = state.job.error ?? t('更新失败')
  } catch (e) {
    state.error = errorText(e)
  } finally {
    state.running = false
  }
  return state.job
}

/** Files uploaded, then the code swapped in (the last tenth). */
export function panelProgress(job: PanelJob | null): number {
  if (!job) return 0
  if (job.stage === 'assets') return job.total ? 0.9 * Math.min(1, (job.uploaded ?? 0) / job.total) : 0
  return job.stage === 'script' ? 0.9 : 1
}
