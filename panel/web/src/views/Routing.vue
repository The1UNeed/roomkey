<script setup lang="ts">
// Routing: the rule sets given to users and shared subscriptions (one simple
// list, written into each client's own syntax), and the templates for those
// who want a whole profile of their own.
import { computed, onMounted, reactive, ref } from 'vue'
import { api, ApiError, errorText, localTime, type RuleSet, type Template, type Templates } from '../api'
import { isRunning, runAction } from '../tasks'
import { confirmAction, toast } from '../ui'
import { parseRules, ruleProblemText, RULES_EXAMPLE_ZH } from '@shared/rules'
import Modal from '../components/Modal.vue'
import Icon from '../components/Icon.vue'
import RkMark from '../components/RkMark.vue'
import { joinList, t } from '../i18n'

const sets = ref<RuleSet[]>([])
const tpl = ref<Templates | null>(null)
const loaded = ref(false)

async function load() {
  try {
    ;[sets.value, tpl.value] = await Promise.all([api<RuleSet[]>('/api/rule-sets'), api<Templates>('/api/templates')])
  } catch (e) {
    toast(errorText(e), 'err')
  } finally {
    loaded.value = true
  }
}
onMounted(load)

// ── rule sets ────────────────────────────────────────────────────────────────
const rs = reactive({ open: false, id: 0, name: '', body: '', error: '' })
let rsOpened = 0 // which opening of the editor this is: a save closes only its own
const rsEditing = computed(() => rs.id > 0)
// checked as it is typed, by the same reader the Worker uses
const parsed = computed(() => parseRules(rs.body))
const canSave = computed(() => !!rs.name.trim() && parsed.value.rules.length > 0 && !parsed.value.problems.length)
const clashHelp = computed(() => {
  const { rules } = parsed.value
  const n = rules.filter((r) => r.type === 'PROCESS-NAME').length
  return [
    n && t('只有 Clash 会收到这 {n} 条进程规则（PROCESS-NAME）。', { n }),
    rules.some((r) => r.type === 'DOMAIN' && r.value.startsWith('+.')) && t('Clash 会精确匹配以 +. 开头的 DOMAIN 值，其他客户端会跳过这些规则。'),
    rules.at(-1)?.type === 'MATCH' && t('MATCH 在 Clash 中接管所有剩余流量。其他客户端使用模板的兜底规则。'),
  ].filter(Boolean).join(' ')
})
const usedBy = (s: RuleSet) => {
  const parts = [s.users ? t('{n} 个用户', { n: s.users }) : '', s.subscriptions ? t('{n} 个共享订阅', { n: s.subscriptions }) : ''].filter(Boolean)
  return parts.length ? joinList(parts) : t('没有在用')
}
function startRuleSet(s?: RuleSet) {
  rsOpened++
  Object.assign(rs, s ? { open: true, id: s.id, name: s.name, body: s.body, error: '' } : { open: true, id: 0, name: '', body: t(RULES_EXAMPLE_ZH), error: '' })
}
async function saveRuleSet() {
  if (!canSave.value) return
  const mine = rsOpened
  const name = rs.name.trim()
  await runAction(`ruleset:${rs.id}`, t('保存 {name}', { name: rs.name || t('规则集') }), async () => {
    rs.error = ''
    try {
      const body = JSON.stringify({ name: rs.name, body: rs.body })
      if (rsEditing.value) await api(`/api/rule-sets/${rs.id}`, { method: 'PUT', body })
      else await api('/api/rule-sets', { method: 'POST', body })
      toast(t('已保存规则集 {name}', { name }))
      if (mine === rsOpened) rs.open = false
      await load()
    } catch (e) {
      if (mine === rsOpened) rs.error = e instanceof ApiError && e.errors.length ? e.errors.join('；') : String((e as Error).message)
    }
  })
}
async function removeRuleSet(s: RuleSet) {
  const using = s.users + s.subscriptions
  if (!(await confirmAction({ title: t('删除规则集 {name}？', { name: s.name }), ok: t('删除'), danger: true,
    body: using ? t('用它的 {who} 改回不用自己的规则，下次更新订阅时生效。', { who: usedBy(s) }) : t('没有用户或订阅在用它。') }))) return
  await runAction(`ruleset:${s.id}`, t('删除 {name}', { name: s.name }), async () => {
    try {
      await api(`/api/rule-sets/${s.id}`, { method: 'DELETE' })
      toast(t('已删除 {name}', { name: s.name }))
      await load()
    } catch (e) {
      toast(errorText(e), 'err')
    }
  })
}

