// What is on its way to the servers: the list behind the pages' task ring
// (GET /api/tasks), and the rule that the same thing is never queued twice.
//
// A task is queued, running (handed to the server) and then done or failed.
// agent.update has one more step. roomkey-agent answers it before it starts (the
// upgrade replaces the process that would answer), so that answer makes it
// "installing". It is done when the server reports a new version, and it ends
// by itself when none arrives in time, so a failed upgrade can be tried again.
import type { Context, Hono } from 'hono'
import { encrypt } from './crypto'
import type { Env } from './index'

/** The states of a task that has not ended. */
export const ACTIVE = `('queued', 'running', 'installing')`
/** How long an update may take to show a new version: roomkey-agent replaced, or only roomkey. */
const INSTALL_MINUTES = 10
const SAME_AGENT_MINUTES = 3
// how an update without a new version ended (codes: the page has the words)
const UNCHANGED = 'unchanged'
const NO_NEW_VERSION = 'no_new_version'

/**
 * The tasks an admin starts, or waits for: the task ring shows them. Every
 * kind the Worker queues is here or in BACKGROUND (tasks.test.ts checks).
 */
export const SHOWN = ['agent.update', 'agent.leave', 'status', 'check.run', 'reality.probe', 'local.code', 'user.sync',
  'node.add', 'node.update', 'node.delete', 'standalone.install', 'standalone.remove', 'traffic.set', 'traffic.reset', 'traffic.report']
/** Tasks nobody starts or waits for. */
export const BACKGROUND = ['node.export']

/**
 * A task, unless the same kind is already under way for that server (and
 * node): checked by the insert itself, so two clicks at once queue one.
 * `meta.changes` is 0 when there was one.
 */
export async function taskOnceStmt(env: Env, serverId: number, nodeId: number | null, task: Record<string, unknown>) {
  const kind = task.kind as string
  return env.DB.prepare(`INSERT INTO tasks (server_id, node_id, kind, payload_enc) SELECT ?, ?, ?, ?
      WHERE NOT EXISTS (SELECT 1 FROM tasks WHERE server_id = ? AND status IN ${ACTIVE} AND kind = ? AND node_id IS ?)`)
    .bind(serverId, nodeId, kind, await encrypt(env.TOKEN_KEY, JSON.stringify({ ...task, uid: crypto.randomUUID() })), serverId, kind, nodeId)
}

/** Queues a task once: its id, or null when the same one is already under way. */
export async function enqueueOnce(env: Env, serverId: number, nodeId: number | null, task: Record<string, unknown>): Promise<number | null> {
  const { meta } = await (await taskOnceStmt(env, serverId, nodeId, task)).run()
  return meta.changes > 0 ? Number(meta.last_row_id) : null
}

type Versions = { agent: string | null; stack: string | null }

/**
 * Whether these versions mean an update has finished. A new roomkey-agent is
 * its last step. A new roomkey alone is the end only when roomkey-agent was
 * current already: otherwise its replacement is still to come.
 */
export function updateFinished(before: Versions, now: Versions, agentVersion: string): boolean {
  if (now.agent !== null && now.agent !== before.agent) return true
  return now.stack !== null && now.stack !== before.stack && now.agent === agentVersion
}

/**
 * Ends a server's update once its new version is in: to run in one batch with
 * saving that version (nothing on any other sync).
 */
export function finishUpdateStmts(env: Env, serverId: number, before: Versions, now: Versions, agentVersion: string): D1PreparedStatement[] {
  if (!updateFinished(before, now, agentVersion)) return []
  return [env.DB.prepare(`UPDATE tasks SET status = 'done', error = NULL, finished_at = datetime('now')
      WHERE server_id = ? AND status = 'installing'`).bind(serverId)]
}

/**
 * Ends the updates that showed no new version in time. With roomkey-agent
 * current there may have been nothing to install ("unchanged"); one that is
 * still old did not update. Starts from servers so the index on (server_id,
 * status) is used rather than reading a week of tasks.
 */
export async function endOverdueUpdates(env: Env, agentVersion: string) {
  const end = (current: boolean) => env.DB.prepare(
    `UPDATE tasks SET status = ?, error = ?, finished_at = datetime('now')
      WHERE id IN (SELECT t.id FROM servers s CROSS JOIN tasks t ON t.server_id = s.id AND t.status = 'installing'
        WHERE (s.agent_version IS ?) = ? AND t.claimed_at < datetime('now', ?))`)
    .bind(current ? 'done' : 'failed', current ? UNCHANGED : NO_NEW_VERSION, agentVersion, current ? 1 : 0,
      `-${current ? SAME_AGENT_MINUTES : INSTALL_MINUTES} minutes`)
  await env.DB.batch([end(true), end(false)])
}

export type TaskDeps = {
  idOf: (v: unknown) => number | null
  syncInterval: (env: Env) => number
  agentVersion: string
}

export function registerTaskRoutes(app: Hono<{ Bindings: Env }>, deps: TaskDeps) {
  // Everything under way, and the tasks the page saw under way before
  // (?follow=1,2): how those ended. One that is gone went with its server.
  app.get('/api/tasks', async (c: Context<{ Bindings: Env }>) => {
    await endOverdueUpdates(c.env, deps.agentVersion)
    const follow = (c.req.query('follow') ?? '').split(',').map(deps.idOf).filter((id): id is number => id !== null)
    const online = `COALESCE(s.last_seen >= datetime('now', '-${deps.syncInterval(c.env) * 3} seconds'), 0)`
    // a user list the server answered but did not take (users_error) has failed
    const refused = `t.kind = 'user.sync' AND t.status = 'done' AND s.users_error IS NOT NULL`
    const columns = `t.id, t.kind, CASE WHEN ${refused} THEN 'failed' ELSE t.status END AS status,
      CASE WHEN ${refused} THEN s.users_error ELSE t.error END AS error,
      t.created_at, t.server_id, t.node_id, s.name AS server, ${online} AS online, n.name AS node`
    // user lists are kept for every server that is offline, however long: those
    // are not shown, except to a page that saw one on its way (it stays, waiting)
    const shown = `t.kind IN (${SHOWN.map((k) => `'${k}'`).join(', ')}) AND (t.kind != 'user.sync' OR ${online})`
    const [active, followed] = await c.env.DB.batch([
      c.env.DB.prepare(`SELECT ${columns} FROM servers s CROSS JOIN tasks t ON t.server_id = s.id AND t.status IN ${ACTIVE}
          LEFT JOIN nodes n ON n.id = t.node_id WHERE ${shown} ORDER BY t.id`),
      c.env.DB.prepare(`SELECT ${columns} FROM tasks t JOIN servers s ON s.id = t.server_id LEFT JOIN nodes n ON n.id = t.node_id
          WHERE t.id IN (SELECT value FROM json_each(?)) AND (t.status NOT IN ${ACTIVE} OR (t.kind = 'user.sync' AND NOT ${online})) ORDER BY t.id`).bind(JSON.stringify(follow)),
    ])
    return c.json([...active.results, ...followed.results])
  })
}
