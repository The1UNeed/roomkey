<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue'
import { api, ApiError, ago, errorText, localTime, type PanelNode, type Subscription, type Template, type Templates } from '../api'
import { isRunning, runAction } from '../tasks'
import { confirmAction, toast } from '../ui'
import SecretText from '../components/SecretText.vue'
import Modal from '../components/Modal.vue'
import Icon from '../components/Icon.vue'
import ComboBox, { type ComboOption } from '../components/ComboBox.vue'
import { joinList, t } from '../i18n'

const subs = ref<Subscription[]>([])
const tpl = ref<Templates | null>(null)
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
    ;[subs.value, tpl.value] = await Promise.all([api<Subscription[]>('/api/subscriptions'), api<Templates>('/api/templates')])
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

// ── the template editor ──────────────────────────────────────────────────────
const editor = reactive({ open: false, id: 0, format: 'clash', name: '', body: '', error: '' })
const editing = computed(() => editor.id > 0)
const placeholderHelp = computed(() => t('占位符：{{proxies}} 单独一行写节点；{{names}} 节点名列表（每个后面带逗号）；{{names_list}} 不带尾逗号的节点名；{{sub_url}} 这个订阅的地址；{{name}} 订阅名称。Clash 还可以用 {{provider_url}} 让客户端自己从订阅拉取节点（内置的 Clash 模板就是这样）；两者都用时，用 {{provider_exclude}} 排掉已内联的节点。'))
function startNew(format = 'clash') {
  const b = tpl.value?.builtin.find((x) => x.format === format)
  Object.assign(editor, { open: true, id: 0, format, name: '', body: b?.body ?? '', error: '' })
}
function newFromBuiltin() {
  const b = tpl.value?.builtin.find((x) => x.format === editor.format)
  editor.body = b?.body ?? ''
}
function startEdit(tp: Template) {
  Object.assign(editor, { open: true, id: tp.id, format: tp.format, name: tp.name, body: tp.body, error: '' })
}
async function saveTemplate() {
  await runAction(`template:${editor.id}`, t('保存 {name}', { name: editor.name }), async () => {
    editor.error = ''
    try {
      if (editing.value) await api(`/api/templates/${editor.id}`, { method: 'PUT', body: JSON.stringify({ name: editor.name, body: editor.body }) })
      else await api('/api/templates', { method: 'POST', body: JSON.stringify({ name: editor.name, format: editor.format, body: editor.body }) })
      editor.open = false
      await load()
    } catch (e) {
      editor.error = e instanceof ApiError && e.errors.length ? e.errors.join('；') : String((e as Error).message)
    }
  })
}
async function removeTemplate(tp: Template) {
  if (!(await confirmAction({ title: t('删除模板 {name}？', { name: tp.name }), body: t('用它的订阅改回内置模板。'), ok: t('删除'), danger: true }))) return
  await runAction(`template:${tp.id}`, t('删除 {name}', { name: tp.name }), async () => {
    try {
      await api(`/api/templates/${tp.id}`, { method: 'DELETE' })
      await load()
    } catch (e) {
      toast(errorText(e), 'err')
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
        <button class="btn small ghost" :disabled="isRunning(`sub:${s.id}`)" @click="reset(s)"><Icon name="refresh" />{{ t('重置地址') }}</button>
        <button class="btn small ghost danger" :disabled="isRunning(`sub:${s.id}`)" @click="remove(s)"><Icon name="trash" />{{ t('删除') }}</button>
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

  <div class="page-head" style="margin-top: 36px">
    <div><h1 style="font-size: 20px">{{ t('订阅模板') }}</h1><p>{{ t('客户端拿到的配置 = 模板 + 节点。内置模板带基础分流（广告拦截、AI、流媒体、国内直连）；复制一份改成自己的规则，再在订阅里选用。') }}</p></div>
    <button class="btn" type="button" data-test="tpl-new" @click="startNew()"><Icon name="plus" />{{ t('新建模板') }}</button>
  </div>
  <div class="table-wrap">
    <table class="cards">
      <thead><tr><th>{{ t('名称') }}</th><th>{{ t('格式') }}</th><th>{{ t('更新时间') }}</th><th class="actions"><span class="sr-only">{{ t('操作') }}</span></th></tr></thead>
      <tbody>
        <tr v-for="tp in tpl?.custom ?? []" :key="tp.id" :data-test="`tpl-${tp.name}`">
          <td><b>{{ tp.name }}</b></td><td :data-label="t('格式')">{{ tpl?.formats[tp.format] ?? tp.format }}</td><td :data-label="t('更新时间')">{{ localTime(tp.updated_at ?? tp.created_at) }}</td>
          <td class="actions"><span class="row-actions"><button class="btn small ghost" :disabled="isRunning(`template:${tp.id}`)" @click="startEdit(tp)"><Icon name="edit" />{{ t('编辑') }}</button> <button class="btn small ghost danger" :disabled="isRunning(`template:${tp.id}`)" @click="removeTemplate(tp)"><Icon name="trash" />{{ t('删除') }}</button></span></td>
        </tr>
      </tbody>
    </table>
    <div v-if="!(tpl?.custom ?? []).length" class="empty">{{ t('还没有自己的模板，订阅都用内置模板。') }}</div>
  </div>

  <Modal v-if="editor.open" :title="editing ? t('编辑模板 {name}', { name: editor.name }) : t('新建订阅模板')" size="wide" sticky @close="editor.open = false">
    <template #subtitle>
      <p>{{ placeholderHelp }}</p>
    </template>
    <div class="dialog-body">
      <ul v-if="editor.error" class="errors" data-test="tpl-errors"><li>{{ editor.error }}</li></ul>
      <div class="row2">
        <div class="field"><label>{{ t('模板名称') }}</label><input v-model="editor.name" class="input" :placeholder="t('例如 我的 Surge 规则')" data-test="tpl-name"></div>
        <div class="field"><label>{{ t('格式') }}</label>
          <select v-model="editor.format" class="select" :disabled="editing" data-test="tpl-format" @change="newFromBuiltin">
            <option v-for="(label, f) in tpl?.formats ?? {}" :key="f" :value="f">{{ label }}</option>
          </select>
        </div>
      </div>
      <div class="field">
        <label>{{ t('模板内容') }} <button v-if="!editing" class="btn small ghost" type="button" @click="newFromBuiltin">{{ t('换成内置模板') }}</button></label>
        <textarea v-model="editor.body" class="input mono" spellcheck="false" data-test="tpl-body" style="min-height: 420px; white-space: pre"></textarea>
      </div>
    </div>
    <template #foot>
      <button class="btn ghost" type="button" @click="editor.open = false">{{ t('取消') }}</button>
      <button class="btn primary" type="button" :disabled="isRunning(`template:${editor.id}`)" data-test="tpl-save" @click="saveTemplate">{{ isRunning(`template:${editor.id}`) ? t('保存中…') : t('保存') }}</button>
    </template>
  </Modal>
</template>
