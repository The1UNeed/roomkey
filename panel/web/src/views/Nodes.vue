<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { PROTOCOLS, ENGINE_LABELS, findVariant, type Engine } from '@shared/protocols'
import { api, errorText, formatBytes, nodeStatus, type PanelNode, type Server } from '../api'
import { t } from '../i18n'
import { protoText } from '../locales/protocols'
import { anyUnderWay, inProgress, isRunning, runAction, tasksEnded, underWay } from '../tasks'
import { confirmAction, toast, usePoll } from '../ui'
import NodeDialog from '../components/NodeDialog.vue'
import SecretText from '../components/SecretText.vue'
import Modal from '../components/Modal.vue'
import RowMenu from '../components/RowMenu.vue'
import Icon from '../components/Icon.vue'
import RkMark from '../components/RkMark.vue'

const nodes = ref<PanelNode[]>([])
const servers = ref<Server[]>([])
const loaded = ref(false)
const dialog = ref(false)
const editing = ref<PanelNode | null>(null)

async function load() {
  try {
    ;[nodes.value, servers.value] = await Promise.all([api<PanelNode[]>('/api/nodes'), api<Server[]>('/api/servers')])
  } catch (e) {
    toast(errorText(e), 'err')
  } finally {
    loaded.value = true
  }
}
onMounted(load)
// every few seconds while a change is on its way to a server, else every half minute
usePoll(load, 30000, () => nodes.value.some((n) => n.status === 'queued' || n.status === 'deleting'))
watch(tasksEnded, load)

const proto = (id: string) => PROTOCOLS.find((p) => p.id === id)
const serverName = (id: number) => servers.value.find((s) => s.id === id)?.name ?? '?'

// ── search and filters ───────────────────────────────────────────────────────
const q = ref('')
const fServer = ref<number | ''>('')
const fStatus = ref('')
const fProto = ref('')
const PAGE = 50
const page = ref(1)
const shown = computed(() => {
  const needle = q.value.trim().toLowerCase()
  return nodes.value.filter((n) =>
    (!needle || n.name.toLowerCase().includes(needle) || n.display_name.toLowerCase().includes(needle) || n.address.toLowerCase().includes(needle) ||
      n.labels.some((l) => l.toLowerCase().includes(needle)) || String(n.public_port ?? n.port) === needle) &&
    (fServer.value === '' || n.server_id === fServer.value) &&
    (!fStatus.value || (fStatus.value === 'paused' ? n.traffic_paused : n.status === fStatus.value)) &&
    (!fProto.value || n.protocol === fProto.value))
})
const pages = computed(() => Math.max(1, Math.ceil(shown.value.length / PAGE)))
const rows = computed(() => shown.value.slice((page.value - 1) * PAGE, page.value * PAGE))
watch([q, fServer, fStatus, fProto], () => { page.value = 1 })
const filtered = computed(() => !!(q.value || fServer.value !== '' || fStatus.value || fProto.value))
const usedProtocols = computed(() => PROTOCOLS.filter((p) => nodes.value.some((n) => n.protocol === p.id)))

// ── the share link (masked until asked for) ──────────────────────────────────
const link = ref<{ node: PanelNode; content: string; format: string } | null>(null)
async function showLink(n: PanelNode) {
  try {
    const r = await api<{ content: string; format: string }>(`/api/nodes/${n.id}/link`)
    link.value = { node: n, ...r }
  } catch (e) {
    toast(errorText(e), 'err')
  }
}

