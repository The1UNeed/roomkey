import { describe, expect, it } from 'vitest'
import { updateFinished } from './tasks'

describe('when an update has finished', () => {
  const done = (before: [string | null, string | null], now: [string | null, string | null]) =>
    updateFinished({ agent: before[0], stack: before[1] }, { agent: now[0], stack: now[1] }, '0.16.0')
  it('with a new roomkey-agent: its replacement is the last step', () => {
    expect(done(['0.15.0', 'a'], ['0.16.0', 'b'])).toBe(true)
    expect(done(['0.15.0', 'a'], ['0.16.0', 'a'])).toBe(true)
  })
  it('not with a new roomkey while roomkey-agent is still the old one', () => {
    expect(done(['0.15.0', 'a'], ['0.15.0', 'b'])).toBe(false)
  })
  it('with a new roomkey when roomkey-agent was current', () => {
    expect(done(['0.16.0', 'a'], ['0.16.0', 'b'])).toBe(true)
  })
  it('not when nothing changed, or no version was reported', () => {
    expect(done(['0.16.0', 'a'], ['0.16.0', 'a'])).toBe(false)
    expect(done(['0.15.0', 'a'], [null, null])).toBe(false)
  })
})
