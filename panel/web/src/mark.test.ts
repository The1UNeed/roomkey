// The mark's motion rules that don't need a page (docs/DESIGN.md).
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { dockMark, MARK_ARC, MARK_ARC_STARTS, restAngle } from './mark'

describe('the mark', () => {
  it('comes to rest at a half turn, always moving on (never backwards, never a jerk to a stop)', () => {
    for (const a of [0, 1, 45, 109, 110, 111, 179, 180, 250, 290, 359.9]) {
      const r = restAngle(a)
      expect(r % 180).toBe(0)
      expect(r - a).toBeGreaterThanOrEqual(70)
      expect(r - a).toBeLessThan(250)
    }
  })

  it('is two arcs of the same length, half a turn apart, with equal gaps', () => {
    expect(MARK_ARC_STARTS[1] - MARK_ARC_STARTS[0]).toBe(180)
    expect(2 * MARK_ARC + 2 * (180 - MARK_ARC)).toBe(360)
  })

  it('shows the task ring as progress, waiting, done or failed', () => {
    expect(dockMark('moving')).toBe('progress')
    expect(dockMark('stalled')).toBe('waiting')
    expect(dockMark('done')).toBe('done')
    expect(dockMark('failed')).toBe('failed')
  })

  it('never moves progress from a timer', () => {
    const src = readFileSync(new URL('./mark.ts', import.meta.url), 'utf8')
    // timers only pace the endings (sleep), never the fill
    expect(src).not.toMatch(/setInterval/)
    expect(src.match(/this\.fill\([^)]*\)/g)!.every((f) => /MARK_ARC|180|len/.test(f))).toBe(true)
  })

  it('no spinner of its own anywhere: every page uses the mark', () => {
    const css = readFileSync(new URL('./style.css', import.meta.url), 'utf8')
    expect(css).not.toMatch(/\.spinner\b/)
    expect(css).not.toMatch(/@keyframes spin\b/)
  })
})
