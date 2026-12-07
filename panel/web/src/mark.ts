// The roomkey mark and how it moves (docs/DESIGN.md). Two arcs around a key:
// while something is under way there are only the arcs, circling; when it
// ends they come to rest and the key appears. RkMark.vue draws it; this is the
// motion, kept apart so it can be read (and tested) without a page.
//
// Progress moves only when it is given a reported value: nothing here
// advances it on a timer. With prefers-reduced-motion every state shows still.

export type MarkState =
  | 'idle'      // the logo
  | 'loading'   // under way, how far unknown: the arcs circle and stretch
  | 'progress'  // under way, this far (0–1, as reported): the arcs fill, still circling
  | 'waiting'   // waiting for an offline server: still and grey, a clock ticks
  | 'done'      // it ended: the arcs come to rest, burst out, the key pops in
  | 'unlock'    // signed in: done, then the key turns and the ring closes in brass
  | 'failed'    // it failed: the arcs come to rest, the key appears red and jiggles; it stays red
  | 'joined'    // a server joined: two dots fly in and become the arcs, the key lights up
  | 'online'    // a server reporting in: the key beats and a ring goes out

/** The key, in the mark's 64×64 box. */
export const MARK_KEY = 'M28.2 32.4 A7.1 7.1 0 1 1 35.8 32.4 L38.9 44 L25.1 44 Z'
/** Each arc's length, in degrees of the circle (the circles have pathLength 360). */
export const MARK_ARC = 134
/** Where the arcs start: two arcs of 134° with 46° gaps, the same every half turn. */
export const MARK_ARC_STARTS = [152, 332] as const

/** Where the arcs come to rest from `angle`: the next half turn at least 70° on. */
export const restAngle = (angle: number) => Math.ceil((angle + 70) / 180) * 180

/** The task ring's mood as the mark shows it. */
export const dockMark = (mood: 'moving' | 'stalled' | 'done' | 'failed'): MarkState =>
  ({ moving: 'progress', stalled: 'waiting', done: 'done', failed: 'failed' } as const)[mood]

const ENDINGS: readonly MarkState[] = ['done', 'unlock', 'failed', 'joined']
const BREATH = 1600   // one turn while loading, ms; progress turns at half that speed
const EASE = 'cubic-bezier(.3,.7,.3,1)'
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

export class MarkMotion {
  private rot: SVGGElement
  private fills: SVGCircleElement[]
  private k: SVGGElement
  private ripple: SVGCircleElement
  private spin: Animation | null = null
  private landing: Animation | null = null
  private breath: Animation[] = []
  private token = 0
  private p: number | null = null
  state: MarkState | 'landing' = 'idle'

  constructor(private svg: SVGSVGElement, private reduced = matchMedia('(prefers-reduced-motion: reduce)').matches) {
    this.rot = svg.querySelector('.mark-rot')!
    this.fills = [...svg.querySelectorAll<SVGCircleElement>('.mark-fill')]
    this.k = svg.querySelector('.mark-k')!
    this.ripple = svg.querySelector('.mark-ripple')!
  }

  /** Go to a state. Resolves true when an ending (done, unlock, failed, joined) has played out. */
  set(state: MarkState, progress?: number): Promise<boolean> {
    if (state === this.state && state !== 'progress' && state !== 'waiting') return Promise.resolve(false)
    switch (state) {
      case 'loading': this.loading(); break
      case 'progress': this.progress(progress ?? 0); break
      case 'waiting': void this.waiting(progress); break
      case 'online': this.enter('online'); this.stopSpin(); this.fill(MARK_ARC); break
      case 'idle': this.enter('idle'); this.stopSpin(); this.fill(MARK_ARC); break
      default: return this.end(state)
    }
    return Promise.resolve(false)
  }

  stop() { this.token++; this.stopBreath(); this.stopSpin() }

  private loading() {
    this.enter('loading'); this.p = null
    this.fill(MARK_ARC)
    this.spinAt(BREATH)
    if (!this.reduced)
      this.breath = this.fills.map((c) => c.animate(
        [{ strokeDasharray: '134 226' }, { strokeDasharray: '44 316' }, { strokeDasharray: '134 226' }],
        { duration: BREATH, iterations: Infinity, easing: 'ease-in-out' }))
  }

  private progress(p: number) {
    p = Math.min(1, Math.max(0, Number(p) || 0))
    if (this.state !== 'progress') { this.enter('progress'); this.spinAt(BREATH * 2) }
    this.p = p
    this.fill(MARK_ARC * Math.max(p, 0.04))   // never quite empty while work goes on
  }

  private waiting(p?: number) {
    if (this.state !== 'waiting') this.enter('waiting')
    if (typeof p === 'number') this.p = Math.min(1, Math.max(0, p))
    this.fill(this.p == null ? MARK_ARC : MARK_ARC * Math.max(this.p, 0.04))
    return this.land(900)
  }

