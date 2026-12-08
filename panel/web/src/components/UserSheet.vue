<script setup lang="ts">
// One person, from the side: their link, how much they used (this period, and
// day by day for 30 days), on which servers, from which addresses, and what
// can be done about it.
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { api, ago, beijingDate, errorText, formatBytes, lastDays, localTime, USER_STATE_CLASS, userState, type PanelUser, type RuleSet, type Templates } from '../api'
import { t } from '../i18n'
import { isRunning, runAction } from '../tasks'
import { confirmAction, toast } from '../ui'
import StackedBars from './StackedBars.vue'
import SecretText from './SecretText.vue'
import RowMenu from './RowMenu.vue'
import Fob from './Fob.vue'
import Icon from './Icon.vue'
import RkMark from './RkMark.vue'
import ImportCodes from './ImportCodes.vue'

const props = defineProps<{ id: number; color: string }>()
const emit = defineEmits<{ close: []; edit: [PanelUser]; changed: [] }>()
const u = ref<PanelUser | null>(null)

// only the latest load counts: an older answer (another person, or the same
// one asked for again since) is dropped
let loads = 0
async function load() {
  const n = ++loads
  try {
    const r = await api<PanelUser>(`/api/users/${props.id}`)
    if (n === loads) u.value = r
  } catch (e) {
    if (n === loads) { toast(errorText(e), 'err'); emit('close') }
  }
}
// another person: nothing of the last one stays on screen (or actionable) while theirs loads
watch(() => props.id, () => { u.value = null; load() }, { immediate: true })
function onKey(e: KeyboardEvent) { if (e.key === 'Escape' && !e.defaultPrevented) emit('close') }
onMounted(() => document.addEventListener('keydown', onKey))
onUnmounted(() => document.removeEventListener('keydown', onKey))

// the window as of the last load (a sheet left open past midnight moves on with it)
const days = computed(() => { void u.value; return lastDays(30) })
const daily = computed(() => {
  const m = new Map((u.value?.daily ?? []).map((d) => [d.day, d.bytes]))
  return [{ key: 'u', name: u.value?.name ?? '', color: props.color, values: days.value.map((d) => m.get(d) ?? 0) }]
})
const thirty = computed(() => daily.value[0].values.reduce((a, v) => a + v, 0))
const pct = computed(() => u.value?.quota_total_bytes ? Math.min(100, Math.round((u.value.used_total_bytes / u.value.quota_total_bytes) * 100)) : 0)
const tokenOf = (url?: string) => url?.split('/sub/')[1] ?? ''
const expiry = computed(() => {
  const x = u.value
  if (!x) return ''
  return x.expires_at ? beijingDate(x.expires_at) : x.first_use_days ? t('首次使用后 {n} 天', { n: x.first_use_days }) : t('长期')
})
const most = computed(() => Math.max(1, ...(u.value?.servers ?? []).map((s) => s.used_bytes)))

