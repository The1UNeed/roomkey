// Every text the pages show through t('…') has its English (locales/en.ts),
// and so do the texts picked at run time from the tables below.
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { EN } from './locales/en'
import { PROTOCOL_EN } from './locales/protocols'
import { PROTOCOLS, EXIT_FIELDS, REALITY_TARGETS, ENGINE_LABELS } from '../../shared/protocols'
import { RULE_PROBLEM_ZH, RULES_EXAMPLE_ZH } from '../../shared/rules'

const ROOT = new URL('.', import.meta.url).pathname
function sources(dir = ROOT): string[] {
  return readdirSync(dir).flatMap((f) => {
    const p = join(dir, f)
    if (statSync(p).isDirectory()) return f === 'locales' ? [] : sources(p)
    return /\.(vue|ts)$/.test(f) && !f.endsWith('.test.ts') ? [p] : []
  })
}
const unescape = (s: string) => s.replace(/\\n/g, '\n').replace(/\\'/g, "'")
const literal = (src: string) => [...src.matchAll(/\bt\(\s*'((?:[^'\\]|\\.)*)'/g)].map((m) => unescape(m[1]))
const zhValues = (src: string) => [...src.matchAll(/'((?:[^'\\]|\\.)*[一-龥](?:[^'\\]|\\.)*)'/g)].map((m) => unescape(m[1]))
const read = (f: string) => readFileSync(join(ROOT, f), 'utf8')
/** the object or array literal that follows `name` in `src` (brackets matched) */
function block(src: string, name: string): string {
  const at = src.indexOf(name)
  if (at < 0) throw new Error(`${name} not found`)
  const open = src.slice(at).search(/[{[]/) + at
  let depth = 0
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{' || src[i] === '[') depth++
    else if (src[i] === '}' || src[i] === ']') { if (--depth === 0) return src.slice(open, i + 1) }
  }
  return src.slice(open)
}

describe('English for every text', () => {
  it('every t() in the pages', () => {
    const missing = sources().flatMap((f) => literal(readFileSync(f, 'utf8')).filter((k) => !(k in EN)).map((k) => `${f.slice(ROOT.length)}: ${k}`))
    expect(missing).toEqual([])
  })

  it('the texts picked at run time', () => {
    const tables = [
      ...zhValues(read('audit.ts')), ...zhValues(block(read('tasks.ts'), 'const TASK_ZH: Record<string, string> =')),
      ...zhValues(block(read('api.ts'), 'NODE_STATUS_ZH')), ...zhValues(block(read('api.ts'), 'USER_STATE_ZH')),
      ...zhValues(block(read('views/Servers.vue'), 'STATUS_ZH')),
      ...zhValues(block(read('components/NodeDialog.vue'), 'const REASONS')),
      ...['USAGE', 'LEVEL', 'FACTOR', 'DETAIL', 'STATUS', 'SVC_NAME'].flatMap((n) => zhValues(block(read('components/IpCheckDialog.vue'), `const ${n}:`))),
      ...zhValues(block(read('views/Subscriptions.vue'), 'const formats')), ...zhValues(block(read('views/Settings.vue'), 'const IPCHECK_DBS')),
      ...zhValues(block(read('views/Audit.vue'), 'const categories')), ...zhValues(block(read('App.vue'), 'const pages')),
      ...zhValues(block(read('App.vue'), 'THEME_LABEL')),
      ...zhValues(block(read('components/RkMark.vue'), 'const MARK_LABEL')),
      ...zhValues(block(read('imports.ts'), 'return [')),
      ...Object.values(RULE_PROBLEM_ZH), RULES_EXAMPLE_ZH,
      '全部', '正常', '已暂停', '在线', '其他', '周一', '周二', '周三', '周四', '周五', '周六', '周日',
      '只在机密里', '保存在数据库里', '机密里也有了', '机密和数据不一致',
    ]
    expect(tables.length).toBeGreaterThan(100)
    expect([...new Set(tables)].filter((k) => !(k in EN))).toEqual([])
  })

  it('the node form’s protocol texts', () => {
    const fields = [...PROTOCOLS.flatMap((p) => p.variants.flatMap((v) => [v.label, ...v.fields.flatMap((f) => [f.label, f.help, f.tip, f.placeholder, ...(f.options ?? []).flatMap((o) => [o.label, o.note])])])),
      ...EXIT_FIELDS.flatMap((f) => [f.label, f.help, ...(f.options ?? []).map((o) => o.label)]), ...REALITY_TARGETS.flatMap((x) => [x.label, x.note]), ...Object.values(ENGINE_LABELS)]
    const zh = [...new Set(fields.filter((s): s is string => !!s && /[一-龥]/.test(s)))]
      // "日本（JP）": the country is translated, its code kept
      .map((s) => s.replace(/^(.+)（[A-Z]{2}）$/, '$1'))
    expect(zh.filter((s) => !(s in PROTOCOL_EN))).toEqual([])
  })
})
