import { describe, expect, it } from 'vitest'
import { parseRules } from '../../shared/rules'
import { buildSubscription, type SubNode } from './subscription'
import { BUILTIN_TEMPLATES, TEMPLATE_FORMATS } from './templates'

const node: SubNode = {
  server: 'hk1', name: 'trojan', country: 'HK', link: 'trojan://pw@n1.example.com:443?sni=n1.example.com#x',
  outbound: { type: 'trojan', server: 'n1.example.com', server_port: 443, password: 'pw', tls: { enabled: true, server_name: 'n1.example.com' } },
  clash: { type: 'trojan', server: 'n1.example.com', port: 443, password: 'pw', sni: 'n1.example.com' },
}
const SELF = 'https://sub.example.com/sub/tok'
const rules = parseRules('DOMAIN-SUFFIX,netflix.com,DIRECT\nIP-CIDR,10.1.0.0/16,REJECT,no-resolve\nGEOIP,JP,PROXY').rules
const build = (format: Parameters<typeof buildSubscription>[0], opts: Parameters<typeof buildSubscription>[3] = {}) =>
  buildSubscription(format, [node], SELF, { name: 'alice', ...opts }).body

describe('routing rules in the built-in templates', () => {
  it('every built-in template has a {{rules}} line, and no placeholder is left after filling in', () => {
    for (const f of TEMPLATE_FORMATS) {
      expect(BUILTIN_TEMPLATES[f].body, f).toMatch(/^[ \t]*\{\{rules\}\}$/m)
      for (const r of [[], rules]) expect(build(f, { rules: r }), f).not.toMatch(/\{\{\w+\}\}/)
    }
  })

  it('without rules, no blank line is left where they would go', () => {
    expect(build('surge')).toMatch(/\[Rule\]\nRULE-SET,/)
    expect(build('clash')).toMatch(/rules:\n {2}- GEOSITE,category-ads-all,REJECT/)
  })

  it('Clash: the rules come first, in the rules list', () => {
    expect(build('clash', { rules })).toContain(`rules:
  - DOMAIN-SUFFIX,netflix.com,DIRECT
  - IP-CIDR,10.1.0.0/16,REJECT,no-resolve
  - GEOIP,JP,roomkey
  - GEOSITE,category-ads-all,REJECT`)
  })

  it('leaves a saved copy of the Clash template intact after MATCH', () => {
    const rules = parseRules('MATCH,DIRECT').rules
    const template = BUILTIN_TEMPLATES.clash.body
    expect(build('clash', { template, rules })).toContain('  - MATCH,DIRECT\n  - GEOSITE,category-ads-all,REJECT')
  })

  it('sing-box: still valid JSON, the rules after DNS hijacking, and the GEOIP rule set defined once', () => {
    for (const r of [[], rules]) JSON.parse(build('singbox', { rules: r }))
    const sb = JSON.parse(build('singbox', { rules }))
    expect(sb.route.rules.slice(0, 5)).toEqual([
      { action: 'sniff' }, { protocol: 'dns', action: 'hijack-dns' },
      { domain_suffix: ['netflix.com'], outbound: 'direct' }, { ip_cidr: ['10.1.0.0/16'], action: 'reject' },
      { rule_set: ['geoip-jp'], outbound: 'roomkey' },
    ])
    const tags = sb.route.rule_set.map((x: { tag: string }) => x.tag)
    expect(tags.filter((x: string) => x === 'geoip-jp')).toHaveLength(1)
    // one the template has already is not defined twice
    const cn = JSON.parse(build('singbox', { rules: parseRules('PROCESS-NAME,app.exe,DIRECT\nGEOIP,CN,DIRECT\nMATCH,PROXY').rules }))
    expect(cn.route.rules[2]).toEqual({ rule_set: ['geoip-cn'], outbound: 'direct' })
    expect(cn.route.rules[3].action).toBe('reject')
    expect(cn.route.rule_set.filter((x: { tag: string }) => x.tag === 'geoip-cn')).toHaveLength(1)
  })

  it('sing-box: a template without {{rule_sets}} leaves out a GEOIP rule it cannot define', () => {
    const own = BUILTIN_TEMPLATES.singbox.body.replace(/^.*\{\{rule_sets\}\}\n/m, '')
    const sb = JSON.parse(build('singbox', { template: own, rules }))
    expect(JSON.stringify(sb.route.rules)).not.toContain('geoip-jp')
    expect(JSON.stringify(sb.route.rules)).toContain('netflix.com')
  })

  it('sing-box: placeholders last in their arrays still give valid JSON', () => {
    const own = '{"outbounds":[\n{{proxies}}\n{"type":"direct","tag":"direct"}],"route":{"rules":[\n{{rules}}\n],"rule_set":[\n  {{rule_sets}}\n]}}'
    const sb = JSON.parse(build('singbox', { template: own, rules }))
    expect(sb.route.rules).toHaveLength(3)
    expect(sb.route.rule_set.map((x: { tag: string }) => x.tag)).toEqual(['geoip-jp'])
  })

  it('Quantumult X and Loon: in their local rules', () => {
    expect(build('quanx', { rules })).toContain('[filter_local]\nhost-suffix, netflix.com, direct\nip-cidr, 10.1.0.0/16, reject\ngeoip, jp, roomkey\nip-cidr, 10.0.0.0/8, direct')
    expect(build('loon', { rules })).toContain('[Rule]\nDOMAIN-SUFFIX,netflix.com,DIRECT')
  })

  it('Shadowrocket: one config with everything, its groups fetching the nodes, at addresses without a query', () => {
    const conf = build('shadowrocket', { rules })
    expect(conf).toContain('[Rule]\nDOMAIN-SUFFIX,netflix.com,DIRECT\nIP-CIDR,10.1.0.0/16,REJECT,no-resolve\nGEOIP,JP,roomkey\n')
    expect(conf).toContain(`roomkey = select, 自动选择, DIRECT, policy-path=${SELF}/uri.txt, update-interval=10800`)
    for (const g of ['roomkey', '自动选择', 'AI', '流媒体']) expect(conf, g).toMatch(new RegExp(`^${g} = .*policy-path=${SELF}/uri\\.txt`, 'm'))
    expect(conf).toContain(`update-url = ${SELF}/shadowrocket.conf`)
    expect(conf).toMatch(/FINAL,roomkey\n$/)
    // the nodes come by address: none written out, and no key of hers in the file
    expect(conf).not.toContain('n1.example.com')
  })

  it('a template of the admin\'s own without {{rules}} is left as it is', () => {
    expect(build('surge', { template: '[Proxy]\n{{proxies}}\n[Rule]\nFINAL,DIRECT\n', rules })).not.toContain('netflix')
  })
})
