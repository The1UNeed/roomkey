<script setup lang="ts">
// A subscription as QR codes, one app at a time: scanned on a phone, each one
// imports the nodes and, where the app can take them, the routing rules. The
// codes hold the subscription's key, so they stay covered until asked for, as
// SecretText masks the link.
import { computed, ref, watch } from 'vue'
import { importApps, qrPath } from '../imports'
import { copyText } from '../ui'
import { t } from '../i18n'
import Icon from './Icon.vue'

const props = withDefaults(defineProps<{ url: string; name: string; test?: string }>(), { test: 'import' })
const apps = computed(() => importApps(props.url, props.name))
const app = ref('shadowrocket')
const current = computed(() => apps.value.find((a) => a.id === app.value) ?? apps.value[0])
const shown = ref(false)
// another subscription (or a new link): covered again
watch(() => props.url, () => { shown.value = false })
const codes = computed(() => current.value.steps.map((s) => ({ ...s, ...qrPath(s.href) })))
</script>

<template>
  <div :data-test="test">
    <div class="segmented" role="tablist" :aria-label="t('导入到哪个客户端')">
      <button v-for="a in apps" :key="a.id" type="button" role="tab" :aria-selected="a.id === app" :class="{ on: a.id === app }"
              :data-test="`${test}-app-${a.id}`" @click="app = a.id">{{ t(a.label) }}</button>
    </div>
    <p class="help">{{ t(current.note) }}</p>
    <div class="qr-grid">
      <div v-for="c in codes" :key="c.href" class="qr-card">
        <svg v-if="shown" class="qr" :viewBox="`0 0 ${c.size} ${c.size}`" shape-rendering="crispEdges" role="img"
             :aria-label="t('{label} 的二维码', { label: t(c.label) })" :data-test="`${test}-qr`" :data-href="c.href">
          <rect :width="c.size" :height="c.size" /><path :d="c.path" />
        </svg>
        <button v-else type="button" class="qr-cover" :data-test="`${test}-reveal`" @click="shown = true">
          <Icon name="qr" /><span class="small">{{ t('显示二维码') }}</span>
        </button>
        <b class="small">{{ t(c.label) }}</b>
        <button class="btn small ghost" type="button" :data-test="`${test}-copy`" @click="copyText(c.href, t('已复制导入链接'))"><Icon name="copy" />{{ t('复制链接') }}</button>
      </div>
    </div>
  </div>
</template>
