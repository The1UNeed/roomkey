<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { api, ApiError, ago, errorText, localTime, type PanelNode, type RuleSet, type Subscription, type Templates } from '../api'
import { isRunning, runAction } from '../tasks'
import { confirmAction, toast } from '../ui'
import SecretText from '../components/SecretText.vue'
import Modal from '../components/Modal.vue'
import Icon from '../components/Icon.vue'
import ComboBox, { type ComboOption } from '../components/ComboBox.vue'
import ImportCodes from '../components/ImportCodes.vue'
import RkMark from '../components/RkMark.vue'
import { joinList, t } from '../i18n'

const subs = ref<Subscription[]>([])
const tpl = ref<Templates | null>(null)
const ruleSets = ref<RuleSet[]>([])
// the subscription whose QR codes are open
const codesFor = ref<Subscription | null>(null)
const name = ref('')
const labels = ref<string[]>([])
const labelDraft = ref('')
// the labels the nodes carry, picked from a list (typing one stays possible)
const nodeLabels = ref<string[]>([])
const labelOptions = computed<ComboOption[]>(() => {
  const n = new Map<string, number>()
  for (const l of nodeLabels.value) n.set(l, (n.get(l) ?? 0) + 1)
  return [...n].filter(([l]) => !labels.value.includes(l)).sort(([a], [b]) => a.localeCompare(b)).map(([l, c]) => ({ value: l, note: t('{n} 个节点', { n: c }) }))
})
const error = ref('')

const formats = [
  { id: '', label: '通用（自动识别）', help: 'v2rayN、Shadowrocket、Hiddify、NekoBox 等；下面几种客户端用这个地址也会自动拿到各自的格式' },
  { id: 'clash', label: 'Clash / mihomo', help: 'Clash Verge、Mihomo Party、ClashX Meta' },
  { id: 'stash', label: 'Stash', help: 'Stash（iOS / macOS）' },
  { id: 'singbox', label: 'sing-box', help: 'sing-box 官方客户端（SFA / SFI / SFM），1.14 及以上' },
  { id: 'surge', label: 'Surge', help: 'Surge（iOS / macOS）；没有 VLESS。Snell 节点只在这个格式里' },
  { id: 'quanx', label: 'Quantumult X', help: 'Quantumult X；没有 Hysteria2、TUIC、Snell' },
  { id: 'loon', label: 'Loon', help: 'Loon；没有 TUIC、Snell' },
  { id: 'shadowrocket', label: 'Shadowrocket 配置', help: '在 Shadowrocket 里作为「配置」导入：节点和分流规则一起' },
]
const urlFor = (s: Subscription, f: string) => (f ? `${s.url}?format=${f}` : s.url)
const otherFormats = computed(() => joinList(formats.filter((f) => f.id).map((f) => t(f.label).split(' / ')[0])))
// One address is all most clients need (the 通用 one picks their format), so a
// subscription shows that and opens the others on demand: seven rows each
// filled the page once there were a few subscriptions.
const open = ref(new Set<number>())
function toggleFormats(id: number) {
  const next = new Set(open.value)
  if (!next.delete(id)) next.add(id)
  open.value = next
}
const customCount = (s: Subscription) => Object.keys(s.templates).length
/** the token in a subscription's URL: what is masked on the page */
const tokenOf = (s: Subscription) => s.url.split('/sub/')[1] ?? ''
const loaded = ref(false)
const customOf = (format: string) => (tpl.value?.custom ?? []).filter((x) => x.format === format)

async function load() {
  try {
    ;[subs.value, tpl.value, ruleSets.value] = await Promise.all([
      api<Subscription[]>('/api/subscriptions'), api<Templates>('/api/templates'), api<RuleSet[]>('/api/rule-sets')])
  } catch (e) {
    toast(errorText(e), 'err')
  } finally {
    loaded.value = true
  }
}
onMounted(() => { void load(); api<PanelNode[]>('/api/nodes').then((ns) => { nodeLabels.value = ns.flatMap((x) => x.labels) }).catch(() => {}) })

