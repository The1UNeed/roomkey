<script setup lang="ts">
// A user's key colour, as a key fob: beside their name in lists, in the
// charts' legends and tooltips. Identity is never the colour alone — the name
// is always next to it.
defineProps<{ color: string }>()
</script>

<template>
  <svg class="fob" viewBox="0 0 11 16" aria-hidden="true">
    <path d="M3.4 .5h4.2l2.9 3.1V14.5a1 1 0 0 1-1 1H1.5a1 1 0 0 1-1-1V3.6z" :fill="color" />
    <circle cx="5.5" cy="4.3" r="1.35" fill="var(--panel)" />
  </svg>
</template>
