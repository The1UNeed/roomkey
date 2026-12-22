// Routing rules: a named rule set the admin writes once, in one simple form,
// and gives to users and shared subscriptions. Each client gets the portable
// rules in its own syntax at {{rules}}. Clash also gets PROCESS-NAME, literal
// +. domains and MATCH.
//
//   DOMAIN-SUFFIX,netflix.com,PROXY
//   DOMAIN,login.example.com,DIRECT
//   DOMAIN-KEYWORD,ads,REJECT
//   IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
//   GEOIP,JP,PROXY
//
// PROXY is the template's main group (roomkey's own: "roomkey"). Every value is checked to a narrow pattern: it is
// written into YAML, JSON and conf files, so nothing else may reach them.

export const RULE_TYPES = ['DOMAIN', 'DOMAIN-SUFFIX', 'DOMAIN-KEYWORD', 'IP-CIDR', 'IP-CIDR6', 'GEOIP', 'PROCESS-NAME', 'MATCH'] as const
export type RuleType = (typeof RULE_TYPES)[number]
type PortableType = Exclude<RuleType, 'PROCESS-NAME' | 'MATCH'>
export const RULE_POLICIES = ['PROXY', 'DIRECT', 'REJECT'] as const
export type RulePolicy = (typeof RULE_POLICIES)[number]
export type Rule = { type: RuleType; value: string; policy: RulePolicy; noResolve: boolean }

/** What a new rule set starts from (the page shows it in its language). */
export const RULES_EXAMPLE_ZH = '# 一行一条：类型,值,策略。策略：PROXY（走代理）、DIRECT（直连）、REJECT（拦截）\n# 写在前面的先匹配；没匹配到的照模板里的规则走\nDOMAIN-SUFFIX,netflix.com,PROXY\nDOMAIN-SUFFIX,bilibili.com,DIRECT\nDOMAIN-KEYWORD,adservice,REJECT\nDOMAIN,login.example.com,DIRECT\nIP-CIDR,192.168.0.0/16,DIRECT,no-resolve\nGEOIP,JP,PROXY\n'

export const MAX_RULES = 10_000
export const MAX_RULES_CHARS = 500_000

export type RuleProblemCode = 'fields' | 'type' | 'value' | 'policy' | 'option' | 'match' | 'too_many' | 'too_long'
export type RuleProblem = { line: number; code: RuleProblemCode; text: string }

/** What each problem says, in Chinese; {n} is the line, {v} what was written there. */
export const RULE_PROBLEM_ZH: Record<RuleProblemCode, string> = {
  fields: '第 {n} 行：写成 类型,值,策略（例如 DOMAIN-SUFFIX,netflix.com,PROXY）',
  type: '第 {n} 行：没有 {v} 这种规则，可用 DOMAIN、DOMAIN-SUFFIX、DOMAIN-KEYWORD、IP-CIDR、IP-CIDR6、GEOIP、PROCESS-NAME、MATCH',
  match: '第 {n} 行：MATCH 只写一次，放在最后，例如 MATCH,PROXY',
  value: '第 {n} 行：{v} 不是有效的值',
  policy: '第 {n} 行：策略 {v} 不认识，可用 PROXY、DIRECT、REJECT',
  option: '第 {n} 行：最后一项只能是 no-resolve（只用于 IP-CIDR、IP-CIDR6、GEOIP）',
  too_many: '规则太多：最多 {v} 条',
  too_long: '规则内容太长：最多 {v} 个字符',
}

/** A problem as a sentence; `tr` translates the Chinese pattern first (the page passes t). */
export function ruleProblemText(p: RuleProblem, tr: (zh: string, vars: Record<string, string | number>) => string = fill): string {
  return tr(RULE_PROBLEM_ZH[p.code], { n: p.line, v: p.text })
}
function fill(zh: string, vars: Record<string, string | number>): string {
  return zh.replace(/\{(\w+)\}/g, (m, k: string) => (k in vars ? String(vars[k]) : m))
}

const LABEL = '[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?'
const DOMAIN_RE = new RegExp(`^(?=.{1,253}$)(?:${LABEL}\\.)*${LABEL}$`)
const KEYWORD_RE = /^[a-z0-9_.-]{1,64}$/

