<script setup lang="ts">
// A user's last days at a glance: one thin column a day in their colour,
// scaled to their own busiest day (the number beside it says how much).
import { computed } from 'vue'

const props = withDefaults(defineProps<{ values: number[]; color: string; width?: number; height?: number }>(), { width: 84, height: 22 })
const bars = computed(() => {
  const max = Math.max(...props.values, 0)
  const n = props.values.length || 1, slot = props.width / n, w = Math.max(1.5, Math.min(4, slot - 1.5))
  return props.values.map((v, i) => {
    const h = max ? Math.max(v > 0 ? 1.5 : 0, (v / max) * props.height) : 0
    return { x: i * slot + (slot - w) / 2, y: props.height - h, w, h }
  })
})
</script>

<template>
  <svg class="spark" :width="width" :height="height" :viewBox="`0 0 ${width} ${height}`" aria-hidden="true">
    <line :x1="0" :x2="width" :y1="height - 0.5" :y2="height - 0.5" stroke="var(--line)" />
    <rect v-for="(b, i) in bars" :key="i" :x="b.x" :y="b.y" :width="b.w" :height="b.h" rx="1" :fill="color" />
  </svg>
</template>
