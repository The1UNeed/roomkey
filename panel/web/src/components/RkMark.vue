<script setup lang="ts">
// The roomkey mark, still or moving (docs/DESIGN.md, mark.ts). Its size comes
// from CSS (width/height); `mono` takes the text colour, for buttons.
//   <RkMark state="loading" mono decorative class="inline-mark" />   in a button that is working
//   <RkMark :state="busy ? 'progress' : 'done'" :progress="p" />     a task: real progress, then the splash
import { onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { t } from '../i18n'
import { MARK_ARC_STARTS, MARK_KEY, MarkMotion, type MarkState } from '../mark'

const props = withDefaults(defineProps<{ state?: MarkState; progress?: number; mono?: boolean; decorative?: boolean }>(), { state: 'idle' })
const emit = defineEmits<{ (e: 'end', state: MarkState): void }>()

const MARK_LABEL: Record<MarkState, string> = {
  idle: 'roomkey', loading: '加载中', progress: '进行中', waiting: '等服务器上线', done: '完成',
  unlock: '已登录', failed: '失败', joined: '已接入', online: '在线',
}

const svg = ref<SVGSVGElement | null>(null)
let motion: MarkMotion | null = null
async function apply() {
  if (!motion) return
  const state = props.state
  if (await motion.set(state, props.progress)) emit('end', state)
}
onMounted(() => { motion = new MarkMotion(svg.value!); void apply() })
watch(() => props.state, apply)
watch(() => props.progress, (p) => { if (props.state === 'progress' || props.state === 'waiting') void motion?.set(props.state, p) })
onBeforeUnmount(() => motion?.stop())
</script>

<template>
  <svg ref="svg" class="mark" :class="{ mono }" viewBox="0 0 64 64" data-state="idle"
       :role="decorative ? undefined : state === 'progress' ? 'progressbar' : 'img'" :aria-hidden="decorative ? 'true' : undefined"
       :aria-label="decorative ? undefined : t(MARK_LABEL[state])"
       :aria-valuemin="state === 'progress' && !decorative ? 0 : undefined" :aria-valuemax="state === 'progress' && !decorative ? 100 : undefined"
       :aria-valuenow="state === 'progress' && !decorative ? Math.round((progress ?? 0) * 100) : undefined">
    <g class="mark-rot">
      <circle v-for="r in MARK_ARC_STARTS" :key="`t${r}`" class="mark-track" cx="32" cy="32" r="23.5" pathLength="360" :transform="`rotate(${r} 32 32)`" />
      <circle v-for="r in MARK_ARC_STARTS" :key="`f${r}`" class="mark-fill" cx="32" cy="32" r="23.5" pathLength="360" :transform="`rotate(${r} 32 32)`" />
    </g>
    <g class="mark-clock"><line x1="32" y1="32" x2="36.5" y2="32" /><line class="mark-min" x1="32" y1="32" x2="32" y2="25" /></g>
    <circle class="mark-ripple" cx="32" cy="32" r="9" />
    <g class="mark-k"><path class="mark-key" :d="MARK_KEY" /></g>
  </svg>
</template>