async function remove(n: PanelNode) {
  // A node whose server never answers again stays in 删除中 for ever, so that
  // state must still offer a way out: forget it here, as a server can be.
  const stuck = n.status === 'deleting'
  const ok = await confirmAction(stuck
    ? { title: t('只从面板移除 {name}？', { name: n.name }), danger: true, ok: t('只从面板移除'),
        body: t('它一直停在删除中，服务器没有回应。\n服务器上的节点不会被删掉；那台机器如果还在，请在它上面执行 roomkey node delete 清理。') }
    : { title: t('删除节点 {name}？', { name: n.name }), danger: true, ok: t('删除'), body: t('服务器上的节点也会一起删除，订阅里随之消失。') })
  if (!ok) return
  await runAction(`node:${n.id}`, t('删除节点 {node}', { node: n.name }), async () => {
    try {
      await api(`/api/nodes/${n.id}${stuck ? '?force=1' : ''}`, { method: 'DELETE' })
      toast(stuck ? t('{name} 已从面板移除', { name: n.name }) : t('正在删除 {name}', { name: n.name }))
      await load()
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
// its removal is working: 强制移除 is for one that is stuck
const removing = (n: PanelNode) => isRunning(`node:${n.id}`) || inProgress(['node.delete', 'standalone.remove'], n.server_id, n.id)
// servers report every ten minutes; this asks them now
// (the list loads again as each one answers)
const refreshing = computed(() => isRunning('traffic:refresh') || anyUnderWay('traffic.report'))
const refresh = () => runAction('traffic:refresh', t('刷新流量'), async () => {
  try {
    const r = await api<{ servers: number }>('/api/traffic/refresh', { method: 'POST' })
    toast(r.servers ? t('已向 {n} 台服务器要最新计数，几秒后更新', { n: r.servers }) : t('没有在线的服务器'), 'info')
  } catch (e) {
    toast(errorText(e), 'err')
  }
})
async function resetTraffic(n: PanelNode) {
  if (!(await confirmAction({ title: t('重置 {name} 的流量？', { name: n.name }), body: t('从 0 重新计算；超额暂停的节点会恢复。'), ok: t('重置') }))) return
  await runAction(`node:${n.id}`, t('重置节点 {node} 的流量', { node: n.name }), async () => {
    try {
      await api(`/api/nodes/${n.id}/traffic/reset`, { method: 'POST' })
      toast(t('已通知 {name}，几秒后生效', { name: serverName(n.server_id) }))
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
function openNew() {
  editing.value = null
  dialog.value = true
}
function openEdit(n: PanelNode) {
  editing.value = n
  dialog.value = true
}
const busy = (n: PanelNode) => n.status === 'queued' || n.status === 'deleting' || isRunning(`node:${n.id}`)
/** The reason a node failed, shown on its own line under the row. */
const failedWhy = (n: PanelNode) => (n.status === 'failed' ? n.last_error : null)
const STATUSES = ['applied', 'queued', 'waiting', 'failed', 'deleting'] as const
const totalUsed = computed(() => nodes.value.reduce((a, n) => a + n.traffic_used, 0))
const pct = (n: PanelNode) => (n.traffic_limit_gb > 0 ? Math.min(100, (n.traffic_used / (n.traffic_limit_gb * 1024 ** 3)) * 100) : 0)
</script>

<template>
  <div class="page-head">
    <div><h1>{{ t('节点') }}</h1><p>{{ t('朋友们连接的入口。新建和修改几秒内同步到服务器；本月流量按各服务器的计数，每 10 分钟上报一次。') }}</p></div>
    <div class="page-actions">
      <button class="btn" :disabled="refreshing" data-test="traffic-refresh" @click="refresh">
        <RkMark v-if="refreshing" class="inline-mark" state="loading" mono decorative /><Icon v-else name="refresh" />{{ refreshing ? t('正在向服务器获取…') : t('刷新流量') }}
      </button>
      <button class="btn primary" data-test="new-node" @click="openNew"><Icon name="plus" />{{ t('新建节点') }}</button>
    </div>
  </div>
  <div>
    <div class="toolbar">
      <input v-model="q" class="input search" type="search" :placeholder="t('搜索名称、地址、端口、标签')" data-test="node-search">
      <select v-model="fServer" class="select" data-test="node-filter-server">
        <option value="">{{ t('全部服务器') }}</option>
        <option v-for="s in servers" :key="s.id" :value="s.id">{{ s.name }}</option>
      </select>
      <select v-model="fProto" class="select">
        <option value="">{{ t('全部协议') }}</option>
        <option v-for="p in usedProtocols" :key="p.id" :value="p.id">{{ p.label }}</option>
      </select>
      <select v-model="fStatus" class="select">
        <option value="">{{ t('全部状态') }}</option>
        <option v-for="st in STATUSES" :key="st" :value="st">{{ nodeStatus(st) }}</option>
        <option value="paused">{{ t('超额暂停') }}</option>
      </select>
      <span class="grow" />
      <span class="muted">{{ t('{n} 个节点', { n: filtered ? `${shown.length} / ${nodes.length}` : nodes.length }) }} · {{ t('本月 {v}', { v: formatBytes(totalUsed) }) }}</span>
    </div>
    <div class="table-wrap">
      <table class="cards">
        <thead>
          <tr><th>{{ t('节点') }}</th><th>{{ t('状态') }}</th><th>{{ t('协议') }}</th><th>{{ t('服务器') }}</th><th>{{ t('地址') }}</th><th>{{ t('本月流量') }}</th><th>{{ t('标签') }}</th><th class="actions"><span class="sr-only">{{ t('操作') }}</span></th></tr>
        </thead>
        <tbody>
          <template v-for="n in rows" :key="n.id">
          <tr :data-test="`node-${n.name}`" :data-status="n.status" :class="{ 'has-note': failedWhy(n) }">
            <td><b>{{ n.name }}</b><span class="sub">{{ n.display_name ? `${n.display_name} · ` : '' }}#{{ n.id }}</span></td>
            <td>
              <span class="status" :class="n.status" :title="n.last_error ?? ''"><span class="dot" />{{ nodeStatus(n.status) }}</span>
              <span v-if="n.traffic_paused" class="badge warn" :title="t('超出流量上限，已暂停')">{{ t('超额暂停') }}</span>
              <span v-if="n.last_error && n.status !== 'failed'" class="badge err" :title="n.last_error">!</span>
            </td>
            <td>
              <span class="proto-tag"><span class="dot" :style="{ background: proto(n.protocol)?.color }" />
                {{ proto(n.protocol)?.label }}<template v-if="(proto(n.protocol)?.variants.length ?? 0) > 1"> · {{ protoText(findVariant(n.protocol, n.variant)?.label ?? '') }}</template>
              </span>
              <span class="sub" :title="t('运行方式')">{{ protoText(ENGINE_LABELS[n.engine as Engine] ?? n.engine) }}</span>
            </td>
            <td :data-label="t('服务器')">{{ serverName(n.server_id) }}</td>
            <td class="mono">{{ n.address }}:{{ n.public_port ?? n.port }}<span v-if="n.mount_443" class="badge info">{{ t('443 复用') }}</span></td>
            <td :data-label="t('本月流量')">
              <span class="small num">{{ formatBytes(n.traffic_used) }}</span><span class="small faint"> / {{ n.traffic_limit_gb ? `${n.traffic_limit_gb} GB` : t('不限') }}</span>
              <div v-if="n.traffic_limit_gb" class="meter" style="margin-top: 3px"><span :class="{ over: pct(n) >= 80, full: pct(n) >= 100 }" :style="{ width: `${pct(n)}%` }" /></div>
            </td>
            <td><span v-for="l in n.labels" :key="l" class="label-chip">{{ l }}</span></td>
            <td class="actions">
              <span class="row-actions">
                <button class="btn small ghost" :disabled="!n.has_link" :data-test="`link-${n.name}`" @click="showLink(n)"><Icon name="link" />{{ t('链接') }}</button>
                <button class="btn small ghost" :disabled="busy(n)" :data-test="`edit-${n.name}`" @click="openEdit(n)"><Icon name="edit" />{{ t('编辑') }}</button>
                <RowMenu :test="`more-${n.name}`">
                  <button type="button" :disabled="busy(n) || n.status !== 'applied' || underWay('traffic.reset', n.server_id, n.id)" @click="resetTraffic(n)"><Icon name="refresh" />{{ t('重置流量') }}</button>
                  <hr>
                  <button type="button" class="danger" :disabled="n.status === 'queued' || removing(n)" :title="n.status === 'queued' ? t('正在下发，等它完成后再删') : removing(n) ? t('正在删除，等它完成') : undefined" :data-test="`delete-${n.name}`" @click="remove(n)">
                    <Icon name="trash" />{{ removing(n) ? t('删除中…') : n.status === 'deleting' ? t('强制移除') : t('删除') }}
                  </button>
                </RowMenu>
              </span>
            </td>
          </tr>
          <!-- why it failed, on a line of its own under the row: in the status
               cell it widened the table until Edit and Delete were out of view -->
          <tr v-if="failedWhy(n)" class="row-note" :data-test="`node-error-${n.name}`">
            <td />
            <td colspan="7">{{ failedWhy(n) }}</td>
          </tr>
          </template>
        </tbody>
      </table>
      <div v-if="!loaded" class="skeleton-rows"><div v-for="i in 4" :key="i" class="skeleton" style="height: 22px" /></div>
      <div v-else-if="!nodes.length" class="empty">
        <p>{{ t('还没有节点。新建一个，面板会给出服务器上要执行的一键命令。') }}</p>
        <button class="btn primary" @click="openNew"><Icon name="plus" />{{ t('新建节点') }}</button>
      </div>
      <div v-else-if="!shown.length" class="empty">{{ t('没有符合条件的节点。') }}</div>
    </div>
    <div v-if="pages > 1" class="pager">
      <button class="btn small" :disabled="page === 1" @click="page--">{{ t('上一页') }}</button>
      <span>{{ page }} / {{ pages }}</span>
      <button class="btn small" :disabled="page === pages" @click="page++">{{ t('下一页') }}</button>
    </div>
  </div>

  <NodeDialog v-if="dialog" :servers="servers" :node="editing" :nodes="nodes" @close="dialog = false; load()" @created="load" />
  <Modal v-if="link" :title="link.format === 'surge' ? t('{name} 的 Surge 配置行', { name: link.node.name }) : t('{name} 的链接', { name: link.node.name })" @close="link = null">
    <div class="dialog-body">
      <SecretText :value="link.content" test="node-link" :copied="t('已复制链接')" />
      <p class="help">{{ t('链接里有节点本身的密码（不是哪个用户的）：只给你自己的设备用。给朋友请在「用户」页发他们自己的链接。') }}</p>
    </div>
    <template #foot><button class="btn primary" type="button" @click="link = null">{{ t('完成') }}</button></template>
  </Modal>
</template>

