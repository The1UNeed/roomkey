// Subscriptions: the running nodes of every server behind one URL, in the
// format the client wants — a base64 list of share links (v2rayN, Shadowrocket,
// Hiddify …), or a whole client profile made from a template: Clash / mihomo,
// Stash, sing-box, Surge, Quantumult X or Loon (templates.ts). A node is
// named "🇭🇰 <server>-<node>" — the flag of its server's country, and the
// server so nodes of the same name on different servers stay apart — or by
// the display name it was given, as it is.

import { flagOf } from '../../shared/protocols'
import { decrypt } from './crypto'
import { linkProxy, renderTemplate, TEMPLATE_FORMATS, type TemplateFormat } from './templates'
import type { Rule } from '../../shared/rules'

export type SubNode = {
  server: string
  name: string
  /** the server's country (where its roomkey-agent syncs from), for the flag */
  country?: string | null
  /** the node's display name: when set, its whole name in clients */
  display_name?: string | null
  link: string | null
  outbound: Record<string, unknown> | null
  /** the node as a ready mihomo proxy (roomkey node export --format clash) */
  clash?: Record<string, unknown> | null
}

/**
 * provider: the nodes as mihomo proxies (YAML), for a Clash profile's
 * proxy-provider ({{provider_url}}). Share links would lose what mihomo's link
 * importer does not read — a self-signed VMess or TUIC node's certificate, an
 * HTTPUpgrade transport — so the provider serves roomkey's own mihomo proxies.
 */
export type Format = 'uri' | 'provider' | TemplateFormat
export const FORMATS: Format[] = ['uri', 'provider', ...TEMPLATE_FORMATS]

/**
 * ?format= first, then the client's User-Agent; share links by default.
 * Shadowrocket reads share links: its whole config is asked for by name
 * (?format=shadowrocket, or /shadowrocket.conf), never picked by its
 * User-Agent, since the config's own groups fetch the share links.
 */
