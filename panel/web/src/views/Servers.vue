<script setup lang="ts">
import { computed, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { ago, api, errorText, formatBytes, localTime, type Server } from '../api'
import { t } from '../i18n'
import { inProgress, isRunning, refreshTasks, runAction, tasksEnded, underWay } from '../tasks'
import { confirmAction, toast, usePoll } from '../ui'
import InstallCommand from '../components/InstallCommand.vue'
import IpCheckDialog from '../components/IpCheckDialog.vue'
import Modal from '../components/Modal.vue'
import RowMenu from '../components/RowMenu.vue'
import SecretText from '../components/SecretText.vue'
import Icon from '../components/Icon.vue'
import RkMark from '../components/RkMark.vue'

const servers = ref<Server[]>([])
const ipcheck = ref<Server | null>(null)
const loaded = ref(false)
// a server seen waiting to join, then online: its mark plays "joined" once (docs/DESIGN.md)
const justJoined = ref(new Set<number>())
async function load() {
  try {
    const before = new Map(servers.value.map((s) => [s.id, s.status]))
    servers.value = await api<Server[]>('/api/servers')
    for (const s of servers.value) {
      if (before.get(s.id) !== 'pending' || s.status !== 'online' || justJoined.value.has(s.id)) continue
      justJoined.value.add(s.id)
      toast(t('{name} 已接入', { name: s.name }))
    }
  } catch (e) { toast(errorText(e), 'err') } finally { loaded.value = true }
}
onMounted(load)
usePoll(load, 30000, () => servers.value.some((s) => s.status === 'leaving' || s.status === 'pending'), 4000)
watch(tasksEnded, load)

const STATUS_ZH = { online: '在线', pending: '待接入', offline: '离线', leaving: '卸载中' } as const
const statusText = (s: keyof typeof STATUS_ZH) => t(STATUS_ZH[s])
const outdated = (s: Server) => !!s.agent_version && !!s.agent_latest && s.agent_version !== s.agent_latest
const flag = (cc: string | null) => (cc && /^[A-Z]{2}$/.test(cc) ? String.fromCodePoint(...[...cc].map((c) => 0x1f1a5 + c.charCodeAt(0))) : '')

// ── adding one, and its install command ──────────────────────────────────────
const add = reactive({ open: false, name: '', note: '', error: '' })
/** One change at a time per server (its task, if it has one, is underWay). */
const keyOf = (s: { id: number }) => `server:${s.id}`
const command = ref<{ server: string; id: number; text: string; joining: boolean; joined?: boolean } | null>(null)
// seen online once: joined, even if it goes offline again while the dialog is open (the row shows that)
watch(() => !!command.value && servers.value.some((s) => s.id === command.value!.id && s.status === 'online'), (on) => { if (on && command.value) command.value.joined = true })
const submitAdd = () => runAction('server:new', t('添加服务器'), async () => {
  add.error = ''
  try {
    const name = add.name.trim().toLowerCase()
    const r = await api<{ id: number; install_command: string }>('/api/servers', { method: 'POST', body: JSON.stringify({ name, note: add.note.trim() }) })
    add.open = false
    command.value = { server: name, id: r.id, text: r.install_command, joining: true }
    add.name = add.note = ''
    await load()
  } catch (e) {
    add.error = errorText(e)
  }
})
// the server's install command: the same one while it is valid; 重新生成 makes
// a new one and the old one stops working
async function newCommand(s: { id: number; name: string }, fresh = false) {
  if (fresh && !(await confirmAction({ title: t('重新生成安装命令？'), ok: t('重新生成'), danger: true,
    body: t('之前给出的命令（包括新建节点时显示的）立即失效。命令被别人看到了才需要这样做。') }))) return
  await runAction(keyOf(s), t('{name} 的安装命令', { name: s.name }), async () => {
    try {
      const r = await api<{ install_command: string }>(`/api/servers/${s.id}/install-command`, { method: 'POST', body: JSON.stringify({ fresh }) })
      command.value = { server: s.name, id: s.id, text: r.install_command, joining: servers.value.find((x) => x.id === s.id)?.status === 'pending' }
      if (fresh) toast(t('已重新生成，旧命令已失效'))
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}

// ── editing: the note ────────────────────────────────────────────────────────
const edit = reactive({ server: null as Server | null, note: '', error: '' })
function openEdit(s: Server) {
  Object.assign(edit, { server: s, note: s.note, error: '' })
}
async function saveEdit() {
  const s = edit.server!
  await runAction(keyOf(s), t('保存 {name}', { name: s.name }), async () => {
    edit.error = ''
    try {
      await api(`/api/servers/${s.id}`, { method: 'PATCH', body: JSON.stringify({ note: edit.note }) })
      edit.server = null
      toast(t('已保存 {name}', { name: s.name }))
      await load()
    } catch (e) {
      edit.error = errorText(e)
    }
  })
}

// ── removing ─────────────────────────────────────────────────────────────────
// A joined, online server uninstalls on it what the panel made (its nodes,
// standalone Snell / ss-rust, roomkey-agent); an offline one (or one stuck
// leaving) can only be removed from the panel.
async function remove(s: Server) {
  // one already leaving that still syncs is asked again (the panel re-sends
  // its leave if it never went out); one that stopped syncing can only be forgotten
  const recent = !!s.last_seen && Date.now() - new Date(s.last_seen.replace(' ', 'T') + 'Z').getTime() < 3 * 60_000
  const retry = s.status === 'leaving' && recent
  const onServer = s.status === 'online' || retry
  const ok = await confirmAction(s.status === 'pending'
    ? { title: t('移除服务器 {name}？', { name: s.name }), body: t('它还没有接入，节点记录会一起删除。'), ok: t('移除'), danger: true }
    : retry
      ? { title: t('再次卸载 {name}？', { name: s.name }), ok: t('再次卸载'),
          body: t('{name} 正在卸载面板建的内容。没有进展的话，这会重新发出卸载。', { name: s.name }) }
    : onServer
      ? { title: t('移除服务器 {name}？', { name: s.name }), danger: true, ok: t('卸载并移除'), typed: s.name,
          body: t('服务器上由面板建的节点、独立安装的 Snell / ss-rust 和 roomkey-agent 会被卸载。\nroomkey 本身、内核和在服务器命令行里建的节点会保留。') }
      : { title: t('只从面板移除 {name}？', { name: s.name }), danger: true, ok: t('只从面板移除'),
          body: s.status === 'leaving' ? t('{name} 现在没有回应，无法在服务器上卸载。\n服务器上的节点和组件会保留；之后可以在服务器上执行 roomkey agent remove --yes 卸载组件。', { name: s.name })
            : t('{name} 现在离线，无法在服务器上卸载。\n服务器上的节点和组件会保留；之后可以在服务器上执行 roomkey agent remove --yes 卸载组件。', { name: s.name }) })
  if (!ok) return
  await runAction(keyOf(s), t('移除 {server}', { server: s.name }), async () => {
    try {
      await api(`/api/servers/${s.id}${onServer || s.status === 'pending' ? '' : '?force=1'}`, { method: 'DELETE' })
      toast(onServer ? t('正在卸载 {name} 上由面板建的内容，完成后它会从列表里消失', { name: s.name }) : t('{name} 已移除', { name: s.name }))
    } catch (e) {
      toast(errorText(e), 'err')
    }
    await load()
  })
}
// not while its update or its removal is working: one that is stuck can be removed
const cannotRemove = (s: Server) => isRunning(keyOf(s)) || (s.status === 'online' && updating(s)) || inProgress(['agent.leave'], s.id)

// the line under a server's name: its host name or note, when it says more than the name
const subName = (s: Server) => (s.hostname && s.hostname !== s.name ? s.hostname : s.note || '')

// ── roomkey-agent and roomkey on the server ──────────────────────────────────────────
// The same task: roomkey is updated first, then the roomkey-agent roomkey names is
// installed (a current one stays). The panel asks for the nodes' links again
// once the server reports the new roomkey version.
const updating = (s: Server) => underWay('agent.update', s.id) || isRunning(`update:${s.id}`)
async function upgrade(s: Server) {
  const agent = outdated(s)
  const ok = await confirmAction(agent
    ? { title: t('更新 {name}？', { name: s.name }), ok: t('更新'), body: t('roomkey-agent 从 {from} 更新到 {to}。运行中的节点会短暂重启（几秒），之后照常可用。', { from: s.agent_version ?? '', to: s.agent_latest ?? '' }) }
    : { title: t('更新 {name} 上的 roomkey？', { name: s.name }), ok: t('更新'), body: t('更新到最新版；运行中的内核会重启一下。更新后面板会重新取一次节点的链接和订阅（服务器下次报告版本时，最多一小时；点「诊断」立即生效）。') })
  if (!ok || updating(s)) return
  await runAction(`update:${s.id}`, t('更新 {server}', { server: s.name }), async () => {
    try {
      const r = await api<{ already?: boolean }>(`/api/servers/${s.id}/upgrade-agent`, { method: 'POST' })
      if (r.already) toast(t('{name} 已经在更新', { name: s.name }), 'info')
      else toast(agent ? t('已通知 {name} 更新，完成后版本列会变成 {v}', { name: s.name, v: s.agent_latest ?? '' }) : t('已通知 {name} 更新 roomkey', { name: s.name }))
      await refreshTasks()   // locked by the request until it is locked by its task
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}

// ── diagnostics ──────────────────────────────────────────────────────────────
type Check = { id?: string; status?: string; message?: string }
type Report = {
  stack_version?: string; agent_version?: string
  cores?: { core: string; installed: boolean; version: string; active: boolean }[] | null
  doctor?: { checks?: Check[]; results?: Check[] } | null
  nodes?: { items?: unknown[] } | null
  snell?: { installed: boolean; active: boolean; port: number | null; version: string } | null
  ss2022?: { installed: boolean; active: boolean; port: number | null; method: string } | null
}
const diag = ref<{ server: Server; at: string | null; pending: boolean; report: Report | null } | null>(null)
let poll: ReturnType<typeof setInterval> | undefined
async function readStatus(s: Server) {
  const r = await api<{ at: string | null; pending: boolean; report: Report | null }>(`/api/servers/${s.id}/status`)
  if (diag.value?.server.id !== s.id) return
  diag.value = { server: s, ...r }
  if (!r.pending) clearInterval(poll)
}
async function diagnose(s: Server) {
  clearInterval(poll)
  diag.value = { server: s, at: null, pending: true, report: null }
  await runAction(`diagnose:${s.id}`, t('诊断 {server}', { server: s.name }), async () => {
    try {
      await api(`/api/servers/${s.id}/status`, { method: 'POST' })
      await readStatus(s)
      if (diag.value?.server.id === s.id && diag.value.pending) poll = setInterval(() => readStatus(s).catch(() => undefined), 3000)
    } catch (e) {
      diag.value = null
      toast(errorText(e), 'err')
    }
  })
}
function closeDiag() {
  clearInterval(poll)
  diag.value = null
}
onUnmounted(() => clearInterval(poll))
const checks = (r: Report) => r.doctor?.checks ?? r.doctor?.results ?? []
// roomkey doctor says ok, skipped (nothing there to check), warning or critical
const QUIET = ['ok', 'pass', 'skipped', 'info']
const problems = (r: Report) => checks(r).filter((c) => c.status && !QUIET.includes(c.status))
const skipped = (r: Report) => checks(r).filter((c) => c.status === 'skipped').length
const leavingLong = (s: Server) => s.status === 'leaving'
// ── roomkey: the host name and the local page ─────────────────────────────────
const dns = ref<{ server: Server; name: string; error: string } | null>(null)
async function saveDns() {
  const d = dns.value!
  await runAction(keyOf(d.server), t('{name} 的域名', { name: d.server.name }), async () => {
    d.error = ''
    try {
      const r = await api<{ dns_name: string | null; dns_ip: string | null; dns_error: string | null }>(`/api/servers/${d.server.id}/dns`,
        { method: 'PUT', body: JSON.stringify({ dns_name: d.name }) })
      if (r.dns_error) d.error = r.dns_error
      else {
        toast(r.dns_name ? `${r.dns_name} → ${r.dns_ip ?? t('下次同步时更新')}` : t('已关闭域名跟随'))
        dns.value = null
      }
      await load()
    } catch (e) {
      d.error = errorText(e)
    }
  })
}
const local = ref<{ server: string; code: string; ssh: string | null; url: string; expires: number } | null>(null)
const sendingCode = (s: Server) => isRunning(`code:${s.id}`) || underWay('local.code', s.id)
const localPage = (s: Server) => runAction(`code:${s.id}`, t('发送 {server} 的本机页面代码', { server: s.name }), async () => {
  try {
    const r = await api<{ code: string; ssh: string | null; url: string; expires_in: number }>(`/api/servers/${s.id}/local-code`, { method: 'POST' })
    local.value = { server: s.name, code: r.code, ssh: r.ssh, url: r.url, expires: r.expires_in }
  } catch (e) {
    toast(errorText(e), 'err')
  }
})

const counts = computed(() => ({
  online: servers.value.filter((s) => s.status === 'online').length,
  outdated: servers.value.filter((s) => s.status === 'online' && outdated(s)).length,
}))
</script>

<template>
  <div class="page-head">
    <div>
      <h1>{{ t('服务器') }}</h1>
      <p>{{ t('{n} 台，{on} 台在线。', { n: servers.length, on: counts.online }) }}<template v-if="counts.outdated">{{ t('{n} 台可更新。', { n: counts.outdated }) }}</template>
        {{ t('服务器主动连接面板，不用开放任何端口。') }}</p>
    </div>
    <div class="page-actions">
      <button class="btn primary" data-test="add-server-open" @click="add.open = true"><Icon name="plus" />{{ t('添加服务器') }}</button>
    </div>
  </div>

  <div>
    <div class="table-wrap">
      <table class="cards">
        <thead><tr><th>{{ t('服务器') }}</th><th>{{ t('状态') }}</th><th>{{ t('地址') }}</th><th>{{ t('版本') }}</th><th class="num">{{ t('节点') }}</th><th class="num">{{ t('本月流量') }}</th><th class="actions"><span class="sr-only">{{ t('操作') }}</span></th></tr></thead>
        <tbody>
          <tr v-for="s in servers" :key="s.id" :data-test="`server-${s.name}`" :data-status="s.status">
            <td><b>{{ s.name }}</b><span v-if="subName(s)" class="sub">{{ subName(s) }}</span></td>
            <td>
              <span class="status" :class="s.status">
                <RkMark v-if="s.status === 'online'" class="status-mark" :state="justJoined.has(s.id) ? 'joined' : 'online'" decorative
                        @end="justJoined.delete(s.id)" />
                <span v-else class="dot" />{{ statusText(s.status) }}</span>
              <span v-if="s.leave_error" class="badge err" :title="s.leave_error">{{ t('卸载失败') }}</span>
              <span class="sub" :title="localTime(s.last_seen)">{{ s.last_seen ? t('同步于 {when}', { when: ago(s.last_seen) }) : t('从未同步') }}</span>
            </td>
            <td>
              <span class="mono">{{ s.last_ip ?? '—' }}</span>
              <span v-if="s.dns_name" class="sub mono" :title="s.dns_error ?? (s.dns_ip ? t('已指向 {ip}', { ip: s.dns_ip }) : t('下次同步时更新'))">
                {{ s.dns_name }}<span v-if="s.dns_error" class="badge err">{{ t('DNS 出错') }}</span></span>
              <span v-if="s.asn" class="sub">{{ flag(s.country) }} AS{{ s.asn }}{{ s.country ? ` · ${s.country}` : '' }}</span>
              <span v-if="s.users_error" class="badge warn" :title="s.users_error">{{ t('用户未下发') }}</span>
            </td>
            <td :data-label="t('版本')" class="wide-phone">
              <span>agent {{ s.agent_version ?? '—' }}
                <span v-if="updating(s)" class="badge info" :data-test="`updating-${s.name}`">{{ t('更新中…') }}</span>
                <button v-else-if="outdated(s) && s.status === 'online'" class="badge accent link-btn" style="border: 0" :title="t('roomkey-agent 可更新到 {v}', { v: s.agent_latest ?? '' })"
                        :data-test="`upgrade-badge-${s.name}`" @click="upgrade(s)">{{ t('可更新') }}</button></span>
              <span class="sub">roomkey {{ s.stack_version ?? '—' }}</span>
            </td>
            <td class="num" :data-label="t('节点')">{{ s.node_count }}</td>
            <td class="num" :data-label="t('本月流量')">{{ formatBytes(s.traffic_used) }}</td>
            <td class="actions">
              <span class="row-actions">
                <button class="btn small ghost" :disabled="s.status === 'pending' || s.status === 'leaving' || isRunning(`diagnose:${s.id}`)" :data-test="`diagnose-${s.name}`" @click="diagnose(s)"><Icon name="stethoscope" />{{ t('诊断') }}</button>
                <button class="btn small ghost" :disabled="isRunning(keyOf(s))" :data-test="`command-${s.name}`" @click="newCommand(s)"><Icon name="terminal" />{{ t('安装命令') }}</button>
                <RowMenu :test="`more-${s.name}`">
                  <button v-if="updating(s)" type="button" disabled :data-test="`updating-menu-${s.name}`"><Icon name="upload" />{{ t('更新中…') }}</button>
                  <button v-else-if="outdated(s)" type="button" :disabled="s.status !== 'online'" :data-test="`upgrade-agent-${s.name}`" @click="upgrade(s)"><Icon name="upload" />{{ t('更新这台服务器') }}</button>
                  <button v-else type="button" :disabled="s.status !== 'online'" :data-test="`update-roomkey-${s.name}`" @click="upgrade(s)"><Icon name="upload" />{{ t('更新 roomkey') }}</button>
                  <button type="button" :disabled="s.status !== 'online'" :data-test="`ipcheck-${s.name}`" @click="ipcheck = s"><Icon name="nodes" />{{ t('IP 质量与解锁') }}</button>
                  <button type="button" :data-test="`edit-server-${s.name}`" @click="openEdit(s)"><Icon name="edit" />{{ t('备注') }}</button>
                  <button type="button" :data-test="`dns-${s.name}`" @click="dns = { server: s, name: s.dns_name ?? '', error: '' }"><Icon name="link" />{{ t('域名跟随 IP') }}</button>
                  <button type="button" :disabled="s.status !== 'online' || sendingCode(s)" :title="sendingCode(s) ? t('上一个代码还在发送，几秒后再试') : undefined" :data-test="`local-${s.name}`" @click="localPage(s)"><Icon name="terminal" />{{ t('本机页面') }}</button>
                  <hr>
                  <button type="button" class="danger" :disabled="cannotRemove(s)" :title="s.status === 'online' && updating(s) ? t('正在更新，等它完成后再移除') : undefined" :data-test="`remove-${s.name}`" @click="remove(s)"><Icon name="trash" />{{ leavingLong(s) ? t('只从面板移除') : t('移除') }}</button>
                </RowMenu>
              </span>
            </td>
          </tr>
        </tbody>
      </table>
      <div v-if="!loaded" class="skeleton-rows"><div v-for="i in 3" :key="i" class="skeleton" style="height: 26px" /></div>
      <div v-else-if="!servers.length" class="empty">
        <p>{{ t('还没有服务器。添加一台，在它上面以 root 执行给出的命令即可接入（没装 roomkey 也可以）。') }}</p>
        <button class="btn primary" @click="add.open = true"><Icon name="plus" />{{ t('添加服务器') }}</button>
      </div>
    </div>
  </div>

  <!-- roomkey: the host name that follows the server's address -->
  <Modal v-if="dns" :title="t('{name} 的域名', { name: dns.server.name })" size="narrow" @close="dns = null">
    <template #subtitle><p>{{ t('面板把这个域名的 A 记录一直指向服务器当前的 IPv4（{ip}），不走 Cloudflare 代理。节点地址填这个域名，换 IP 后客户端不用改。', { ip: dns.server.last_ip ?? t('还没同步过') }) }}</p></template>
    <div class="dialog-body">
      <div class="field">
        <label>{{ t('域名') }}</label>
        <input v-model="dns.name" class="input mono" placeholder="n1.example.com" data-test="dns-name" @keydown.enter.prevent="saveDns">
        <div class="help">{{ t('要在 Cloudflare 管理的域名下，并设置 Worker 密钥 CF_DNS_TOKEN（权限：区域 · DNS · 编辑）。留空关闭。不要用带 vpn 的名字。') }}</div>
      </div>
      <div v-if="dns.error" class="notice err">{{ dns.error }}</div>
    </div>
    <template #foot>
      <button class="btn ghost" type="button" @click="dns = null">{{ t('取消') }}</button>
      <button class="btn primary" type="button" :disabled="isRunning(keyOf(dns.server))" data-test="dns-save" @click="saveDns">{{ isRunning(keyOf(dns.server)) ? t('更新中…') : t('保存') }}</button>
    </template>
  </Modal>

  <Modal v-if="local" :title="t('{name} 的本机页面', { name: local.server })" size="narrow" @close="local = null">
    <template #subtitle><p>{{ t('本机页面只监听服务器的 127.0.0.1，要先用 SSH 转发端口，再在自己电脑的浏览器里打开。') }}</p></template>
    <div class="dialog-body">
      <div class="field"><label>{{ t('1. 在自己电脑上运行') }}</label>
        <SecretText v-if="local.ssh" :value="local.ssh" test="local-ssh" :copied="t('已复制命令')" />
        <code v-else class="mono">ssh -L 2096:127.0.0.1:2096 root@&lt;server&gt;</code>
      </div>
      <div class="field"><label>{{ t('2. 浏览器打开') }}</label><code class="mono">{{ local.url }}</code></div>
      <div class="field"><label>{{ t('3. 输入一次性代码') }}</label>
        <div class="local-code" data-test="local-code">{{ local.code }}</div>
        <div class="help">{{ t('{n} 分钟内有效，只能用一次。服务器在下次同步（几秒内）后才认这个代码。', { n: Math.round(local.expires / 60) }) }}</div>
      </div>
    </div>
    <template #foot><button class="btn primary" type="button" @click="local = null">{{ t('好') }}</button></template>
  </Modal>

  <!-- add a server -->
  <Modal v-if="add.open" :title="t('添加服务器')" :subtitle="t('添加后会给出一条一键命令：在服务器上以 root 执行，它会装好 roomkey 并接入面板。')" size="narrow" @close="add.open = false">
    <form class="dialog-body" @submit.prevent="submitAdd">
      <div v-if="add.error" class="errors">{{ add.error }}</div>
      <div class="field">
        <label>{{ t('名称') }}</label>
        <input v-model="add.name" class="input" :placeholder="t('例如 hk1')" data-test="server-name">
        <div class="help">{{ t('小写字母、数字和 -，1-32 位；节点和订阅里用它称呼这台服务器。') }}</div>
      </div>
      <div class="field"><label>{{ t('备注（可选）') }}</label><input v-model="add.note" class="input" :placeholder="t('例如 香港 CN2，月付')"></div>
      <button type="submit" hidden />
    </form>
    <template #foot>
      <button class="btn ghost" type="button" @click="add.open = false">{{ t('取消') }}</button>
      <button class="btn primary" type="button" :disabled="isRunning('server:new') || !add.name.trim()" data-test="add-server" @click="submitAdd">{{ t('添加') }}</button>
    </template>
  </Modal>

  <!-- the install command -->
  <Modal v-if="command" :title="t('{name} 的安装命令', { name: command.server })" @close="command = null">
    <div class="dialog-body" data-test="server-command">
      <p style="margin-top: 0">{{ t('在 {name} 上以 root 执行：', { name: command.server }) }}</p>
      <InstallCommand :command="command.text" />
      <p v-if="command.joining" class="join-wait" data-test="join-wait">
        <RkMark class="inline-mark" :state="command.joined ? 'done' : 'loading'" decorative />
        {{ command.joined ? t('{name} 已接入', { name: command.server }) : t('等 {name} 接入…', { name: command.server }) }}
      </p>
      <p class="help">{{ t('24 小时内有效，只能用一次；再点“安装命令”看到的还是这一条。命令里的令牌能让一台机器以这台服务器的身份接入，不要外传。') }}</p>
    </div>
    <template #foot>
      <button class="btn ghost danger left" type="button" :disabled="isRunning(keyOf(command))" data-test="regenerate-command" @click="newCommand({ id: command.id, name: command.server }, true)">{{ t('重新生成') }}</button>
      <button class="btn primary" type="button" @click="command = null">{{ t('完成') }}</button>
    </template>
  </Modal>

  <!-- the note -->
  <Modal v-if="edit.server" :title="`${edit.server.name}`" :subtitle="t('备注')" size="narrow" @close="edit.server = null">
    <form class="dialog-body" @submit.prevent="saveEdit">
      <div v-if="edit.error" class="errors">{{ edit.error }}</div>
      <div class="field"><label>{{ t('备注') }}</label><input v-model="edit.note" class="input" data-test="server-note"></div>
      <button type="submit" hidden />
    </form>
    <template #foot>
      <button class="btn ghost" type="button" @click="edit.server = null">{{ t('取消') }}</button>
      <button class="btn primary" type="button" :disabled="isRunning(keyOf(edit.server))" data-test="save-server" @click="saveEdit">{{ t('保存') }}</button>
    </template>
  </Modal>

  <IpCheckDialog v-if="ipcheck" :server="ipcheck" @close="ipcheck = null" />

  <!-- diagnostics -->
  <Modal v-if="diag" :title="t('{name} 的诊断', { name: diag.server.name })" @close="closeDiag">
    <div class="dialog-body" data-test="diagnostics">
      <p class="muted" style="margin-top: 0">
        <span v-if="diag.pending"><RkMark class="inline-mark" state="loading" mono decorative /> {{ t('正在收集（roomkey doctor、内核、节点）…') }}</span>
        <span v-else>{{ t('收集于 {when}', { when: localTime(diag.at) }) }}</span>
      </p>
      <dl v-if="diag.report" class="facts">
        <dt>{{ t('roomkey 版本') }}</dt><dd>{{ diag.report.stack_version || '—' }}</dd>
        <dt>roomkey-agent</dt><dd>{{ diag.report.agent_version || '—' }}</dd>
        <dt>{{ t('内核') }}</dt>
        <dd data-test="diag-cores">
          <span v-for="c in diag.report.cores ?? []" :key="c.core" class="label-chip">
            {{ c.core }}: {{ c.installed ? `${c.version} ${c.active ? t('（运行中）') : t('（未运行）')}` : t('未安装') }}
          </span>
        </dd>
        <dt>{{ t('独立 Snell') }}</dt><dd>{{ diag.report.snell?.installed ? t('v{v}，端口 {port}，{state}', { v: diag.report.snell.version, port: diag.report.snell.port ?? '—', state: diag.report.snell.active ? t('运行中') : t('未运行') }) : t('未安装') }}</dd>
        <dt>{{ t('独立 SS2022') }}</dt><dd>{{ diag.report.ss2022?.installed ? t('{m}，端口 {port}，{state}', { m: diag.report.ss2022.method, port: diag.report.ss2022.port ?? '—', state: diag.report.ss2022.active ? t('运行中') : t('未运行') }) : t('未安装') }}</dd>
        <dt>{{ t('节点') }}</dt><dd>{{ t('{n} 个（roomkey 里）', { n: diag.report.nodes?.items?.length ?? 0 }) }}</dd>
        <dt>roomkey doctor</dt>
        <dd data-test="diag-doctor">
          {{ t('{n} 项检查，', { n: checks(diag.report).length }) }}{{ problems(diag.report).length ? t('{n} 项需要注意', { n: problems(diag.report).length }) : t('都正常') }}<span v-if="skipped(diag.report)" class="muted">{{ t('（{n} 项没有可查的，跳过）', { n: skipped(diag.report) }) }}</span>
          <ul v-if="problems(diag.report).length" class="problems">
            <li v-for="p in problems(diag.report)" :key="p.id" :style="p.status === 'critical' ? { color: 'var(--err)' } : undefined">
              {{ p.status === 'critical' ? t('严重') : t('注意') }}: {{ p.message }}
            </li>
          </ul>
        </dd>
      </dl>
      <div v-else-if="!diag.pending" class="muted">{{ t('还没有诊断结果。') }}</div>
    </div>
    <template #foot><button class="btn primary" type="button" data-test="diag-close" @click="closeDiag">{{ t('关闭') }}</button></template>
  </Modal>
</template>

<style scoped>
.local-code { font: 600 26px/1.2 var(--mono); letter-spacing: .12em; padding: 10px 0 }
</style>