function addLabel(picked?: string) {
  const l = (typeof picked === 'string' ? picked : labelDraft.value).trim()
  if (l && !labels.value.includes(l)) labels.value.push(l)
  labelDraft.value = ''
}
async function create() {
  await runAction('sub:new', t('新建订阅'), async () => {
    error.value = ''
    try {
      await api('/api/subscriptions', { method: 'POST', body: JSON.stringify({ name: name.value, labels: labels.value }) })
      toast(t('已新建订阅 {name}', { name: name.value.trim() }))
      name.value = ''
      labels.value = []
      await load()
    } catch (e) {
      error.value = e instanceof ApiError ? e.message : String(e)
    }
  })
}
async function reset(s: Subscription) {
  if (!(await confirmAction({ title: t('重置 {name} 的地址？', { name: s.name }), body: t('旧地址立即失效，用它的客户端要换成新地址。地址泄露了就该重置。'), ok: t('重置地址'), danger: true }))) return
  await runAction(`sub:${s.id}`, t('重置地址'), async () => {
    try {
      await api(`/api/subscriptions/${s.id}/reset`, { method: 'POST' })
      toast(t('{name} 的地址已重置', { name: s.name }))
      await load()
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
async function remove(s: Subscription) {
  if (!(await confirmAction({ title: t('删除订阅 {name}？', { name: s.name }), body: t('用它的客户端将拿不到节点。'), ok: t('删除'), danger: true }))) return
  await runAction(`sub:${s.id}`, t('删除 {name}', { name: s.name }), async () => {
    try {
      await api(`/api/subscriptions/${s.id}`, { method: 'DELETE' })
      toast(t('已删除 {name}', { name: s.name }))
      await load()
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
async function chooseRuleSet(s: Subscription, value: string) {
  await runAction(`sub:${s.id}`, t('保存 {name}', { name: s.name }), async () => {
    try {
      // what was stored: none, if the set was deleted meanwhile
      const saved = await api<Subscription>(`/api/subscriptions/${s.id}`, { method: 'PATCH', body: JSON.stringify({ rule_set_id: value ? Number(value) : null }) })
      const set = ruleSets.value.find((r) => r.id === saved.rule_set_id)
      toast(set ? t('{name} 改用规则集 {set}', { name: s.name, set: set.name }) : t('{name} 不再用分流规则集', { name: s.name }))
      await load()
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}
async function chooseTemplate(s: Subscription, format: string, value: string) {
  await runAction(`sub:${s.id}`, t('保存 {name}', { name: s.name }), async () => {
    const templates = { ...s.templates }
    if (value) templates[format] = Number(value)
    else delete templates[format]
    try {
      await api(`/api/subscriptions/${s.id}`, { method: 'PATCH', body: JSON.stringify({ templates }) })
      await load()
    } catch (e) {
      error.value = e instanceof ApiError ? e.message : String(e)
    }
  })
}

</script>

<template>
  <div class="page-head">
    <div><h1>{{ t('共享订阅') }}</h1><p>{{ t('给你自己的设备用：一个地址给出选中的节点，按客户端自动选格式。地址本身就是密钥，泄露了就重置。') }}</p></div>
  </div>
  <div class="notice warn section" data-test="shared-sub-warning">
    <b>{{ t('给朋友用请到「用户」页发他们自己的链接。') }}</b>{{ t('这里的共享订阅用的是节点本身（管理员）的密钥：没有流量限额、到期时间和设备限制，也没法单独停掉某个人，用量也不记在任何人名下。') }}
    <a href="#/users">{{ t('去用户页') }}</a>
  </div>
  <form class="card card-pad section" @submit.prevent="create">
    <div class="row2">
      <div class="field">
        <label>{{ t('订阅名称') }}</label>
        <input v-model="name" class="input" :placeholder="t('例如 我的手机')" data-test="sub-name">
      </div>
      <div class="field">
        <label>{{ t('只包含带这些标签的节点（留空为全部）') }}</label>
        <div v-if="labels.length" class="chips" style="margin-bottom: 6px">
          <span v-for="l in labels" :key="l" class="chip">{{ l }}<button type="button" :aria-label="t('去掉 {l}', { l })" @click="labels = labels.filter((x) => x !== l)">×</button></span>
        </div>
        <ComboBox v-model="labelDraft" :options="labelOptions" :placeholder="t('选择节点标签，或输入后回车')" test="sub-label" @pick="addLabel" @keydown.enter.prevent="addLabel()" />
      </div>
    </div>
    <div v-if="error" class="notice err">{{ error }}</div>
    <button class="btn primary" type="submit" :disabled="!name.trim() || isRunning('sub:new')" data-test="sub-create"><Icon name="plus" />{{ t('新建订阅') }}</button>
  </form>

  <div v-for="s in subs" :key="s.id" class="card sub-card" :data-test="`sub-${s.name}`">
    <div class="sub-head">
      <div class="hstack">
        <strong>{{ s.name }}</strong>
        <span v-for="l in s.labels" :key="l" class="label-chip">{{ l }}</span>
        <span v-if="!s.labels.length" class="muted small">{{ t('全部节点') }}</span>
      </div>
      <div class="hstack">
        <span class="muted small" :title="localTime(s.last_used)">{{ s.last_used ? t('客户端 {when}更新过', { when: ago(s.last_used) }) : t('还没有客户端用过') }}</span>
        <button class="btn small ghost" type="button" :data-test="`sub-qr-${s.name}`" @click="codesFor = s"><Icon name="qr" />{{ t('二维码') }}</button>
        <button class="btn small ghost" :disabled="isRunning(`sub:${s.id}`)" @click="reset(s)"><Icon name="refresh" />{{ t('重置地址') }}</button>
        <button class="btn small ghost danger" :disabled="isRunning(`sub:${s.id}`)" @click="remove(s)"><Icon name="trash" />{{ t('删除') }}</button>
      </div>
    </div>
    <div class="sub-row">
      <div class="sub-format">
        <div><b>{{ t('分流规则') }}</b></div><div class="muted small">{{ t('排在模板自己的规则前面') }}</div>
      </div>
      <div class="hstack">
        <select class="select small" style="max-width: 260px; padding: 4px 8px" :value="s.rule_set_id ?? ''" :disabled="isRunning(`sub:${s.id}`)"
                :aria-label="t('{name} 的分流规则', { name: s.name })" :data-test="`sub-ruleset-${s.name}`" @change="chooseRuleSet(s, ($event.target as HTMLSelectElement).value)">
          <option value="">{{ t('不用（只用模板的规则）') }}</option>
          <option v-for="r in ruleSets" :key="r.id" :value="r.id">{{ r.name }}</option>
        </select>
        <RkMark v-if="isRunning(`sub:${s.id}`)" class="inline-mark" state="loading" mono decorative />
        <a v-if="!ruleSets.length" class="small" href="#/routing">{{ t('去写一份规则集') }}</a>
      </div>
    </div>
    <div v-for="f in formats.filter((x) => !x.id || open.has(s.id))" :key="f.id" class="sub-row">
      <div class="sub-format">
        <div><b>{{ t(f.label) }}</b></div><div class="muted small">{{ t(f.help) }}</div>
        <select v-if="f.id" class="select small" style="margin-top: 4px; max-width: 220px; padding: 4px 8px" :value="s.templates[f.id] ?? ''" :disabled="isRunning(`sub:${s.id}`)"
          :data-test="`sub-tpl-${s.name}-${f.id}`" @change="chooseTemplate(s, f.id, ($event.target as HTMLSelectElement).value)">
          <option value="">{{ t('内置模板（基础分流）') }}</option>
          <option v-for="tp in customOf(f.id)" :key="tp.id" :value="tp.id">{{ tp.name }}</option>
        </select>
      </div>
      <SecretText :value="urlFor(s, f.id)" :secret="tokenOf(s)" :test="`sub-url-${f.id || 'auto'}`" :copied="t('已复制订阅地址')" />
    </div>
    <button class="btn small ghost sub-more" type="button" :aria-expanded="open.has(s.id)" :data-test="`sub-more-${s.name}`" @click="toggleFormats(s.id)">
      <span class="caret">{{ open.has(s.id) ? '▾' : '▸' }}</span>{{ open.has(s.id) ? t('收起其他客户端格式') : t('其他客户端格式：{list}', { list: otherFormats }) }}
      <span v-if="customCount(s)" class="muted small">{{ t('（{n} 种用了自己的模板）', { n: customCount(s) }) }}</span>
    </button>
  </div>
  <div v-if="loaded && !subs.length" class="empty">{{ t('还没有订阅。') }}</div>

  <p class="help" style="margin-top: 20px">{{ t('分流规则集和订阅模板在「分流规则」页写。') }} <a href="#/routing">{{ t('去分流规则页') }}</a></p>

  <Modal v-if="codesFor" :title="t('{name} 的二维码', { name: codesFor.name })" size="wide" @close="codesFor = null">
    <template #subtitle><p>{{ t('手机扫码导入这个订阅；带分流规则的客户端会一起拿到选中的规则集。') }}</p></template>
    <div class="dialog-body"><ImportCodes :url="codesFor.url" :name="codesFor.name" test="sub-import" /></div>
  </Modal>
</template>
