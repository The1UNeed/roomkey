import { describe, expect, it } from 'vitest'
import { MAX_RULES, MAX_RULES_CHARS, parseRules, ruleLines, ruleProblemText } from './rules'

const ok = (body: string) => {
  const r = parseRules(body)
  expect(r.problems).toEqual([])
  return r.rules
}

describe('a rule set', () => {
  it('reads every kind, ignoring comments and blank lines, normalised', () => {
    expect(ok(`# streaming through roomkey
domain-suffix, .Netflix.com , proxy
DOMAIN,login.example.com,DIRECT

// two IP ranges
IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
IP-CIDR,1.2.3.4,REJECT
IP-CIDR6,2001:db8::/32,PROXY
DOMAIN-KEYWORD,ads,REJECT
GEOIP,jp,PROXY
GEOIP,UK,DIRECT`)).toEqual([
      { type: 'DOMAIN-SUFFIX', value: 'netflix.com', policy: 'PROXY', noResolve: false },
      { type: 'DOMAIN', value: 'login.example.com', policy: 'DIRECT', noResolve: false },
      { type: 'IP-CIDR', value: '10.0.0.0/8', policy: 'DIRECT', noResolve: true },
      { type: 'IP-CIDR', value: '1.2.3.4/32', policy: 'REJECT', noResolve: false },
      { type: 'IP-CIDR6', value: '2001:db8::/32', policy: 'PROXY', noResolve: false },
      { type: 'DOMAIN-KEYWORD', value: 'ads', policy: 'REJECT', noResolve: false },
      { type: 'GEOIP', value: 'JP', policy: 'PROXY', noResolve: false },
      { type: 'GEOIP', value: 'GB', policy: 'DIRECT', noResolve: false },
    ])
  })

  it('says which line is wrong and why', () => {
    const { problems } = parseRules('DOMAIN,example.com\nURL-REGEX,^x,PROXY\nIP-CIDR,300.1.1.1/8,DIRECT\nDOMAIN,a.com,AI\nDOMAIN,a.com,PROXY,no-resolve\nIP-CIDR6,1.2.3.4/8,DIRECT')
    expect(problems.map((p) => [p.line, p.code])).toEqual([[1, 'fields'], [2, 'type'], [3, 'value'], [4, 'policy'], [5, 'option'], [6, 'value']])
    expect(ruleProblemText(problems[3])).toBe('第 4 行：策略 AI 不认识，可用 PROXY、DIRECT、REJECT')
  })

  it('lets nothing through that could break out of a YAML, JSON or conf line', () => {
    for (const v of ['a.com"', "a.com'", 'a.com]', 'a.com\\', 'a.com}', 'a b.com', 'a.com#x', '-x.com', 'a..com', 'exämple.com'])
      expect(parseRules(`DOMAIN-SUFFIX,${v},PROXY`).problems, v).toHaveLength(1)
    expect(parseRules('DOMAIN-KEYWORD,a:b,PROXY').problems).toHaveLength(1)
    // a country sing-box has no rule set for would stop its profile from starting
    for (const cc of ['ZZ', 'EU', 'BV', 'j1']) expect(parseRules(`GEOIP,${cc},PROXY`).problems, cc).toHaveLength(1)
  })

  it('accepts large lists and enforces both limits at the boundary', () => {
    const full = '- DOMAIN-SUFFIX,example.com,PROXY\n'.repeat(MAX_RULES)
    expect(ok(full.padEnd(MAX_RULES_CHARS, ' '))).toHaveLength(MAX_RULES)
    expect(parseRules(full + 'DOMAIN,a.com,PROXY').problems.map((p) => p.code)).toEqual(['too_many'])
    expect(parseRules('#'.repeat(MAX_RULES_CHARS + 1)).problems.map((p) => p.code)).toEqual(['too_long'])
  })

  it('reads Clash list items, preserving order, process case and the final policy', () => {
    const list = ok(`# export
rules:
  - 'DOMAIN-SUFFIX,Example.com,PROXY'
  - "PROCESS-NAME,Surge 2,DIRECT"
  - PROCESS-NAME,Surge%202,DIRECT
  - IP-CIDR,fc00::/7,DIRECT,no-resolve
  - DOMAIN,+.lan,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
# end`)
    expect(ruleLines('clash', list)).toEqual([
      '- DOMAIN-SUFFIX,example.com,roomkey', '- PROCESS-NAME,Surge 2,DIRECT', '- PROCESS-NAME,Surge%202,DIRECT',
      '- IP-CIDR6,fc00::/7,DIRECT,no-resolve', '- DOMAIN,+.lan,DIRECT', '- GEOIP,CN,DIRECT', '- MATCH,roomkey',
    ])
    for (const format of ['stash', 'singbox', 'surge', 'quanx', 'loon', 'shadowrocket'] as const) {
      expect(ruleLines(format, list)).toEqual(ruleLines(format, [list[0], list[3], list[5]]))
    }
  })

  it('keeps source line numbers and rejects invalid YAML items and misplaced fallbacks', () => {
    const bad = parseRules('rules:\r\n  - DOMAIN,a.com,DIRECT\r\n  - PROCESS-NAME,bad#name,DIRECT\r\n  - MATCH,AI')
    expect(bad.problems.map((p) => [p.line, p.code])).toEqual([[3, 'value'], [4, 'policy']])
    for (const line of ['MATCH,PROXY,no-resolve', 'MATCH,DIRECT\nMATCH,DIRECT', 'MATCH,PROXY\nDOMAIN,a.com,DIRECT',
      '- DOMAIN,+..example.com,DIRECT', '- PROCESS-NAME,a",PROXY', 'proxies:\n- DOMAIN,a.com,DIRECT',
      '- PROCESS-NAME,app,PROXY,no-resolve', '- IP-CIDR,::1/129,DIRECT', '- DOMAIN,a.com,CustomGroup']) {
      expect(parseRules(line).problems, line).toHaveLength(1)
    }
  })
})