export function ipv4(s: string): boolean {
  const parts = s.split('.')
  return parts.length === 4 && parts.every((p) => /^\d{1,3}$/.test(p) && Number(p) <= 255 && (p === '0' || !p.startsWith('0')))
}
export function ipv6(s: string): boolean {
  if (!/^[0-9a-f:]+$/.test(s) || !s.includes(':')) return false
  const halves = s.split('::')
  if (halves.length > 2) return false
  const groups = halves.map((h) => (h ? h.split(':') : []))
  if (groups.some((g) => g.some((x) => !/^[0-9a-f]{1,4}$/.test(x)))) return false
  const n = groups.reduce((a, g) => a + g.length, 0)
  return halves.length === 2 ? n < 8 : n === 8
}
function cidr(s: string, v6: boolean): string | null {
  const [ip, len, extra] = s.split('/')
  if (extra !== undefined) return null
  const max = v6 ? 128 : 32
  if (!(v6 ? ipv6(ip) : ipv4(ip))) return null
  if (len === undefined) return `${ip}/${max}`
  return /^\d{1,3}$/.test(len) && Number(len) <= max ? `${ip}/${Number(len)}` : null
}

// the countries sing-geoip has a rule set for (ISO codes; a code without one stops a
// sing-box profile from starting, so it is refused here)
const GEOIP_CODES = new Set((
  'AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ ' +
  'BR BS BT BW BY BZ CA CD CF CG CH CI CK CL CM CN CO CR CU CV CW CY CZ DE DJ DK DM DO DZ EC ' +
  'EE EG ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GT GU GW GY HK ' +
  'HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA ' +
  'LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW ' +
  'MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PR PS PT PW PY QA ' +
  'RE RO RS RU RW SA SB SC SD SE SG SI SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TG TH TJ TK ' +
  'TL TM TN TO TR TT TV TW TZ UA UG US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW'
).split(' '))

/** The value of a rule, normalised, or null when it is not one. */
function cleanValue(type: Exclude<RuleType, 'MATCH'>, raw: string): string | null {
  const v = raw.trim().toLowerCase()
  switch (type) {
    // Mihomo compares DOMAIN literally, even if the value starts with "+.".
    case 'DOMAIN': return DOMAIN_RE.test(v.replace(/^\+\./, '')) ? v : null
    case 'DOMAIN-SUFFIX': {
      const s = v.replace(/^\*?\./, '')
      return DOMAIN_RE.test(s) ? s : null
    }
    case 'DOMAIN-KEYWORD': return KEYWORD_RE.test(v) ? v : null
    case 'PROCESS-NAME': return /^[a-z0-9_][a-z0-9_.%+ -]{0,254}$/i.test(raw) ? raw : null
    case 'IP-CIDR': return cidr(v, false)
    case 'IP-CIDR6': return cidr(v, true)
    case 'GEOIP': {
      const cc = v === 'uk' ? 'GB' : v.toUpperCase() // the United Kingdom's ISO code is GB
      return GEOIP_CODES.has(cc) ? cc : null
    }
  }
}

