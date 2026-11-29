<script setup lang="ts">
// At the foot of every page: where this panel's source lives (the AGPL asks
// that anyone using a changed copy over the network can get it), its license,
// and the notice that names the projects it is built on.
import { t } from '../i18n'
const REPO = 'https://github.com/The1UNeed/roomkey'
const NOTICE = `${REPO}/blob/main/NOTICE`
defineProps<{ version?: string }>()
</script>

<template>
  <footer class="footer" data-test="footer">
    <span>{{ version ? `roomkey ${version}` : 'roomkey' }}</span>
    <a :href="REPO" target="_blank" rel="noopener noreferrer" data-test="source">{{ t('源代码') }}</a>
    <a :href="NOTICE" target="_blank" rel="noopener noreferrer" data-test="license">{{ t('AGPL-3.0 与致谢') }}</a>
  </footer>
</template>
