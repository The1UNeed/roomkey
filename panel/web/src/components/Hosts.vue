<script setup lang="ts">
// The toasts and the confirmation dialog, mounted once for every page.
import { computed, ref, watch } from 'vue'
import { confirmState, dismiss, settleConfirm, toasts } from '../ui'
import { t } from '../i18n'
import Modal from './Modal.vue'

const typed = ref('')
watch(() => confirmState.open, (open) => { if (open) typed.value = '' })
const canConfirm = computed(() => !confirmState.opts.typed || typed.value.trim() === confirmState.opts.typed)
</script>

<template>
  <div class="toasts" aria-live="polite">
    <div v-for="m in toasts" :key="m.id" class="toast" :class="m.kind" data-test="toast">
      <span class="dot" /><span>{{ m.text }}</span>
      <button type="button" :aria-label="t('关闭')" @click="dismiss(m.id)">✕</button>
    </div>
  </div>
  <Modal v-if="confirmState.open" :title="confirmState.opts.title" size="narrow" @close="settleConfirm(false)">
    <div class="dialog-body" data-test="confirm">
      <p v-if="confirmState.opts.body" style="margin: 0; white-space: pre-line; line-height: 1.65">{{ confirmState.opts.body }}</p>
      <div v-if="confirmState.opts.typed" class="field" style="margin: 14px 0 0">
        <label>{{ t('输入 {word} 确认', { word: confirmState.opts.typed }) }}</label>
        <input v-model="typed" class="input" data-test="confirm-typed" @keydown.enter="canConfirm && settleConfirm(true)">
      </div>
    </div>
    <template #foot>
      <button class="btn ghost" type="button" data-test="confirm-cancel" @click="settleConfirm(false)">{{ t('取消') }}</button>
      <button class="btn" :class="confirmState.opts.danger ? 'danger solid' : 'primary'" type="button" :disabled="!canConfirm"
              data-test="confirm-ok" @click="settleConfirm(true)">{{ confirmState.opts.ok ?? t('确定') }}</button>
    </template>
  </Modal>
</template>
