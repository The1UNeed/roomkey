<script setup lang="ts">
import { computed, nextTick, ref } from 'vue'
import { api, ApiError } from '../api'
import { lang, setLang, t } from '../i18n'
import { isRunning, runAction } from '../tasks'
import Footer from './Footer.vue'
import type { MarkState } from '../mark'
import RkMark from './RkMark.vue'

const props = defineProps<{ configured: boolean; passwordIgnored?: boolean; usernameRequired?: boolean }>()
const emit = defineEmits<{ (e: 'done'): void }>()

const username = ref('')
const password = ref('')
const error = ref('')
const mark = ref<MarkState>('idle')
// locked until the key has turned and the page opens, not only while the request runs
const busy = computed(() => isRunning('login') || mark.value === 'unlock')
const field = ref<HTMLInputElement | null>(null)
const ready = () => !!password.value && (!props.usernameRequired || !!username.value.trim())
// the mark above the form: it circles while signing in, then turns the key (or shows it red)
const onMarkEnd = (s: MarkState) => { if (s === 'unlock') emit('done') }

async function submit() {
  if (busy.value) return
  await runAction('login', t('登录'), async () => {
    error.value = ''
    mark.value = 'loading'
    try {
      await api('/api/login', { method: 'POST', body: JSON.stringify({ username: username.value, password: password.value }) })
      password.value = ''
      mark.value = 'unlock'   // the page opens when the key has turned (onMarkEnd)
    } catch (e) {
      mark.value = 'failed'
      const status = e instanceof ApiError ? e.status : 0
      error.value = status === 401 ? (props.usernameRequired ? t('用户名或密码不对') : t('密码不对'))
        : status === 429 ? t('失败次数太多，请 15 分钟后再试') : (e as Error).message
      // a wrong password does not stay in the field (nor in the page's memory)
      password.value = ''
      await nextTick()
      field.value?.focus()
    }
  })
}
</script>

<template>
  <div class="login">
    <button class="icon-btn lang-btn login-lang" type="button" data-test="lang" @click="setLang(lang === 'zh' ? 'en' : 'zh')">
      {{ lang === 'zh' ? 'English' : '中文' }}
    </button>
    <form class="login-card" @submit.prevent="submit">
      <RkMark class="login-mark" :state="mark" data-test="logo" @end="onMarkEnd" />
      <h1>roomkey</h1>
      <p class="muted login-lede">{{ t('登录后管理朋友们的钥匙：谁能用哪些节点、用了多少。') }}</p>
      <template v-if="configured">
        <div v-if="usernameRequired" class="field">
          <label for="username">{{ t('用户名') }}</label>
          <input id="username" v-model="username" class="input" type="text" autocomplete="username" autocapitalize="none"
                 spellcheck="false" autofocus data-test="username" />
        </div>
        <div class="field">
          <label for="password">{{ t('管理员密码') }}</label>
          <input id="password" ref="field" v-model="password" class="input" type="password" autocomplete="current-password"
                 :autofocus="!usernameRequired" data-test="password" />
        </div>
        <div v-if="error" class="errors" role="alert" data-test="login-error">{{ error }}</div>
        <button class="btn primary login-btn" type="submit" :disabled="busy || !ready()" data-test="login">
          <RkMark v-if="busy" class="inline-mark" state="loading" mono decorative />{{ t('登录') }}
        </button>
      </template>
      <div v-else class="login-help" data-test="not-configured">
        <p v-if="passwordIgnored" class="notice warn" data-test="password-short">
          <strong>{{ t('ADMIN_PASSWORD 少于 8 位，没有生效。') }}</strong>
          {{ t('把这个机密改成至少 8 位的密码，然后刷新此页。') }}
        </p>
        <p>{{ t('还没有设置管理员密码。在 Cloudflare 控制台打开这个 Worker 的“设置 → 变量和机密”，添加机密（Secret）ADMIN_PASSWORD（至少 8 位），然后刷新此页。') }}</p>
        <p>{{ t('注意要选“机密”，不要选“变量”：明文变量会在每次重新部署时被清掉。只需设置这一次，面板会把它记在自己的数据库里。') }}</p>
      </div>
    </form>
    <Footer />
  </div>
</template>

<style>
.login { flex: 1 0 auto; display: flex; flex-direction: column; align-items: center; justify-content: center; padding: 20px 16px 0; position: relative }
.login-lang { position: absolute; top: 14px; right: 14px }
.login-card { width: min(380px, 100%); margin-block: auto }   /* centred in what the footer leaves */
.login-mark { width: 40px; height: 40px; display: block; margin-bottom: 18px }
.login-card h1 { font-size: 30px; letter-spacing: -.03em }
.login-lede { margin: 6px 0 26px; line-height: 1.55 }
.login-btn { width: 100%; padding: 9px 13px }
.login-help { color: var(--ink-2); line-height: 1.7 }
.login-help p { margin: 0 0 10px }
.login .footer { justify-content: center }
</style>
