import { readFileSync, readdirSync } from 'node:fs'
import { DatabaseSync } from 'node:sqlite'
import { expect, it } from 'vitest'

const dir = new URL('./', import.meta.url)
const files = readdirSync(dir).filter((f) => f.endsWith('.sql')).sort()
const run = (db: DatabaseSync, names: string[]) => names.forEach((f) => db.exec(readFileSync(new URL(f, dir), 'utf8')))

it('every migration file is one the Worker applies', () => {
  const schema = readFileSync(new URL('../worker/src/schema.ts', import.meta.url), 'utf8')
  for (const f of files) expect(schema).toContain(`['${f}', m${f.slice(0, 4)}]`)
})

it('0024 moves nodes left at an old IPv4 to their server, and nothing else', () => {
  const db = new DatabaseSync(':memory:')
  run(db, files.filter((f) => f < '0024'))
  const server = db.prepare('INSERT INTO servers (id, name, last_ip, last_ipv4, asn) VALUES (?, ?, ?, ?, ?)')
  server.run(1, 'moved', '2001:db8::1', '198.51.100.64', 64500)      // last seen over IPv6
  server.run(2, 'not-synced-since-0023', '198.51.100.2', null, null)
  server.run(3, 'warp', '104.28.0.1', '104.28.0.1', 13335)
  server.run(4, 'never-joined', null, null, null)
  server.run(5, 'ipv6-only', '2001:db8::5', null, 64500)
  const node = db.prepare(`INSERT INTO nodes (server_id, protocol, variant, engine, core_protocol, name, address, applied_address, port, params_enc)
    VALUES (?, 'vless', 'vless-reality', 'sing-box', 'reality', ?, ?, ?, 443, '')`)
  const cases: [server: number, address: string, applied: string | null, newAddress: string, newApplied: string | null][] = [
    [1, '203.0.113.15', '203.0.113.15', '198.51.100.64', '198.51.100.64'],
    [1, 'n1.example.com', 'n1.example.com', 'n1.example.com', 'n1.example.com'],
    [1, 'n1.example.com', '203.0.113.15', 'n1.example.com', '198.51.100.64'],   // an edit that has not taken yet
    [1, '2001:db8::7', '2001:db8::7', '2001:db8::7', '2001:db8::7'],
    [2, '203.0.113.15', null, '198.51.100.2', null],
    [3, '203.0.113.3', '203.0.113.3', '203.0.113.3', '203.0.113.3'],
    [4, '203.0.113.4', null, '203.0.113.4', null],
    [5, '203.0.113.5', '203.0.113.5', '203.0.113.5', '203.0.113.5'],
  ]
  cases.forEach(([id, address, applied], i) => node.run(id, `n${i}`, address, applied))
  run(db, ['0024_follow_server_ip.sql'])
  const rows = db.prepare('SELECT address, applied_address FROM nodes ORDER BY id').all()
  expect(rows.map((r) => [r.address, r.applied_address])).toEqual(cases.map((c) => [c[3], c[4]]))
})