// one change at a time per person, whichever it is
const busy = computed(() => isRunning(`user:${props.id}`))
// the actions go to the person the confirmation named, whatever the sheet shows by then
async function act(path: string, msg: string, confirm: { title: string; body: string; ok: string }) {
  const id = u.value!.id
  if (!(await confirmAction({ ...confirm, danger: true }))) return
  await runAction(`user:${id}`, confirm.title.replace(/[？?]$/, ''), async () => {
    try {
      const r = await api<PanelUser>(`/api/users/${id}/${path}`, { method: 'POST' })
      if (id === props.id) u.value = r
      toast(msg)
      emit('changed')
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
async function toggle() {
  const x = u.value!
  await runAction(`user:${x.id}`, t('保存 {name}', { name: x.name }), async () => {
    try {
      await api(`/api/users/${x.id}`, { method: 'PATCH', body: JSON.stringify({ enabled: !x.enabled }) })
      toast(x.enabled ? t('已停用 {name}', { name: x.name }) : t('已启用 {name}', { name: x.name }))
      await load()
      emit('changed')
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
async function remove() {
  const x = u.value!
  if (!(await confirmAction({ title: t('删除用户 {name}？', { name: x.name }), body: t('所有服务器上都会删掉这个用户，订阅链接失效。'), ok: t('删除'), danger: true, typed: x.name }))) return
  await runAction(`user:${x.id}`, t('删除用户'), async () => {
    try {
      await api(`/api/users/${x.id}`, { method: 'DELETE' })
      toast(t('已删除 {name}', { name: x.name }))
      emit('changed')
      emit('close')
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
// ── routing: the rule set and templates their subscription uses ──
const ruleSets = ref<RuleSet[]>([])
const tpl = ref<Templates | null>(null)
onMounted(() => {
  Promise.all([api<RuleSet[]>('/api/rule-sets'), api<Templates>('/api/templates')])
    .then(([r, x]) => { ruleSets.value = r; tpl.value = x }).catch((e) => toast(errorText(e), 'err'))
})
// the formats the admin has templates of: only those can be chosen
const templateFormats = computed(() => Object.entries(tpl.value?.formats ?? {})
  .map(([id, label]) => ({ id, label, custom: (tpl.value?.custom ?? []).filter((x) => x.format === id) }))
  .filter((f) => f.custom.length))
const ownTemplates = computed(() => Object.keys(u.value?.templates ?? {}).length)
async function saveRouting(change: { rule_set_id?: number | null; templates?: Record<string, number> }, done: string) {
  const x = u.value!
  await runAction(`user:${x.id}`, t('保存 {name}', { name: x.name }), async () => {
    try {
      const r = await api<PanelUser>(`/api/users/${x.id}/routing`, { method: 'PUT', body: JSON.stringify(change) })
      if (x.id === props.id) u.value = r
      toast(done)
      emit('changed')
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
function chooseRuleSet(value: string) {
  const set = ruleSets.value.find((r) => r.id === Number(value))
  void saveRouting({ rule_set_id: set ? set.id : null },
    set ? t('{name} 改用规则集 {set}，下次更新订阅时生效', { name: u.value!.name, set: set.name }) : t('{name} 不再用分流规则集', { name: u.value!.name }))
}
function chooseTemplate(format: string, value: string) {
  const templates = { ...u.value!.templates }
  if (value) templates[format] = Number(value)
  else delete templates[format]
  void saveRouting({ templates }, t('已保存 {name} 的模板', { name: u.value!.name }))
}
defineExpose({ reload: load })
</script>

<template>
  <div class="sheet-overlay" @click="emit('close')" />
  <aside class="sheet" role="dialog" aria-modal="true" :aria-label="u?.name ?? ''" data-test="user-sheet">
    <div class="sheet-head">
      <div style="min-width: 0; flex: 1">
        <h2><Fob :color="color" />{{ u?.name ?? '…' }}</h2>
        <p v-if="u">
          <span class="status" :class="USER_STATE_CLASS[u.state]"><span class="dot" />{{ userState(u.state) }}</span>
          <span v-if="u.note" class="muted"> — {{ u.note }}</span>
        </p>
      </div>
      <button type="button" class="dialog-close" :aria-label="t('关闭')" data-test="dialog-close" @click="emit('close')"><Icon name="x" /></button>
    </div>

    <div v-if="!u" class="sheet-body"><div class="skeleton" style="height: 260px" /></div>
    <div v-else class="sheet-body">
      <section class="sheet-section">
        <h3>{{ t('订阅链接') }}</h3>
        <SecretText :value="u.subscription!" :secret="tokenOf(u.subscription)" test="user-sub-url" :copied="t('已复制订阅链接')" />
        <p class="help">{{ u.last_sub_at ? t('客户端 {when}更新过订阅。', { when: ago(u.last_sub_at) }) : t('还没有客户端用过这个链接。') }}
          {{ t('用浏览器打开能看到用量、到期和一键导入（Shadowrocket、Clash Verge、sing-box）。') }}</p>
      </section>

      <section class="sheet-section" data-test="user-routing">
        <div class="block-head" style="margin-bottom: 6px"><h3 style="margin: 0">{{ t('分流规则与扫码导入') }}</h3>
          <RkMark v-if="busy" class="inline-mark" state="loading" mono decorative /></div>
        <div class="field">
          <label :for="`ruleset-${u.id}`">{{ t('分流规则集') }}</label>
          <select :id="`ruleset-${u.id}`" class="select" :value="u.rule_set_id ?? ''" :disabled="busy" data-test="user-ruleset"
                  @change="chooseRuleSet(($event.target as HTMLSelectElement).value)">
            <option value="">{{ t('不用（只用模板的规则）') }}</option>
            <option v-for="r in ruleSets" :key="r.id" :value="r.id">{{ r.name }}{{ t('（{n} 条）', { n: r.rules }) }}</option>
          </select>
          <p class="help">{{ ruleSets.length ? t('排在模板自己的规则前面。扫下面的二维码导入，节点和分流规则一起到客户端。') : t('还没有规则集。') }}
            <a href="#/routing">{{ ruleSets.length ? t('管理规则集') : t('去写一份') }}</a></p>
        </div>
        <details v-if="templateFormats.length" class="field" data-test="user-templates">
          <summary class="small">{{ ownTemplates ? t('客户端模板：{n} 种用了自己的', { n: ownTemplates }) : t('客户端模板：都用内置') }}</summary>
          <div v-for="f in templateFormats" :key="f.id" class="hstack" style="margin-top: 6px">
            <span class="small" style="min-width: 110px">{{ f.label }}</span>
            <select class="select small" style="max-width: 240px; padding: 4px 8px" :value="u.templates[f.id] ?? ''" :disabled="busy"
                    :aria-label="t('{f} 模板', { f: f.label })" :data-test="`user-tpl-${f.id}`" @change="chooseTemplate(f.id, ($event.target as HTMLSelectElement).value)">
              <option value="">{{ t('内置模板（基础分流）') }}</option>
              <option v-for="tp in f.custom" :key="tp.id" :value="tp.id">{{ tp.name }}</option>
            </select>
          </div>
        </details>
        <ImportCodes :url="u.subscription!" :name="u.name" test="user-import" />
      </section>

      <div class="figures">
        <div class="figure" data-test="user-period">
          <span class="v">{{ formatBytes(u.used_total_bytes) }}</span>
          <span class="l">{{ u.quota_total_bytes ? t('本周期，共 {v}', { v: formatBytes(u.quota_total_bytes) }) : t('本周期，不限流量') }}</span>
          <div v-if="u.quota_total_bytes" class="meter" style="margin-top: 6px"><span :class="{ over: pct >= 80, full: pct >= 100 }" :style="{ width: `${pct}%` }" /></div>
          <span v-if="u.period_end" class="l">{{ t('{d} 重置', { d: u.period_end }) }}</span>
        </div>
        <div class="figure"><span class="v">{{ expiry }}</span>
          <span class="l">{{ u.first_used_at ? t('首次使用 {d}', { d: beijingDate(u.first_used_at) }) : t('创建于 {d}', { d: localTime(u.created_at) }) }}</span></div>
        <div class="figure"><span class="v">{{ u.online }}<span v-if="u.device_limit" class="faint"> / {{ u.device_limit }}</span></span>
          <span class="l">{{ u.device_limit ? t('台设备在线') : t('台设备在线，不限') }}</span></div>
      </div>

      <section class="sheet-section">
        <div class="block-head" style="margin-bottom: 6px"><h3 style="margin: 0">{{ t('最近 30 天') }}</h3><span class="muted small">{{ t('共 {v}', { v: formatBytes(thirty) }) }}</span></div>
        <StackedBars :days="days" :series="daily" :height="170" :since="u.period_start" test="user-daily" />
        <p v-if="u.unmetered_nodes" class="help" data-test="user-unmetered-note">{{ t('{n} 个节点所在的服务器还数不了每个人的流量，那些节点上的流量不会记在这里：在「服务器」页升级 roomkey-agent。', { n: u.unmetered_nodes }) }}</p>
        <p v-if="u.sampled_nodes" class="help" data-test="user-sampled-note">{{ t('mihomo 节点的流量按连接抽样统计，可能比实际略少。') }}</p>
      </section>

      <section v-if="u.servers.length" class="sheet-section">
        <h3>{{ t('各服务器') }}</h3>
        <ul class="rows">
          <li v-for="s in u.servers" :key="s.server_id" class="row" style="grid-template-columns: minmax(0, 1fr) 110px 92px">
            <span>{{ s.name }}
              <span v-if="s.paused_here" class="badge warn" :title="t('这台服务器的本机页面暂停了这个用户')">{{ t('本机暂停') }}</span>
              <span v-else-if="!s.nodes" class="badge" :title="t('这个用户在这台服务器上没有分到节点（只剩用量或限额记录）')">{{ t('无节点') }}</span>
              <span v-else-if="!s.synced" class="badge warn" :title="t('服务器还没接受这个用户（或新分到的节点）：这些节点暂时不在订阅里，几秒后再看')">{{ t('等待服务器') }}</span>
              <span v-if="s.quota_bytes && s.used_bytes >= s.quota_bytes" class="badge err">{{ t('已暂停') }}</span>
            </span>
            <span class="bar-track"><span class="bar-fill" :style="{ width: `${(s.used_bytes / (s.quota_bytes || most)) * 100}%`, background: color }" /></span>
            <span class="num small" style="text-align: right">{{ formatBytes(s.used_bytes) }}<span v-if="s.quota_bytes" class="faint"> / {{ formatBytes(s.quota_bytes) }}</span></span>
          </li>
        </ul>
      </section>

      <section v-if="u.online_ips?.length" class="sheet-section">
        <h3>{{ t('在线 IP') }}</h3>
        <div v-for="o in u.online_ips" :key="o.server" class="small" style="margin-bottom: 4px"><b>{{ o.server }}</b> <span class="mono">{{ o.ips.join(', ') }}</span></div>
      </section>
    </div>

    <div v-if="u" class="sheet-foot">
      <button class="btn primary" type="button" :disabled="busy" data-test="user-edit" @click="emit('edit', u)"><Icon name="edit" />{{ t('编辑') }}</button>
      <button class="btn" type="button" :disabled="busy" data-test="user-toggle" @click="toggle"><Icon :name="u.enabled ? 'pause' : 'play'" />{{ u.enabled ? t('停用') : t('启用') }}</button>
      <span class="spacer" />
      <RowMenu test="user-more">
        <button type="button" :disabled="busy" @click="act('reset-usage', t('本周期流量已清零'), { title: t('清零 {name} 本周期的流量？', { name: u.name }), body: t('所有服务器上这个周期已用的流量都从零开始算，流量用完而暂停的会恢复。'), ok: t('清零') })"><Icon name="refresh" />{{ t('清零本周期流量') }}</button>
        <button type="button" :disabled="busy" @click="act('reset-link', t('订阅链接已更换'), { title: t('更换 {name} 的订阅链接？', { name: u.name }), body: t('旧链接立即失效，要把新链接重新发给对方。链接泄露了就换。'), ok: t('更换链接') })"><Icon name="link" />{{ t('更换订阅链接') }}</button>
        <button type="button" :disabled="busy" @click="act('reset-credentials', t('密钥已更换'), { title: t('更换 {name} 的密钥？', { name: u.name }), body: t('新的 UUID 和密码几秒内下发到服务器，对方的客户端要更新订阅才能继续用。'), ok: t('更换密钥') })"><Icon name="key" />{{ t('更换密钥') }}</button>
        <hr>
        <button type="button" class="danger" :disabled="busy" data-test="user-delete" @click="remove"><Icon name="trash" />{{ t('删除用户') }}</button>
      </RowMenu>
    </div>
  </aside>
</template>