  private async end(state: MarkState): Promise<boolean> {
    if (!ENDINGS.includes(state)) return false
    this.p = null
    const t = this.enter(state === 'joined' ? 'joined' : 'landing')
    this.fill(MARK_ARC)
    if (state === 'joined') return this.joined(t)
    await this.land(state === 'failed' ? 600 : 750)
    if (t !== this.token) return false
    this.show(state)
    if (this.reduced) return true
    if (state === 'failed') {
      this.k.animate([{ transform: 'scale(0)', opacity: 0 }, { transform: 'scale(1)', opacity: 1 }], { duration: 220, easing: 'ease-out' })
      await this.svg.animate([0, -4, 4, -3, 3, -1.5, 0].map((x) => ({ transform: `translateX(${x}px)` })),
        { duration: 600, easing: 'ease-in-out', delay: 120 }).finished.catch(() => undefined)
      return t === this.token
    }
    this.rot.animate([{ transform: 'scale(1)' }, { transform: 'scale(1.12)', offset: .35 }, { transform: 'scale(1)' }], { duration: 620, easing: EASE })
    this.k.animate([{ transform: 'scale(0)', opacity: 0 }, { transform: 'scale(1.18)', opacity: 1, offset: .6 }, { transform: 'scale(1)', opacity: 1 }],
      { duration: 560, easing: EASE, delay: 90, fill: 'backwards' })
    const ripple = this.ripple.animate([{ transform: 'scale(1)', opacity: .75 }, { transform: 'scale(3.2)', opacity: 0 }],
      { duration: 820, easing: 'ease-out', delay: 60 }).finished.catch(() => undefined)
    if (state === 'unlock') {
      await sleep(560)
      if (t !== this.token) return false
      // the key turns in the lock, and the ring closes in brass for a moment
      this.k.animate([{ transform: 'none' }, { transform: 'rotate(-90deg)', offset: .4 }, { transform: 'rotate(-90deg)', offset: .6 }, { transform: 'none' }],
        { duration: 900, easing: 'cubic-bezier(.5,0,.3,1)' })
      this.svg.classList.add('mark-closed'); this.fill(180)
      await sleep(520)
      this.svg.classList.remove('mark-closed'); this.fill(MARK_ARC)
      await sleep(380)
    }
    await ripple
    return t === this.token
  }

  private async joined(t: number): Promise<boolean> {
    this.stopSpin()
    if (this.reduced) { this.show('idle'); return true }
    this.rot.animate([{ transform: 'scale(1.5) rotate(-40deg)', opacity: 0 }, { transform: 'none', opacity: 1 }],
      { duration: 800, easing: 'cubic-bezier(.2,.8,.2,1)', fill: 'backwards' })
    this.fills.forEach((c) => c.animate([{ strokeDasharray: '0 360' }, { strokeDasharray: '134 226' }],
      { duration: 700, delay: 350, easing: 'cubic-bezier(.3,.7,.2,1)', fill: 'backwards' }))
    this.k.animate([{ transform: 'scale(.82)', opacity: .35 }, { transform: 'none', opacity: 1 }],
      { duration: 450, delay: 950, easing: 'cubic-bezier(.3,1.5,.5,1)', fill: 'backwards' })
    await this.ripple.animate([{ transform: 'scale(1)', opacity: .7 }, { transform: 'scale(3.1)', opacity: 0 }],
      { duration: 900, delay: 1050, easing: 'ease-out' }).finished.catch(() => undefined)
    if (t !== this.token) return false
    this.show('idle')
    return true
  }

  // ── the parts ──
  private enter(state: MarkState | 'landing') {
    this.show(state)
    this.stopBreath()
    this.svg.classList.remove('mark-closed')
    return ++this.token
  }

  private show(state: MarkState | 'landing') {
    this.state = state
    this.svg.dataset.state = state
  }

  private angle() {   // the arcs' rotation right now, 0–360
    const m = getComputedStyle(this.rot).transform
    if (!m || m === 'none') return 0
    const [a, b] = m.slice(m.indexOf('(') + 1, -1).split(',').map(Number)
    return (Math.atan2(b, a) * 180 / Math.PI + 360) % 360
  }

  private spinAt(period: number) {
    if (this.reduced) return
    if (this.spin && !this.landing) { this.spin.updatePlaybackRate(BREATH / period); return }
    const a = this.stopSpin()
    this.spin = this.rot.animate([{ transform: `rotate(${a}deg)` }, { transform: `rotate(${a + 360}deg)` }],
      { duration: BREATH, iterations: Infinity, easing: 'linear' })
    this.spin.playbackRate = BREATH / period
  }

  private stopSpin() {
    const a = this.angle()
    this.spin?.cancel(); this.spin = null
    this.landing?.cancel(); this.landing = null
    return a
  }

  // slow down to rest, from wherever it is
  private async land(duration: number) {
    if (this.reduced || (!this.spin && !this.landing)) { this.stopSpin(); return }
    const a = this.stopSpin()
    const anim = this.rot.animate([{ transform: `rotate(${a}deg)` }, { transform: `rotate(${restAngle(a)}deg)` }],
      { duration, easing: 'cubic-bezier(.12,.7,.25,1)', fill: 'forwards' })
    this.landing = anim
    try { await anim.finished } catch { return }
    if (this.landing === anim) { anim.cancel(); this.landing = null }
  }

  private stopBreath() {
    if (!this.breath.length) return
    // keep the length it had, so the change to the next one is smooth
    for (const c of this.fills) c.style.strokeDasharray = getComputedStyle(c).strokeDasharray
    this.breath.forEach((b) => b.cancel()); this.breath = []
    this.fills[0]?.getBoundingClientRect()
  }

  private fill(len: number) { for (const c of this.fills) c.style.strokeDasharray = `${len} ${360 - len}` }
}