/** A rule set's text, read: its rules, and what is wrong with it (nothing, for a good one). */
export function parseRules(body: string): { rules: Rule[]; problems: RuleProblem[] } {
  const rules: Rule[] = []
  const problems: RuleProblem[] = []
  if (body.length > MAX_RULES_CHARS) return { rules, problems: [{ line: 0, code: 'too_long', text: String(MAX_RULES_CHARS) }] }
  let header = false
  body.split(/\r?\n/).forEach((raw, i) => {
    let line = raw.trim()
    if (!line || line.startsWith('#') || line.startsWith('//') || line.startsWith(';')) return
    // Also accept a pasted Clash rules list. Only read scalar lines, never
    // arbitrary YAML (a whole subscription can contain credentials).
    if (line === 'rules:' && !header && !rules.length) { header = true; return }
    if (/^-\s/.test(line)) line = line.slice(1).trim().replace(/^(["'])(.*)\1$/, '$2')
    const n = i + 1
    const f = line.split(',').map((x) => x.trim())
    let type = f[0].toUpperCase() as RuleType
    if (rules.at(-1)?.type === 'MATCH' || (type === 'MATCH' && f.length !== 2)) {
      problems.push({ line: n, code: 'match', text: line }); return
    }
    if ((type !== 'MATCH' && f.length < 3) || f.length > 4 || f.some((x) => !x)) { problems.push({ line: n, code: 'fields', text: line }); return }
    if (!RULE_TYPES.includes(type)) { problems.push({ line: n, code: 'type', text: f[0] }); return }
    if (type === 'IP-CIDR' && f[1].includes(':')) type = 'IP-CIDR6'
    const value = type === 'MATCH' ? '' : cleanValue(type, f[1])
    if (value === null) { problems.push({ line: n, code: 'value', text: f[1] }); return }
    const target = type === 'MATCH' ? f[1] : f[2]
    const policy = target.toUpperCase() as RulePolicy
    if (!RULE_POLICIES.includes(policy)) { problems.push({ line: n, code: 'policy', text: target }); return }
    let noResolve = false
    if (f.length === 4) {
      if (f[3].toLowerCase() !== 'no-resolve' || !['IP-CIDR', 'IP-CIDR6', 'GEOIP'].includes(type)) {
        problems.push({ line: n, code: 'option', text: f[3] }); return
      }
      noResolve = true
    }
    rules.push({ type, value, policy, noResolve })
  })
  if (rules.length > MAX_RULES) problems.push({ line: 0, code: 'too_many', text: String(MAX_RULES) })
  return { rules, problems }
}

// ── in each client's syntax ──────────────────────────────────────────────────
export type RuleFormat = 'clash' | 'stash' | 'singbox' | 'surge' | 'quanx' | 'loon' | 'shadowrocket'

/** The proxy group PROXY means in roomkey's own templates. */
export const PROXY_GROUP = 'roomkey'

const QX_TYPE: Record<PortableType, string> = {
  'DOMAIN': 'host', 'DOMAIN-SUFFIX': 'host-suffix', 'DOMAIN-KEYWORD': 'host-keyword',
  'IP-CIDR': 'ip-cidr', 'IP-CIDR6': 'ip6-cidr', 'GEOIP': 'geoip',
}
const SB_FIELD: Record<Exclude<PortableType, 'GEOIP'>, string> = {
  'DOMAIN': 'domain', 'DOMAIN-SUFFIX': 'domain_suffix', 'DOMAIN-KEYWORD': 'domain_keyword', 'IP-CIDR': 'ip_cidr', 'IP-CIDR6': 'ip_cidr',
}

/** sing-box's tag for a country's IP rule set (SagerNet/sing-geoip). */
export const geoipTag = (cc: string) => `geoip-${cc.toLowerCase()}`

/**
 * The rules in one client's syntax, one line each (sing-box: one route rule
 * object each, without the comma between them). Rules next to each other with
 * the same kind and policy share one sing-box object.
 */
export function ruleLines(format: RuleFormat, rules: Rule[], proxy = PROXY_GROUP): string[] {
  if (format === 'clash') return rules.map((r) => {
    const policy = r.policy === 'PROXY' ? proxy : r.policy
    return r.type === 'MATCH' ? `- MATCH,${policy}` : `- ${r.type},${r.value},${policy}${r.noResolve ? ',no-resolve' : ''}`
  })
  const portable = rules.filter((r): r is Rule & { type: PortableType } =>
    r.type !== 'MATCH' && r.type !== 'PROCESS-NAME' && !(r.type === 'DOMAIN' && r.value.startsWith('+.')))
  if (format === 'singbox') return singboxRules(portable, proxy)
  return portable.map((r) => {
    if (format === 'quanx') {
      const policy = r.policy === 'PROXY' ? proxy : r.policy.toLowerCase()
      return `${QX_TYPE[r.type]}, ${r.type === 'GEOIP' ? r.value.toLowerCase() : r.value}, ${policy}`
    }
    // Shadowrocket's IP-CIDR takes IPv6 too
    const policy = r.policy === 'PROXY' ? proxy : r.policy
    const type = format === 'shadowrocket' && r.type === 'IP-CIDR6' ? 'IP-CIDR' : r.type
    const line = `${type},${r.value},${policy}${r.noResolve ? ',no-resolve' : ''}`
    return format === 'stash' ? `- ${line}` : line
  })
}

function singboxRules(rules: (Rule & { type: PortableType })[], proxy: string): string[] {
  const out: { key: string; field: string; values: Set<string>; policy: RulePolicy }[] = []
  for (const r of rules) {
    const field = r.type === 'GEOIP' ? 'rule_set' : SB_FIELD[r.type]
    const value = r.type === 'GEOIP' ? geoipTag(r.value) : r.value
    const key = `${field}|${r.policy}`
    const last = out[out.length - 1]
    if (last?.key === key) last.values.add(value)
    else out.push({ key, field, values: new Set([value]), policy: r.policy })
  }
  return out.map((g) => JSON.stringify({
    [g.field]: [...g.values],
    ...(g.policy === 'REJECT' ? { action: 'reject' } : { outbound: g.policy === 'DIRECT' ? 'direct' : proxy }),
  }))
}

/** The countries whose sing-box IP rule set the rules use. */
export const geoipCountries = (rules: Rule[]) => [...new Set(rules.filter((r) => r.type === 'GEOIP').map((r) => r.value))]
