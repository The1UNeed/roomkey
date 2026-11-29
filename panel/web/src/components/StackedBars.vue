<script setup lang="ts">
// Bytes per day as columns, one segment per series (a user, usually), the
// series in a fixed order from the baseline up, so a colour always sits in
// the same place. Every day of the window is drawn, those without traffic
// too. Hover, a touch or the arrow keys (once focused) show the day: its
// total and each series' share. A legend names the series (two or more);
// a table carries the same numbers for screen readers.
import { computed, ref } from 'vue'
import { formatBytes, shortDay, weekday } from '../api'
import { byteTick, byteTicks, labelWidth, useWidth } from '../chart'
import { t } from '../i18n'
import Fob from './Fob.vue'

export type StackSeries = { key: string; name: string; color: string; values: number[] }
const props = withDefaults(defineProps<{
  days: string[]; series: StackSeries[]; height?: number; since?: string | null; test?: string; legend?: boolean
}>(), { height: 210, since: null, test: undefined, legend: true })

const plot = ref<HTMLElement | null>(null)
const width = useWidth(plot)

const totals = computed(() => props.days.map((_, i) => props.series.reduce((a, s) => a + (s.values[i] || 0), 0)))
const seriesTotals = computed(() => props.series.map((s) => s.values.reduce((a, v) => a + (v || 0), 0)))
const total = computed(() => totals.value.reduce((a, v) => a + v, 0))

const H = computed(() => props.height)
const T = 8, B = 24
const plotH = computed(() => H.value - T - B)
const ticks = computed(() => byteTicks(Math.max(0, ...totals.value)))
const top = computed(() => ticks.value[ticks.value.length - 1] || 1)
const gutter = computed(() => labelWidth(ticks.value.map(byteTick)) + 12)
const slot = computed(() => Math.max(0, width.value - gutter.value) / Math.max(1, props.days.length))
const barW = computed(() => Math.max(2, Math.min(24, slot.value * 0.64)))
const cx = (i: number) => gutter.value + slot.value * (i + 0.5)
const y = (v: number) => T + plotH.value - (v / top.value) * plotH.value
const GAP = 2

/** a rectangle, 4px round on top when it is the column's top segment */
function seg(x: number, w: number, y0: number, y1: number, round: boolean): string {
  const h = y1 - y0
  if (h <= 0) return ''
  if (!round) return `M${x},${y1}V${y0}H${x + w}V${y1}Z`
  const r = Math.min(4, w / 2, h)
  return `M${x},${y1}V${y0 + r}Q${x},${y0} ${x + r},${y0}H${x + w - r}Q${x + w},${y0} ${x + w},${y0 + r}V${y1}Z`
}
const columns = computed(() => props.days.map((day, i) => {
  const w = barW.value, x = cx(i) - w / 2, base = T + plotH.value
  const parts: { key: string; d: string; color: string }[] = []
  const nonzero = props.series.map((s, k) => ({ s, k, v: s.values[i] || 0 })).filter((p) => p.v > 0)
  let acc = 0
  nonzero.forEach((p, n) => {
    const lo = acc, hi = acc + p.v
    acc = hi
    // the 2px surface gap sits under every segment but the lowest
    const y1 = n === 0 ? base : y(lo) - GAP
    let y0 = y(hi)
    if (n === nonzero.length - 1) y0 = Math.min(y0, base - 2, y1 - 1)   // a tiny day, or top segment, still shows
    parts.push({ key: p.s.key, d: seg(x, w, y0, y1, n === nonzero.length - 1), color: p.s.color })
  })
  return { day, parts, before: !!props.since && day < props.since }
}))

// a date under every few columns, today's always among them
const labels = computed(() => {
  const n = props.days.length, every = Math.max(1, Math.ceil(n / Math.max(2, Math.floor((width.value - gutter.value) / 60))))
  return props.days.map((_, i) => i).filter((i) => (n - 1 - i) % every === 0)
})

