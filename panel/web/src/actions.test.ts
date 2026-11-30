// The rule in AGENTS.md ("Actions"), checked over the source: nothing that
// changes something can be started twice, and what the servers do is shown.
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { actions, isRunning, runAction, TASK_ZH } from './tasks'

const ROOT = new URL('.', import.meta.url).pathname
function sources(dir: string): string[] {
  return readdirSync(dir).flatMap((f) => {
    const p = join(dir, f)
    if (statSync(p).isDirectory()) return f === 'locales' ? [] : sources(p)
    return /\.(vue|ts)$/.test(f) && !/\.(test|d)\.ts$/.test(f) ? [p] : []
  })
}

// read, not imported: the pages' type check has no Workers types
const workerTasks = readFileSync(join(ROOT, '../../worker/src/tasks.ts'), 'utf8')
const list = (name: string) => {
  const m = new RegExp(`export const ${name} = \\[([^\\]]*)\\]`).exec(workerTasks)
  if (!m) throw new Error(`${name} not found`)
  return [...m[1].matchAll(/'([^']+)'/g)].map((x) => x[1])
}
const SHOWN = list('SHOWN'), BACKGROUND = list('BACKGROUND')

/** The requests that change something and are not inside a runAction(…) call. */
function unguarded(src: string): string[] {
  // what each runAction( call spans, to its closing bracket
  const spans = [...src.matchAll(/\brunAction(?:<[^>]*>)?\(/g)].map((m) => {
    let i = m.index + m[0].length
    for (let depth = 1; depth && i < src.length; i++) depth += src[i] === '(' ? 1 : src[i] === ')' ? -1 : 0
    return [m.index, i]
  })
  return [...src.matchAll(/\bmethod:(?!\s*'GET')\s*\S+/g)]
    .filter((m) => /\b(?:api|fetch)(?:<[\s\S]*?>)?\([^;]*$/.test(src.slice(Math.max(0, m.index - 400), m.index)))
    .filter((m) => !spans.some(([a, b]) => a < m.index && m.index < b))
    .map((m) => src.slice(0, m.index).split('\n').length + ': ' + m[0])
}

describe('every action', () => {
  it('goes through runAction (the panel’s own update has its own lock)', () => {
    const found = sources(ROOT).flatMap((f) => {
      let src = readFileSync(f, 'utf8')
      if (f.endsWith('/tasks.ts')) src = src.replace(/export async function runPanelUpdate[\s\S]*?\n}\n/, '')
      return unguarded(src).map((x) => `${f.slice(ROOT.length)}:${x}`)
    })
    expect(found).toEqual([])
  })

  it('…and the check sees one that does not', () => {
    const call = "api<{ id: number }>(`/api/x/${id}`, { method: 'POST' })"
    expect(unguarded(`async function f() { await ${call} }`)).toHaveLength(1)
    expect(unguarded(`const f = () => runAction('x', t('x'), () => ${call})\nasync function g() { await ${call} }`)).toHaveLength(1)
    expect(unguarded(`const f = () => runAction('x', t('x'), async () => { await ${call} })`)).toEqual([])
  })

  it('every kind of task the Worker queues is shown, or said to be background', () => {
    const worker = sources(join(ROOT, '../../worker/src')).map((f) => readFileSync(f, 'utf8')).join('\n')
    const kinds = [...new Set([...worker.matchAll(/\bkind: '([a-z]+\.[a-z]+|status)'/g)].map((m) => m[1]))]
    expect(kinds.length).toBeGreaterThan(12)
    expect(kinds.filter((k) => !SHOWN.includes(k) && !BACKGROUND.includes(k))).toEqual([])
  })

  it('every shown task has a title', () => {
    expect(SHOWN.filter((k) => !(k in TASK_ZH))).toEqual([])
  })
})

describe('runAction', () => {
  it('runs one at a time per key, and is free again after a failure', async () => {
    let end!: () => void, runs = 0
    const first = runAction('user:1', 'x', () => { runs++; return new Promise<string>((r) => { end = () => r('done') }) })
    expect(isRunning('user:1')).toBe(true)
    expect(await runAction('user:1', 'x', async () => { runs++ })).toBeUndefined()
    expect(await runAction('user:2', 'x', async () => 'other')).toBe('other')
    end()
    expect([await first, runs, isRunning('user:1')]).toEqual(['done', 1, false])
    await expect(runAction('user:1', 'x', async () => { throw new Error('no') })).rejects.toThrow('no')
    expect(actions.value).toEqual([])
  })
})
