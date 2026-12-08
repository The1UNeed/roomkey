// Importing a subscription into an app on a phone: one link per app, each
// shown as a QR code (ImportCodes.vue), and each bringing the nodes and the
// routing rules together. Shadowrocket's is a whole config whose groups fetch
// the nodes (templates.ts), at an address without a query: Shadowrocket reads
// query values off its own links.
import qrcode from 'qrcode-generator'

export type ImportStep = { label: string; href: string }
export type ImportApp = { id: string; label: string; note: string; steps: ImportStep[] }

/** The apps to import into, for a subscription URL (without ?format) and its name. */
export function importApps(url: string, name: string): ImportApp[] {
  const enc = encodeURIComponent(url)
  const n = encodeURIComponent(name)
  return [
    { id: 'shadowrocket', label: 'Shadowrocket', note: 'iPhone 相机扫码，用 Shadowrocket 打开：节点和分流规则一起，作为配置导入并启用。',
      steps: [{ label: 'Shadowrocket', href: `shadowrocket://config/add/${url}/shadowrocket.conf` }] },
    { id: 'surge', label: 'Surge', note: 'iPhone 相机扫码，用 Surge 打开：节点和分流规则一起，作为配置安装。',
      steps: [{ label: 'Surge', href: `surge:///install-config?url=${encodeURIComponent(`${url}/surge.conf`)}` }] },
    { id: 'loon', label: 'Loon', note: 'iPhone 相机扫码，用 Loon 打开：节点和分流规则一起，作为远程配置导入。',
      steps: [{ label: 'Loon', href: `loon://import?sub=${encodeURIComponent(`${url}/loon.conf`)}` }] },
    { id: 'clash', label: 'Clash', note: '安卓上的 Clash Meta、FlClash 扫码导入，节点和分流规则一起。电脑上的 Clash Verge 不能扫码：复制订阅链接导入。',
      steps: [{ label: 'Clash', href: `clash://install-config?url=${enc}&name=${n}` }] },
    { id: 'stash', label: 'Stash', note: 'iPhone 相机扫码，用 Stash 打开：节点和分流规则一起。',
      steps: [{ label: 'Stash', href: `stash://install-config?url=${enc}` }] },
    { id: 'singbox', label: 'sing-box', note: 'sing-box 官方客户端（SFA / SFI）扫码：节点和分流规则一起。',
      steps: [{ label: 'sing-box', href: `sing-box://import-remote-profile?url=${enc}#${n}` }] },
    { id: 'link', label: '订阅链接', note: 'v2rayN、Hiddify 等用自己的扫码功能扫：只有节点，这些客户端不带分流规则。',
      steps: [{ label: '订阅链接', href: url }] },
  ]
}

/** A QR code as one SVG path over a square of `size` modules (a quiet zone of 2 included). */
export function qrPath(text: string): { size: number; path: string } {
  const qr = qrcode(0, 'M')
  qr.addData(text)
  qr.make()
  const count = qr.getModuleCount()
  const quiet = 2
  let path = ''
  for (let r = 0; r < count; r++) {
    // a run of dark modules in a row is one rectangle
    for (let c = 0; c < count; c++) {
      if (!qr.isDark(r, c)) continue
      let w = 1
      while (c + w < count && qr.isDark(r, c + w)) w++
      path += `M${c + quiet} ${r + quiet}h${w}v1h-${w}z`
      c += w - 1
    }
  }
  return { size: count + quiet * 2, path }
}