const active = ref<number | null>(null)
function point(e: PointerEvent) {
  if (!plot.value || !slot.value) return
  const i = Math.floor((e.clientX - plot.value.getBoundingClientRect().left - gutter.value) / slot.value)
  active.value = Math.min(props.days.length - 1, Math.max(0, i))
}
function key(e: KeyboardEvent) {
  const n = props.days.length, i = active.value ?? n - 1
  const next = ({ ArrowLeft: i - 1, ArrowRight: i + 1, Home: 0, End: n - 1 } as Record<string, number>)[e.key]
  if (next === undefined) return
  e.preventDefault()
  active.value = Math.min(n - 1, Math.max(0, next))
}
const tip = computed(() => {
  if (active.value === null || !width.value) return null
  const i = active.value, x = cx(i)
  // the top segment first, as it is stacked
  const rows = props.series.map((s) => ({ s, v: s.values[i] || 0 })).filter((r) => r.v > 0).reverse()
  return {
    day: props.days[i], total: totals.value[i], rows, before: columns.value[i].before,
    style: x > width.value - 200 ? { right: `${width.value - x + barW.value / 2 + 12}px` } : { left: `${x + barW.value / 2 + 12}px` },
  }
})
</script>

<template>
  <div class="chart-box" :data-test="test" tabindex="0" role="figure"
       :aria-label="t('最近 {n} 天每天的流量，共 {total}；左右方向键逐日查看', { n: days.length, total: formatBytes(total) })"
       @keydown="key" @focus="active ??= days.length - 1" @blur="active = null">
    <div ref="plot" class="chart-plot" :class="{ hovering: active !== null }"
         @pointermove="point" @pointerdown="point" @pointerleave="active = null">
      <svg v-if="width" :width="width" :height="H" aria-hidden="true">
        <g class="chart-grid">
          <line v-for="v in ticks" :key="v" :x1="gutter" :x2="width" :y1="Math.round(y(v)) + 0.5" :y2="Math.round(y(v)) + 0.5" />
        </g>
        <g class="chart-axis">
          <text v-for="v in (total ? ticks : [0])" :key="v" :x="gutter - 10" :y="y(v)" dy="0.32em" text-anchor="end">{{ byteTick(v) }}</text>
          <text v-for="i in labels" :key="i" :x="cx(i)" :y="H - 6" text-anchor="middle">{{ shortDay(days[i]) }}</text>
        </g>
        <rect v-if="active !== null" class="chart-col" :x="cx(active) - slot / 2 + 1" :y="T" :width="Math.max(0, slot - 2)" :height="plotH" rx="4" />
        <g v-for="(c, i) in columns" :key="c.day" class="col-bar" :class="{ on: active === i, before: c.before }" :data-day="c.day">
          <path v-for="p in c.parts" :key="p.key" :d="p.d" :fill="p.color" />
        </g>
      </svg>
      <div v-if="width && !total" class="chart-empty" data-test="chart-empty">{{ t('这段时间还没有流量') }}</div>
      <div v-if="tip" class="chart-tip" :style="tip.style" data-test="chart-tip">
        <div class="tip-head"><span>{{ shortDay(tip.day) }} {{ weekday(tip.day) }}</span><span class="tip-total">{{ formatBytes(tip.total) }}</span></div>
        <div v-for="r in tip.rows" :key="r.s.key" class="tip-row"><Fob :color="r.s.color" /><span>{{ r.s.name }}</span><span class="v">{{ formatBytes(r.v) }}</span></div>
        <div v-if="tip.before" class="faint">{{ t('上个周期，不计入本周期') }}</div>
      </div>
    </div>
    <div v-if="legend && series.length > 1" class="legend" data-test="chart-legend">
      <span v-for="(s, k) in series" :key="s.key"><Fob :color="s.color" />{{ s.name }} <b>{{ formatBytes(seriesTotals[k]) }}</b></span>
    </div>
    <div class="sr-only">
      <table>
        <caption>{{ t('每天的流量（北京时间的日期）') }}</caption>
        <thead><tr><th scope="col">{{ t('日期') }}</th><th v-for="s in series" :key="s.key" scope="col">{{ s.name }}</th></tr></thead>
        <tbody><tr v-for="(d, i) in days" :key="d"><th scope="row">{{ d }}</th><td v-for="s in series" :key="s.key">{{ formatBytes(s.values[i] || 0) }}</td></tr></tbody>
      </table>
    </div>
  </div>
</template>
