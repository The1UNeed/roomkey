// Routing: the named rule sets (shared/rules.ts reads and writes their text),
// and what a user or a shared subscription routes with — a rule set and, per
// client format, a template of the admin's own. A rule set reaches a client
// through its template's {{rules}} line, so one set works in every client.
//
// None of this reaches a server: a change is in the next subscription update,
// so nothing here queues a task.

import type { Context, Hono } from 'hono'
import type { Env } from './index'
import type { Deps } from './roomkey'
import { parseRules, ruleProblemText, type Rule } from '../../shared/rules'
import { FORMAT_LABELS, TEMPLATE_FORMATS, type TemplateFormat } from './templates'

type C = Context<{ Bindings: Env }>
type App = Hono<{ Bindings: Env }>

export type RuleSetRow = { id: number; name: string; body: string; created_at: string; updated_at: string | null }

/** A rule set's rules (none when it is gone: it was deleted while a subscription was being built). */
export async function rulesOf(env: Env, id: number | null | undefined): Promise<Rule[]> {
  if (!id) return []
  const row = await env.DB.prepare('SELECT body FROM rule_sets WHERE id = ?').bind(id).first<{ body: string }>()
  return row ? parseRules(row.body).rules : []
}

/** The body of the template chosen for a format, or null for the built-in one. */
export async function chosenTemplate(env: Env, choicesJson: string | null | undefined, format: string): Promise<string | null> {
  if (!(TEMPLATE_FORMATS as string[]).includes(format)) return null
  const id = (JSON.parse(choicesJson || '{}') as Record<string, unknown>)[format]
  if (!Number.isInteger(id)) return null
  const row = await env.DB.prepare('SELECT body FROM templates WHERE id = ? AND format = ?').bind(id, format).first<{ body: string }>()
  return row?.body ?? null
}

/** Template choices, checked: format → one of the admin's templates of that format. A string says what is wrong. */
export async function cleanTemplateChoices(env: Env, raw: unknown): Promise<Record<string, number> | string> {
  const out: Record<string, number> = {}
  if (!raw || typeof raw !== 'object') return out
  for (const [format, id] of Object.entries(raw as Record<string, unknown>)) {
    if (!(TEMPLATE_FORMATS as string[]).includes(format)) return `没有这种格式：${format}`
    if (id === null || id === '' || id === 'builtin') continue   // the built-in template
    const row = Number.isInteger(id)
      ? await env.DB.prepare('SELECT id FROM templates WHERE id = ? AND format = ?').bind(id, format).first()
      : null
    if (!row) return `${FORMAT_LABELS[format as TemplateFormat]} 模板不存在`
    out[format] = id as number
  }
  return out
}

/** A rule set choice, checked: null (none) or a rule set that exists. A string says what is wrong. */
export async function cleanRuleSetId(env: Env, raw: unknown): Promise<number | null | string> {
  if (raw === null || raw === '' || raw === 0) return null
  const id = Number(raw)
  if (!Number.isInteger(id) || id < 1) return '分流规则：选一个规则集，或不用'
  return (await env.DB.prepare('SELECT 1 FROM rule_sets WHERE id = ?').bind(id).first()) ? id : '分流规则：这个规则集不存在了，刷新页面再选'
}

/** What is wrong with a rule set as entered, or nothing. */
function ruleSetProblems(name: string, body: string): string[] {
  const out: string[] = []
  if (!name.trim() || name.trim().length > 48) out.push('规则集名称：1-48 个字符')
  const { rules, problems } = parseRules(body)
  out.push(...problems.slice(0, 20).map((p) => ruleProblemText(p)))
  if (problems.length > 20) out.push(`还有 ${problems.length - 20} 处问题`)
  if (!problems.length && !rules.length) out.push('规则：至少写一条')
  return out
}

export function registerRoutingRoutes(app: App, deps: Pick<Deps, 'audit' | 'fail' | 'idOf'>) {
  const { audit, fail, idOf } = deps
  const bad = (c: C, errors: string[]) => c.json(fail('invalid', errors.join('；'), { errors }), 400)
  const getRuleSet = (env: Env, id: unknown) => {
    const n = idOf(id)
    return n === null ? Promise.resolve(null) : env.DB.prepare('SELECT * FROM rule_sets WHERE id = ?').bind(n).first<RuleSetRow>()
  }

  // every rule set, with how many users and subscriptions route with it
  app.get('/api/rule-sets', async (c) => {
    const [sets, users, subs] = await c.env.DB.batch([
      c.env.DB.prepare('SELECT * FROM rule_sets ORDER BY name, id'),
      c.env.DB.prepare('SELECT rule_set_id AS id, COUNT(*) AS n FROM users WHERE rule_set_id IS NOT NULL GROUP BY rule_set_id'),
      c.env.DB.prepare('SELECT rule_set_id AS id, COUNT(*) AS n FROM subscriptions WHERE rule_set_id IS NOT NULL GROUP BY rule_set_id'),
    ])
    const count = (rows: unknown[]) => new Map((rows as { id: number; n: number }[]).map((r) => [r.id, r.n]))
    const u = count(users.results), s = count(subs.results)
    return c.json((sets.results as RuleSetRow[]).map((r) => ({ ...r, rules: parseRules(r.body).rules.length, users: u.get(r.id) ?? 0, subscriptions: s.get(r.id) ?? 0 })))
  })

  app.post('/api/rule-sets', async (c) => {
    const b = await c.req.json<{ name?: unknown; body?: unknown }>().catch(() => null)
    const name = typeof b?.name === 'string' ? b.name.trim() : ''
    const body = typeof b?.body === 'string' ? b.body : ''
    const problems = ruleSetProblems(name, body)
    if (problems.length) return bad(c, problems)
    const r = await c.env.DB.prepare('INSERT INTO rule_sets (name, body) VALUES (?, ?)').bind(name, body).run()
    await audit(c.env, 'ruleset.add', name)
    return c.json(await getRuleSet(c.env, r.meta.last_row_id), 201)
  })

  app.put('/api/rule-sets/:id', async (c) => {
    const rs = await getRuleSet(c.env, c.req.param('id'))
    if (!rs) return c.json(fail('not_found', '没有这个规则集'), 404)
    const b = await c.req.json<{ name?: unknown; body?: unknown }>().catch(() => null)
    const name = typeof b?.name === 'string' ? b.name.trim() : rs.name
    const body = typeof b?.body === 'string' ? b.body : rs.body
    const problems = ruleSetProblems(name, body)
    if (problems.length) return bad(c, problems)
    await c.env.DB.prepare(`UPDATE rule_sets SET name = ?, body = ?, updated_at = datetime('now') WHERE id = ?`).bind(name, body, rs.id).run()
    await audit(c.env, 'ruleset.update', name)
    return c.json(await getRuleSet(c.env, rs.id))
  })

  // whoever routed with it goes back to no rules of their own, in the same batch
  app.delete('/api/rule-sets/:id', async (c) => {
    const rs = await getRuleSet(c.env, c.req.param('id'))
    if (!rs) return c.json(fail('not_found', '没有这个规则集'), 404)
    await c.env.DB.batch([
      c.env.DB.prepare('UPDATE users SET rule_set_id = NULL WHERE rule_set_id = ?').bind(rs.id),
      c.env.DB.prepare('UPDATE subscriptions SET rule_set_id = NULL WHERE rule_set_id = ?').bind(rs.id),
      c.env.DB.prepare('DELETE FROM rule_sets WHERE id = ?').bind(rs.id),
    ])
    await audit(c.env, 'ruleset.delete', rs.name)
    return c.body(null, 204)
  })
}