// ── templates ────────────────────────────────────────────────────────────────
const editor = reactive({ open: false, id: 0, format: 'clash', name: '', body: '', error: '' })
const editing = computed(() => editor.id > 0)
const placeholderHelp = computed(() => t('占位符：{{proxies}} 单独一行写节点；{{names}} 节点名列表（每个后面带逗号）；{{names_list}} 不带尾逗号的节点名；{{sub_url}} 这个订阅的地址；{{name}} 订阅名称。Clash 还可以用 {{provider_url}} 让客户端自己从订阅拉取节点（内置的 Clash 模板就是这样）；两者都用时，用 {{provider_exclude}} 排掉已内联的节点。'))
const rulesHelp = computed(() => t('{{rules}} 单独一行：分流规则集写在那里（放在模板自己的规则前面），PROXY 指名为 roomkey 的策略组；sing-box 另用 {{rule_sets}} 放 GEOIP 规则要的规则集。没有 {{rules}} 的模板不带分流规则集。Shadowrocket 模板不列节点，策略组用 policy-path={{links_url}} 从订阅取节点。'))
const hasRules = (tp: Template) => /^[ \t]*\{\{rules\}\}[ \t]*$/m.test(tp.body)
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
  if (!(await confirmAction({ title: t('删除模板 {name}？', { name: tp.name }), body: t('用它的订阅和用户改回内置模板。'), ok: t('删除'), danger: true }))) return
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
    <div><h1>{{ t('分流规则') }}</h1><p>{{ t('规则决定哪些流量走代理、直连或被拦截。按顺序写成规则集，在「用户」或「共享订阅」里选用。客户端下次更新订阅时生效。') }}</p></div>
    <button class="btn primary" type="button" data-test="ruleset-new" @click="startRuleSet()"><Icon name="plus" />{{ t('新建规则集') }}</button>
  </div>
  <div class="table-wrap section">
    <table class="cards">
      <thead><tr><th>{{ t('名称') }}</th><th>{{ t('规则') }}</th><th>{{ t('谁在用') }}</th><th>{{ t('更新时间') }}</th><th class="actions"><span class="sr-only">{{ t('操作') }}</span></th></tr></thead>
      <tbody>
        <tr v-for="s in sets" :key="s.id" :data-test="`ruleset-${s.name}`">
          <td><b>{{ s.name }}</b></td>
          <td :data-label="t('规则')" class="num">{{ t('{n} 条', { n: s.rules }) }}</td>
          <td :data-label="t('谁在用')">{{ usedBy(s) }}</td>
          <td :data-label="t('更新时间')">{{ localTime(s.updated_at ?? s.created_at) }}</td>
          <td class="actions"><span class="row-actions">
            <button class="btn small ghost" :disabled="isRunning(`ruleset:${s.id}`)" @click="startRuleSet(s)"><Icon name="edit" />{{ t('编辑') }}</button>
            <button class="btn small ghost danger" :disabled="isRunning(`ruleset:${s.id}`)" :data-test="`ruleset-delete-${s.name}`" @click="removeRuleSet(s)">
              <RkMark v-if="isRunning(`ruleset:${s.id}`)" class="inline-mark" state="loading" mono decorative /><Icon v-else name="trash" />{{ t('删除') }}</button>
          </span></td>
        </tr>
      </tbody>
    </table>
    <div v-if="!loaded" class="skeleton" style="height: 120px" />
    <div v-else-if="!sets.length" class="empty">{{ t('还没有规则集。新建一个，再到用户或共享订阅里选用。') }}</div>
  </div>

  <div class="page-head" style="margin-top: 36px">
    <div><h1 style="font-size: 20px">{{ t('订阅模板') }}</h1><p v-text="t('模板决定每种客户端的配置，包括策略组、DNS 和默认规则。内置模板先匹配你选的规则集。自定义模板时，单独一行写 {{rules}} 来插入规则集。')"></p></div>
    <button class="btn" type="button" data-test="tpl-new" @click="startNew()"><Icon name="plus" />{{ t('新建模板') }}</button>
  </div>
  <div class="table-wrap">
    <table class="cards">
      <thead><tr><th>{{ t('名称') }}</th><th>{{ t('格式') }}</th><th>{{ t('更新时间') }}</th><th class="actions"><span class="sr-only">{{ t('操作') }}</span></th></tr></thead>
      <tbody>
        <tr v-for="tp in tpl?.custom ?? []" :key="tp.id" :data-test="`tpl-${tp.name}`">
          <td><b>{{ tp.name }}</b><span v-if="!hasRules(tp)" class="badge warn" :title="t('这个模板没有 {{rules}} 行：选用它的用户和订阅不会带上分流规则集')">{{ t('不带规则集') }}</span></td>
          <td :data-label="t('格式')">{{ tpl?.formats[tp.format] ?? tp.format }}</td><td :data-label="t('更新时间')">{{ localTime(tp.updated_at ?? tp.created_at) }}</td>
          <td class="actions"><span class="row-actions"><button class="btn small ghost" :disabled="isRunning(`template:${tp.id}`)" @click="startEdit(tp)"><Icon name="edit" />{{ t('编辑') }}</button> <button class="btn small ghost danger" :disabled="isRunning(`template:${tp.id}`)" @click="removeTemplate(tp)"><Icon name="trash" />{{ t('删除') }}</button></span></td>
        </tr>
      </tbody>
    </table>
    <div v-if="loaded && !(tpl?.custom ?? []).length" class="empty">{{ t('还没有自己的模板，订阅都用内置模板。') }}</div>
  </div>

  <Modal v-if="rs.open" :title="rsEditing ? t('编辑规则集 {name}', { name: rs.name }) : t('新建规则集')" size="wide" sticky @close="rs.open = false">
    <template #subtitle>
      <p>{{ t('每行写 类型,值,策略，也可以只粘贴 Clash 的规则列表。请勿粘贴含密码的完整订阅。') }}</p>
      <p>{{ t('类型可用 DOMAIN、DOMAIN-SUFFIX、DOMAIN-KEYWORD、IP-CIDR、IP-CIDR6、GEOIP。策略可用 PROXY、DIRECT、REJECT。IP 规则末尾可加 no-resolve。# 开头是注释。') }}</p>
    </template>
    <form class="dialog-body" @submit.prevent="saveRuleSet">
      <ul v-if="rs.error" class="errors" data-test="ruleset-errors"><li>{{ rs.error }}</li></ul>
      <div class="field"><label for="ruleset-name">{{ t('规则集名称') }}</label><input id="ruleset-name" v-model="rs.name" class="input" maxlength="48" :placeholder="t('例如 流媒体走代理')" data-test="ruleset-name"></div>
      <div class="field">
        <div class="label-row"><label for="ruleset-body">{{ t('规则') }}</label><span class="muted small num">{{ t('{n} 条', { n: parsed.rules.length }) }}</span></div>
        <textarea id="ruleset-body" v-model="rs.body" class="input mono" spellcheck="false" data-test="ruleset-body" style="min-height: min(320px, 60vw); white-space: pre"></textarea>
        <ul v-if="parsed.problems.length" class="rule-problems" data-test="ruleset-problems"><li v-for="p in parsed.problems.slice(0, 8)" :key="p.line">{{ ruleProblemText(p, t) }}</li>
          <li v-if="parsed.problems.length > 8">{{ t('还有 {n} 处问题', { n: parsed.problems.length - 8 }) }}</li></ul>
        <p v-else-if="clashHelp" class="help">{{ clashHelp }}</p>
      </div>
    </form>
    <template #foot>
      <button class="btn ghost" type="button" @click="rs.open = false">{{ t('取消') }}</button>
      <button class="btn primary" type="button" :disabled="isRunning(`ruleset:${rs.id}`) || !canSave" data-test="ruleset-save" @click="saveRuleSet">
        <RkMark v-if="isRunning(`ruleset:${rs.id}`)" class="inline-mark" state="loading" mono decorative />{{ isRunning(`ruleset:${rs.id}`) ? t('保存中…') : t('保存') }}</button>
    </template>
  </Modal>

  <Modal v-if="editor.open" :title="editing ? t('编辑模板 {name}', { name: editor.name }) : t('新建订阅模板')" size="wide" sticky @close="editor.open = false">
    <template #subtitle>
      <p>{{ placeholderHelp }}</p>
      <p>{{ rulesHelp }}</p>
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
