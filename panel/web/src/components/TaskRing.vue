<script setup lang="ts">
// A progress ring: the arc is how far along, the short one going round it
// says work is still going on (still, when motion is reduced).
defineProps<{ progress: number; moving: boolean }>()
</script>

<template>
  <svg class="ring" viewBox="0 0 44 44" aria-hidden="true">
    <circle class="ring-track" cx="22" cy="22" r="19" />
    <circle v-if="moving" class="ring-sweep" cx="22" cy="22" r="19" pathLength="100" stroke-dasharray="8 92" />
    <!-- never quite empty while work goes on; empty while it only waits -->
    <circle v-if="moving || progress" class="ring-arc" cx="22" cy="22" r="19" pathLength="100" :stroke-dasharray="`${Math.max(5, progress * 100)} 100`" />
  </svg>
</template>
