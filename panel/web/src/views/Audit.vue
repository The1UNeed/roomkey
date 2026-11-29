<script setup lang="ts">
// 操作日志: the audit log, newest first, a page at a time, by kind of action.
import { onMounted, ref, watch } from 'vue'
import { api, errorText, localTime, type AuditEntry } from '../api'
import { toast } from '../ui'
import { actionLabel, targetLabel } from '../audit'
import { t } from '../i18n'

const log = ref<AuditEntry[]>([])
const loaded = ref(false)
const more = ref(false)
const category = ref('')
const PAGE = 30
async function loadLog(fresh = false) {
  const before = fresh ? '' : `&before=${log.value[log.value.length - 1]?.id ?? ''}`
  try {
    const rows = await api<AuditEntry[]>(`/api/audit?limit=${PAGE}${category.value ? `&action=${category.value}` : ''}${before}`)
    log.value = fresh ? rows : [...log.value, ...rows]
    more.value = rows.length === PAGE
  } catch (e) {
    toast(errorText(e), 'err')
  } finally {
    loaded.value = true
  }
}
onMounted(() => loadLog(true))
watch(category, () => loadLog(true))
const categories = [
  { id: '', label: '全部' }, { id: 'login', label: '登录' }, { id: 'server', label: '服务器' }, { id: 'node', label: '节点' },
  { id: 'user', label: '用户' }, { id: 'subscription', label: '订阅' }, { id: 'settings', label: '设置' }, { id: 'template', label: '模板' },
]
const actor = (a: string) => (a === 'admin' ? t('管理员') : a === 'agent' ? t('服务器') : a === 'anonymous' ? t('未登录') : a === 'updater' ? t('自动更新') : a)
</script>

<template>
  <div class="page-head">
    <div><h1>{{ t('日志') }}</h1><p>{{ t('登录、服务器接入，以及对服务器、节点、用户、订阅和设置的每一次修改。') }}</p></div>
  </div>

  <div>
    <div class="toolbar">
      <div class="segmented" data-test="audit-filter">
        <button v-for="c in categories" :key="c.id" type="button" :class="{ on: category === c.id }"
                :data-test="`audit-filter-${c.id || 'all'}`" @click="category = c.id">{{ t(c.label) }}</button>
      </div>
    </div>
    <div class="table-wrap">
      <table class="cards">
        <thead><tr><th>{{ t('时间') }}</th><th>{{ t('操作者') }}</th><th>{{ t('操作') }}</th><th>{{ t('对象') }}</th><th>{{ t('详情') }}</th></tr></thead>
        <tbody>
          <tr v-for="e in log" :key="e.id" :data-test="`audit-${e.action}`">
            <td class="num muted">{{ localTime(e.at) }}</td>
            <td :data-label="t('操作者')">{{ actor(e.actor) }}</td>
            <td>{{ actionLabel(e.action) }}</td>
            <td :data-label="t('对象')">{{ targetLabel(e.target) }}</td>
            <td class="muted" style="white-space: normal; min-width: 240px">{{ e.detail }}</td>
          </tr>
        </tbody>
      </table>
      <div v-if="loaded && !log.length" class="empty">{{ t('暂无记录。') }}</div>
    </div>
    <div v-if="more" class="pager"><button class="btn small" type="button" data-test="audit-more" @click="loadLog()">{{ t('加载更多') }}</button></div>
  </div>
</template>
