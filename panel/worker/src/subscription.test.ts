import { describe, expect, it } from 'vitest'
import { linkAddress, linkAtAddress } from './subscription'

describe('direct server addresses', () => {
  const ip = '198.51.100.42'
  const v6 = '2001:db8::2'

  it('recovers the working address from links saved before a failed edit', () => {
    expect(linkAddress('anytls://pw@service.example.com:443?sni=other.example.com')).toBe('service.example.com')
    expect(linkAddress('vmess://' + btoa(JSON.stringify({ add: ip, host: 'tls.example.com' })))).toBe(ip)
    expect(linkAddress(`hk = snell, ${ip}, 443, psk=secret`)).toBe(ip)
    expect(linkAddress(`[Peer]\nEndpoint = [${v6}]:443\n`)).toBe(v6)
  })

  it('changes only the host, preserving credentials, port hopping and query parameters', () => {
    const link = 'hysteria2://a%40b@203.0.113.7:443,1000-2000?sni=203.0.113.7&path=/@old:1#test'
    expect(linkAtAddress(link, ip)).toBe(`hysteria2://a%40b@${ip}:443,1000-2000?sni=203.0.113.7&path=/@old:1#test`)
    for (const host of ['2001:db8::1', '[2001:db8::1]'])
      expect(linkAtAddress(`tuic://id:pass@${host}:8443#hello`, v6)).toBe(`tuic://id:pass@[${v6}]:8443#hello`)
  })

  it('keeps the VMess transport host and TLS name', () => {
    const old = { add: '203.0.113.7', host: 'n1.example.com', sni: 'n1.example.com', id: 'uuid', port: '443' }
    const link = linkAtAddress('vmess://' + btoa(JSON.stringify(old)), ip)
    expect(JSON.parse(atob(link.slice(8)))).toEqual({ ...old, add: ip })
  })

  it('covers Surge lines and every WireGuard peer', () => {
    expect(linkAtAddress('hk = snell, 203.0.113.7, 443, psk=secret', ip)).toBe(`hk = snell, ${ip}, 443, psk=secret`)
    const peer = '[Peer]\nEndpoint = 2001:db8::1:4443\n'
    expect(linkAtAddress(peer.repeat(2), v6)).toBe(`[Peer]\nEndpoint = [${v6}]:4443\n`.repeat(2))
  })
})