describe('in each client', () => {
  const rules = ok('DOMAIN-SUFFIX,netflix.com,PROXY\nIP-CIDR,10.0.0.0/8,DIRECT,no-resolve\nIP-CIDR6,::1/128,REJECT\nGEOIP,JP,PROXY')

  it('Clash / Stash: list items, PROXY the roomkey group', () => {
    expect(ruleLines('clash', rules)).toEqual(['- DOMAIN-SUFFIX,netflix.com,roomkey', '- IP-CIDR,10.0.0.0/8,DIRECT,no-resolve', '- IP-CIDR6,::1/128,REJECT', '- GEOIP,JP,roomkey'])
  })
  it('Surge / Loon: plain lines', () => {
    expect(ruleLines('surge', rules)[0]).toBe('DOMAIN-SUFFIX,netflix.com,roomkey')
    expect(ruleLines('loon', rules)[2]).toBe('IP-CIDR6,::1/128,REJECT')
  })
  it('Shadowrocket: PROXY the roomkey group, and IPv6 in IP-CIDR', () => {
    expect(ruleLines('shadowrocket', rules)).toEqual(['DOMAIN-SUFFIX,netflix.com,roomkey', 'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve', 'IP-CIDR,::1/128,REJECT', 'GEOIP,JP,roomkey'])
  })
  it('Quantumult X: its own names, lower-case policies', () => {
    expect(ruleLines('quanx', rules)).toEqual(['host-suffix, netflix.com, roomkey', 'ip-cidr, 10.0.0.0/8, direct', 'ip6-cidr, ::1/128, reject', 'geoip, jp, roomkey'])
  })
  it('sing-box: route rules, neighbours of one kind and policy together', () => {
    const lines = ruleLines('singbox', ok('DOMAIN-SUFFIX,a.com,PROXY\nDOMAIN-SUFFIX,b.com,PROXY\nDOMAIN-SUFFIX,c.com,DIRECT\nIP-CIDR6,::1/128,REJECT\nGEOIP,JP,PROXY'))
    expect(lines.map((l) => JSON.parse(l))).toEqual([
      { domain_suffix: ['a.com', 'b.com'], outbound: 'roomkey' },
      { domain_suffix: ['c.com'], outbound: 'direct' },
      { ip_cidr: ['::1/128'], action: 'reject' },
      { rule_set: ['geoip-jp'], outbound: 'roomkey' },
    ])
  })
})
