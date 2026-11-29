// English for the words of shared/protocols.ts (the node form's fields). That
// file stays in Chinese because the Worker validates against it and writes
// its errors with these labels; the page shows them in the reader's language.
import { lang } from '../i18n'

const EN: Record<string, string> = {
  '独立安装': 'Standalone',
  'VMess（WS + TLS）': 'VMess (WS + TLS)',
  'Vision（TCP + TLS）': 'Vision (TCP + TLS)',
  'TLS + 传输（WS / gRPC / XHTTP…）': 'TLS + transport (WS / gRPC / XHTTP…)',
  'mKCP（UDP）': 'mKCP (UDP)',
  '证书域名（SNI）': 'Certificate domain (SNI)',
  '留空：自签证书，SNI 用 www.bing.com': 'Empty: a self-signed certificate, SNI www.bing.com',
  '服务器上已有这个域名的证书（/etc/nginx/ssl/<域名>/）就直接用；没有就由 roomkey 自动签一张自签证书，客户端自动跳过校验':
    'If the server already has a certificate for this domain (/etc/nginx/ssl/<domain>/) it is used; otherwise roomkey makes a self-signed one and clients skip verification.',
  '证书文件': 'Certificate file',
  '留空自动（见上）': 'Empty: automatic (see above)',
  '自己的证书放在别处时才填，私钥文件也要填': 'Only for your own certificate kept elsewhere; fill in the key file too.',
  '私钥文件': 'Key file',
  '证书不受信任（客户端跳过校验）': 'Untrusted certificate (clients skip verification)',
  '只在自己填的证书是自签证书时勾选；自动签的自签证书总是跳过校验': 'Tick only when your own certificate is self-signed; automatic self-signed ones always skip verification.',
  '域名': 'Domain',
  '要先在服务器上签好这个域名的证书（服务器上运行 roomkey，选「SSL 证书管理」），它放在 /etc/nginx/ssl/<域名>/':
    'Issue a certificate for this domain on the server first (run roomkey there, choose "SSL certificates"); it lives in /etc/nginx/ssl/<domain>/.',
  '密码': 'Password',
  '留空自动生成': 'Empty: generated',
  'VLESS Encryption（后量子加密）': 'VLESS Encryption (post-quantum)',
  '不开启': 'Off',
  '伪装方式': 'Camouflage',
  '没有密钥的连接（扫描器、探测）会被交给伪装网站': 'Connections without the key (scanners, probes) are handed to the camouflage site',
  '本机网站（推荐）': 'This server’s own site (recommended)',
  '没有密钥的连接只看到这台服务器自己的网页': 'Connections without the key only ever see this server’s own page',
  '借用其他网站': 'Borrow another site',
  '伪装成 www.samsung.com 等大网站；没有密钥的连接会被转给那个网站': 'Look like a big site such as www.samsung.com; connections without the key are passed on to it',
  '本机域名': 'This server’s domain',
  '已解析到这台服务器、不走 Cloudflare 代理的域名': 'A domain pointing at this server, not proxied by Cloudflare',
  '80 端口要能访问（签证书）。可以和「服务器 → 域名跟随 IP」用同一个。': 'Port 80 must be reachable (for the certificate). It can be the same name as Servers → Domain follows IP.',
  'Google 下载': 'Google downloads',
  'Mozilla 扩展': 'Mozilla add-ons',
  'CDN：没有密钥的人能经这台服务器访问整个 Cloudflare，最容易被投诉': 'CDN: anyone without the key can reach all of Cloudflare through this server; the likeliest to draw complaints',
  '借用的网站': 'Borrowed site',
  '选择或输入域名': 'Pick or type a domain',
  '支持 TLS 1.3 + X25519 的大网站；点「探测」从这台服务器检查': 'A big site with TLS 1.3 + X25519; Probe checks it from this server',
  '我知道风险：没有密钥的连接会被转给这个网站，服务器可能因此被投诉或停机':
    'I understand: connections without the key are passed on to this site, and the server may be reported or suspended for it',
  '加密方式': 'Cipher',
  '2022-blake3-aes-128-gcm（推荐）': '2022-blake3-aes-128-gcm (recommended)',
  '留空自动生成符合长度的密钥': 'Empty: a key of the right length is generated',
  'WebSocket 路径': 'WebSocket path',
  '混淆密码': 'Obfuscation password',
  '留空不混淆': 'Empty: no obfuscation',
  '混淆类型': 'Obfuscation type',
  '端口跳跃范围': 'Port hopping range',
  '20000-20999（留空不开启）': '20000-20999 (empty: off)',
  'BBR 拥塞配置档': 'BBR profile',
  '默认（standard）': 'Default (standard)',
  'conservative：温和，带宽多人共享或线路拥堵时': 'conservative: gentle, for shared or congested links',
  'aggressive：激进，丢包较高的跨境线路': 'aggressive: for lossy cross-border links',
  '服务器向客户端发数据时 BBR 的激进程度（不限速时生效）。需要 sing-box 1.14+ 或 mihomo 1.19.24+，服务器上的内核太旧时节点会创建失败并说明原因。':
    'How hard BBR pushes when the server sends (without a speed limit). Needs sing-box 1.14+ or mihomo 1.19.24+; with an older core the node fails to create and says why.',
  '关闭 MTU 探测': 'Turn off MTU discovery',
  '关闭 QUIC 的路径 MTU 探测：服务器不再试探更大的包，一直用较小的包发送，对容易丢大包、网络较差的线路有用。客户端不用改。sing-box 要 1.14+；服务器上的 roomkey 要 2026-10-07 之后的版本。':
    'Turns off QUIC path MTU discovery: the server keeps to small packets, which helps on poor links that drop large ones. Clients need no change. sing-box 1.14+; roomkey on the server from 2026-10-07 on.',
  '传输方式': 'Transport',
  '路径': 'Path',
  'mKCP 混淆种子': 'mKCP seed',
  'mKCP 不套 TLS，而 Xray v26.7.7 起的客户端拒绝向公网地址发送未加密的 VLESS，所以默认开启（X25519）。选「不开启」只有旧版客户端能连。':
    'mKCP has no TLS, and clients from Xray v26.7.7 on refuse unencrypted VLESS to public addresses, so it is on by default (X25519). With Off only older clients can connect.',
  'X25519（默认）': 'X25519 (default)',
  '不开启（仅旧版客户端）': 'Off (older clients only)',
  '拥塞控制': 'Congestion control',
  'Snell 版本': 'Snell version',
  'v4（独立安装、mihomo）': 'v4 (standalone, mihomo)',
  'v6（独立安装、sing-box；上游仍是测试版）': 'v6 (standalone, sing-box; still a beta upstream)',
  '客户端数量': 'Clients',
  '出口分流': 'Exit',
  '不分流（全部从服务器直连）': 'None (everything leaves from the server)',
  '免费家宽（VPNGate）': 'Free residential (VPNGate)',
  '选中的流量从 WARP 或家宽 IP 出去，给看 IP 的服务（ChatGPT、Netflix 等）用；其余流量照常直连。WARP 第一次用时自动注册，任何服务器都能用。家宽线路由志愿者提供，速度和稳定性不保证，断线时服务器会自动换一条；它走 OpenVPN，需要服务器有 /dev/net/tun——LXC / OpenVZ 的小鸡常常没有（服务器页的诊断里会写明），这类机器请改用 WARP。':
    'The chosen traffic leaves through WARP or a residential IP, for services that look at the IP (ChatGPT, Netflix…); the rest goes out directly. WARP registers itself on first use and works on any server. Residential lines come from volunteers, with no promise of speed or uptime; the server switches lines when one drops. It uses OpenVPN and needs /dev/net/tun, which LXC / OpenVZ boxes often lack (the server’s diagnostics say so): use WARP there.',
  '分流范围': 'What goes through it',
  'AI（ChatGPT、Claude、Gemini）': 'AI (ChatGPT, Claude, Gemini)',
  '流媒体（Netflix、Disney+、HBO、Prime Video、Spotify）': 'Streaming (Netflix, Disney+, HBO, Prime Video, Spotify)',
  'AI + 流媒体': 'AI + streaming',
  '这个节点的全部流量': 'All of this node’s traffic',
  '自定义 geosite 列表': 'A custom geosite list',
  'geosite 列表': 'geosite list',
  '逗号分隔的 geosite 名称（v2fly domain-list-community 里的名字）': 'geosite names separated by commas (as in v2fly domain-list-community)',
  '家宽国家': 'Residential country',
  '服务器第一次建家宽出口时找这个国家的家宽线路；已经有家宽线路时继续用它。': 'The country the server looks in when it first sets up the residential exit; an existing line is kept.',
  '客户端需要 Xray v25.9+ 或 mihomo 1.19.13+；sing-box、Surge、Quantumult X、Loon 用不了开启后的节点（sing-box 订阅里不会出现它）。X25519 链接短；ML-KEM-768 全程抗量子，但链接约 1.6 KB。':
    'Clients need Xray v25.9+ or mihomo 1.19.13+; sing-box, Surge, Quantumult X and Loon cannot use the node with it on (it is left out of sing-box subscriptions). X25519 keeps links short; ML-KEM-768 is quantum-resistant end to end, with links of about 1.6 KB.',
  '日本': 'Japan', '韩国': 'South Korea', '美国': 'United States', '泰国': 'Thailand', '越南': 'Vietnam', '印度尼西亚': 'Indonesia',
  '俄罗斯': 'Russia', '德国': 'Germany', '英国': 'United Kingdom', '法国': 'France', '加拿大': 'Canada', '澳大利亚': 'Australia',
}

/** A protocol field's text in the page's language. */
export function protoText(zh: string): string {
  if (lang.value !== 'en' || !zh) return zh
  if (EN[zh]) return EN[zh]
  const country = /^(.+)（([A-Z]{2})）$/.exec(zh)   // "日本（JP）"
  if (country && EN[country[1]]) return `${EN[country[1]]} (${country[2]})`
  return zh
}

export const PROTOCOL_EN = EN