export function pickFormat(query: string | null | undefined, userAgent: string): Format {
  if (query && (FORMATS as string[]).includes(query)) return query as Format
  if (/sing-box|\bSF[AIMT]\//i.test(userAgent)) return 'singbox'
  if (/stash/i.test(userAgent)) return 'stash'
  if (/clash|mihomo|verge|nyanpasu/i.test(userAgent)) return 'clash'
  if (/surge/i.test(userAgent)) return 'surge'
  if (/quantumult/i.test(userAgent)) return 'quanx'
  if (/loon/i.test(userAgent)) return 'loon'
  return 'uri'
}

/** A node's name in clients: its display name, else "🇭🇰 <server>-<node>" (roomkey names its own "🇭🇰 <node>"). */
export const displayName = (n: SubNode) =>
  n.display_name || [flagOf(n.country), `${n.server}-${n.name}`].filter(Boolean).join(' ')

/** One name for two nodes is one proxy to Clash, and a sing-box profile that does not start: a later one gets a number. */
export function uniqueNames(nodes: SubNode[]): SubNode[] {
  const seen = new Set<string>()
  return nodes.map((n) => {
    const base = displayName(n)
    let name = base
    for (let k = 2; seen.has(name); k++) name = `${base} ${k}`
    seen.add(name)
    return name === base ? n : { ...n, display_name: name }
  })
}

function b64(s: string): string {
  let bin = ''
  for (const byte of new TextEncoder().encode(s)) bin += String.fromCharCode(byte)
  return btoa(bin)
}

function unb64(s: string): string {
  const std = s.replace(/-/g, '+').replace(/_/g, '/')
  const padded = std + '='.repeat((4 - (std.length % 4)) % 4)
  return new TextDecoder().decode(Uint8Array.from(atob(padded), (ch) => ch.charCodeAt(0)))
}

const isShareLink = (link: string) => /^[a-z][a-z0-9+.-]*:\/\//i.test(link)
const isSurgeLine = (link: string) => / = [a-z0-9-]+, /i.test(link) && !isShareLink(link)

function setVmess(link: string, field: 'ps' | 'add', value: string): string {
  try {
    const j = JSON.parse(unb64(link.slice('vmess://'.length)))
    j[field] = value
    return 'vmess://' + b64(JSON.stringify(j))
  } catch {
    return link
  }
}

// The same address fields are used to recover the working endpoint of
// a pre-upgrade edit and to serve an export after a move.
const URI_HOST = /^([a-z0-9+.-]+:\/\/[^/?#]*@)([^/?#@]+)(?=:\d)/gi
const SURGE_HOST = /( = [a-z0-9-]+, )([^,]+)(?=,)/gi
const WG_HOST = /^(Endpoint = )(\S+)(?=:\d+$)/gm

export function linkAddress(link: string): string | null {
  let host
  if (link.startsWith('vmess://')) {
    try { host = JSON.parse(unb64(link.slice(8))).add } catch { return null }
  } else {
    const re = isShareLink(link) ? URI_HOST : isSurgeLine(link) ? SURGE_HOST : WG_HOST
    host = link.matchAll(re).next().value?.[2]
  }
  if (typeof host !== 'string') return null
  host = host.replace(/^\[|\]$/g, '')
  return /^[a-z0-9.:-]{1,253}$/i.test(host) ? host : null
}

// An export can predate an IP change or a successful edit, even when it
// arrives later. Only the dial address comes from the panel. TLS names,
// paths, ports and keys still come from the agent.
export function linkAtAddress(link: string, address: string | null): string {
  if (!address) return link
  if (link.startsWith('vmess://')) return setVmess(link, 'add', address)
  const host = address.includes(':') ? `[${address}]` : address
  if (isShareLink(link)) return link.replace(URI_HOST, `$1${host}`)
  if (isSurgeLine(link)) return link.replace(SURGE_HOST, `$1${address}`)
  return link.replace(WG_HOST, `$1${host}`)
}

export type ExportRow = {
  applied_address: string | null
  link_enc: string | null; outbound_enc: string | null; clash_enc: string | null
}

export async function clientExports(key: string, n: ExportRow) {
  const link = n.link_enc ? await decrypt(key, n.link_enc) : null
  const proxy = async (enc: string | null) => {
    if (!enc) return null
    const p = JSON.parse(await decrypt(key, enc))
    if (n.applied_address && p?.server) p.server = n.applied_address
    return p
  }
  return {
    link: link ? linkAtAddress(link, n.applied_address) : null,
    outbound: await proxy(n.outbound_enc), clash: await proxy(n.clash_enc),
  }
}

/** A node's share link or Surge line under a name; anything else (a wg-quick file) as it is. */
export function renamed(link: string, name: string): string {
  if (isShareLink(link)) return renameLink(link, name)
  if (!link.includes('\n') && isSurgeLine(link)) return `${name} = ${link.slice(link.indexOf(' = ') + 3)}`
  return link
}

/** A share link with its display name set (vmess carries it inside its JSON). */
export function renameLink(link: string, name: string): string {
  if (link.startsWith('vmess://')) return setVmess(link, 'ps', name)
  const hash = link.indexOf('#')
  return (hash < 0 ? link : link.slice(0, hash)) + '#' + encodeURIComponent(name)
}

function uriList(nodes: SubNode[]): string[] {
  return nodes.filter((n) => n.link && isShareLink(n.link)).map((n) => renameLink(n.link!, displayName(n)))
}

/** A node's own Surge line (standalone Snell and SS2022 export one), renamed. */
const surgeLineOf = (n: SubNode) =>
  n.link && isSurgeLine(n.link) ? `${displayName(n)} = ${n.link.slice(n.link.indexOf(' = ') + 3)}` : null

const CONTENT: Record<TemplateFormat, { type: string; ext: string }> = {
  clash: { type: 'text/yaml; charset=utf-8', ext: 'yaml' },
  stash: { type: 'text/yaml; charset=utf-8', ext: 'yaml' },
  singbox: { type: 'application/json; charset=utf-8', ext: 'json' },
  surge: { type: 'text/plain; charset=utf-8', ext: 'conf' },
  quanx: { type: 'text/plain; charset=utf-8', ext: 'conf' },
  loon: { type: 'text/plain; charset=utf-8', ext: 'conf' },
  shadowrocket: { type: 'text/plain; charset=utf-8', ext: 'conf' },
}

/**
 * The provider body: every node that has a mihomo proxy (roomkey's export, or one
 * read from its share link), as YAML flow mappings — JSON is valid YAML.
 */
export function providerYaml(nodes: SubNode[]): string {
  const lines: string[] = []
  for (const n of nodes) {
    const p = n.clash && typeof n.clash === 'object' ? n.clash : linkProxy(n.link)
    if (p) lines.push(`  - ${JSON.stringify({ ...p, name: displayName(n) })}`)
  }
  return `proxies:\n${lines.join('\n')}\n`
}

/**
 * The subscription body and its content type. selfUrl: this subscription's
 * URL; template: the body of the subscription's own template for this format
 * (the built-in one when absent); rules: its routing rules, for {{rules}}.
 */
export function buildSubscription(format: Format, nodes: SubNode[], selfUrl: string,
  opts: { name?: string; template?: string | null; rules?: Rule[] } = {}): { body: string; type: string; ext: string } {
  nodes = uniqueNames(nodes)
  if (format === 'uri') return { body: b64(uriList(nodes).join('\n')), type: 'text/plain; charset=utf-8', ext: 'txt' }
  if (format === 'provider') return { body: providerYaml(nodes), type: 'text/yaml; charset=utf-8', ext: 'yaml' }
  const body = renderTemplate(format, opts.template,
    { name: opts.name ?? 'roomkey', selfUrl, nodes, displayName, surgeLineOf, rules: opts.rules })
  return { body, ...CONTENT[format] }
}
