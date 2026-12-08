<script setup lang="ts">
import { computed, defineAsyncComponent, onMounted, ref, watch } from 'vue'
import { api } from './api'
import { lang, setLang, t } from './i18n'
import Login from './components/Login.vue'
import Hosts from './components/Hosts.vue'
import Icon from './components/Icon.vue'
import Footer from './components/Footer.vue'
import { runAction } from './tasks'
import TaskDock from './components/TaskDock.vue'
import RkMark from './components/RkMark.vue'

// A hash route per page (#/users, #/servers …). Each page is its own chunk,
// fetched the first time it is opened: the sign-in page loads none of them.
// The four everyday pages sit in the bar; the rest beside the bar's end.
const pages = [
  { id: 'overview', label: '概览', main: true, component: defineAsyncComponent(() => import('./views/Overview.vue')) },
  { id: 'users', label: '用户', main: true, component: defineAsyncComponent(() => import('./views/Users.vue')) },
  { id: 'nodes', label: '节点', main: true, component: defineAsyncComponent(() => import('./views/Nodes.vue')) },
  { id: 'servers', label: '服务器', main: true, component: defineAsyncComponent(() => import('./views/Servers.vue')) },
  { id: 'subscriptions', label: '共享订阅', main: false, component: defineAsyncComponent(() => import('./views/Subscriptions.vue')) },
  { id: 'routing', label: '分流规则', main: false, component: defineAsyncComponent(() => import('./views/Routing.vue')) },
  { id: 'audit', label: '日志', main: false, component: defineAsyncComponent(() => import('./views/Audit.vue')) },
  { id: 'settings', label: '设置', main: false, component: defineAsyncComponent(() => import('./views/Settings.vue')) },
]
// the old addresses still land somewhere sensible
const ALIASES: Record<string, string> = { dashboard: 'overview', traffic: 'overview' }
const current = ref('overview')
const menuOpen = ref(false)
const readHash = () => {
  const raw = location.hash.replace(/^#\/?/, '').split('?')[0]
  const id = ALIASES[raw] ?? raw
  current.value = pages.some((p) => p.id === id) ? id : 'overview'
  menuOpen.value = false
}
const page = computed(() => pages.find((p) => p.id === current.value)!)
watch([page, lang], ([p]) => { document.title = `${t(p.label)} · roomkey` }, { immediate: true })

// Signed in or not; `configured` is false until ADMIN_PASSWORD is set.
const auth = ref<'loading' | 'signed-in' | 'signed-out'>('loading')
const configured = ref(true)
const passwordIgnored = ref(false)
const usernameRequired = ref(false)
const version = ref('')
// The first load: the mark circles until the session is known, then splashes,
// and the cover fades to show the page (docs/DESIGN.md).
const boot = ref<'loading' | 'done' | 'gone' | 'off'>('loading')
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches   // no fade, so no transitionend
watch(auth, (a) => { if (a !== 'loading' && boot.value === 'loading') boot.value = 'done' })
async function checkSession() {
  try {
    const s = await api<{ configured: boolean; authenticated: boolean; version: string; password_ignored?: boolean; username_required?: boolean }>('/api/session')
    configured.value = s.configured
    passwordIgnored.value = !!s.password_ignored
    usernameRequired.value = !!s.username_required
    version.value = s.version
    auth.value = s.authenticated ? 'signed-in' : 'signed-out'
  } catch {
    auth.value = 'signed-out'
  }
}
async function logout() {
  await runAction('logout', t('退出登录'), async () => {
    await api('/api/logout', { method: 'POST' }).catch(() => undefined)
    auth.value = 'signed-out'
  })
}

// The theme: the system's, or the one picked (kept in this browser).
type Theme = 'auto' | 'light' | 'dark'
const stored = (() => { try { return localStorage.getItem('roomkey-theme') as Theme | null } catch { return null } })()
const theme = ref<Theme>(stored ?? 'auto')
const dark = window.matchMedia('(prefers-color-scheme: dark)')
function applyTheme() {
  document.documentElement.dataset.theme = theme.value === 'auto' ? (dark.matches ? 'dark' : 'light') : theme.value
}
watch(theme, (v) => { try { localStorage.setItem('roomkey-theme', v) } catch { /* this visit only */ } applyTheme() })
dark.addEventListener('change', applyTheme)
applyTheme()
const NEXT_THEME: Record<Theme, Theme> = { auto: 'light', light: 'dark', dark: 'auto' }
const THEME_LABEL: Record<Theme, string> = { auto: '外观：跟随系统', light: '外观：浅色', dark: '外观：深色' }
const THEME_ICON: Record<Theme, string> = { auto: 'monitor', light: 'sun', dark: 'moon' }

onMounted(() => {
  readHash()
  window.addEventListener('hashchange', readHash)
  window.addEventListener('roomkey:signed-out', () => { auth.value = 'signed-out' })
  checkSession()
})
</script>

<template>
  <div v-if="boot !== 'off'" class="boot" :class="{ gone: boot === 'gone' }" data-test="boot" @transitionend.self="boot = 'off'">
    <RkMark :state="boot === 'loading' ? 'loading' : 'done'" @end="boot = reducedMotion ? 'off' : 'gone'" />
  </div>
  <Login v-if="auth === 'signed-out'" :configured="configured" :password-ignored="passwordIgnored" :username-required="usernameRequired" @done="auth = 'signed-in'" />
  <template v-else-if="auth === 'signed-in'">
    <header class="topbar">
      <a class="brand" href="#/overview"><img class="brand-mark" src="/logo.svg" alt="" data-test="logo">roomkey</a>
      <nav class="nav" :aria-label="t('主要页面')">
        <a v-for="p in pages.filter((x) => x.main)" :key="p.id" :href="`#/${p.id}`" :class="{ active: p.id === current }"
           :data-test="`nav-${p.id}`" :aria-current="p.id === current ? 'page' : undefined">{{ t(p.label) }}</a>
      </nav>
      <div class="bar-end">
        <nav class="nav">
          <a v-for="p in pages.filter((x) => !x.main)" :key="p.id" :href="`#/${p.id}`" :class="{ active: p.id === current }"
             :data-test="`nav-${p.id}`" :aria-current="p.id === current ? 'page' : undefined">{{ t(p.label) }}</a>
        </nav>
        <button class="icon-btn lang-btn" type="button" data-test="lang" :title="t('切换语言')" @click="setLang(lang === 'zh' ? 'en' : 'zh')">
          {{ lang === 'zh' ? 'EN' : '中' }}
        </button>
        <button class="icon-btn" type="button" :title="t(THEME_LABEL[theme])" :aria-label="t(THEME_LABEL[theme])" data-test="theme"
                @click="theme = NEXT_THEME[theme]"><Icon :name="THEME_ICON[theme]" /></button>
        <button class="icon-btn" type="button" :title="t('退出登录（所有设备上的登录都会失效）')" :aria-label="t('退出登录')" data-test="logout" @click="logout">
          <Icon name="logout" /></button>
        <button class="icon-btn menu-btn" type="button" :aria-label="t('菜单')" :aria-expanded="menuOpen" data-test="menu" @click="menuOpen = !menuOpen">
          <Icon :name="menuOpen ? 'x' : 'menu'" /></button>
      </div>
    </header>
    <nav class="drawer-nav" :class="{ open: menuOpen }" @click="menuOpen = false">
      <a v-for="p in pages.filter((x) => x.main)" :key="p.id" :href="`#/${p.id}`" :class="{ active: p.id === current }">{{ t(p.label) }}</a>
      <hr>
      <a v-for="p in pages.filter((x) => !x.main)" :key="p.id" :href="`#/${p.id}`" :class="{ active: p.id === current }">{{ t(p.label) }}</a>
    </nav>
    <main class="content">
      <component :is="page.component" :key="page.id" />
    </main>
    <Footer :version="version ? `v${version}` : ''" />
    <TaskDock />
  </template>
  <Hosts />
</template>
