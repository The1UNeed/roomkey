import { describe, expect, it } from 'vitest'
import { isMoving, isStalled, mergeTasks, panelProgress, taskProgress, type PanelTask } from './tasks'

const task = (x: Partial<PanelTask>): PanelTask => ({
  id: 1, kind: 'agent.update', status: 'queued', error: null, created_at: '2026-11-30 10:00:00',
  server_id: 1, server: 'hk1', online: 1, node_id: null, node: null, ...x,
})

describe('the task list', () => {
  it('takes what is under way, not what ended before it was seen', () => {
    expect(mergeTasks([], [task({ id: 1 }), task({ id: 2, status: 'done' })], new Set()).map((x) => x.id)).toEqual([1])
  })
  it('keeps how a followed task ended, with its deleted node’s name', () => {
    const before = [task({ kind: 'node.delete', status: 'running', node_id: 4, node: 'hk-a' })]
    const [x] = mergeTasks(before, [task({ kind: 'node.delete', status: 'done' })], new Set([1]))
    expect([x.status, x.node]).toEqual(['done', 'hk-a'])
    expect(mergeTasks([x], [], new Set())).toEqual([x])
  })
  it('a removal is done when its task goes with the server; its other tasks just go', () => {
    const before = [task({ id: 1, kind: 'agent.leave', status: 'running' }), task({ id: 2, kind: 'status' })]
    expect(mergeTasks(before, [], new Set([1, 2])).map((x) => [x.id, x.status])).toEqual([[1, 'done']])
  })
  it('trying again takes the place of the try that failed, on that server only', () => {
    const before = [task({ id: 1, status: 'failed' }), task({ id: 2, status: 'failed', server_id: 2 })]
    expect(mergeTasks(before, [task({ id: 3 })], new Set()).map((x) => x.id)).toEqual([2, 3])
  })
  it('a task this answer was not asked about stays', () => {
    expect(mergeTasks([task({})], [], new Set())).toHaveLength(1)
  })
})

describe('progress', () => {
  it('follows the steps reported; an update is not complete while it installs', () => {
    const steps = (['queued', 'running', 'installing', 'done'] as const).map((status) => taskProgress(task({ status })))
    expect(steps).toEqual([0, 1 / 3, 2 / 3, 1])
    expect(taskProgress(task({ kind: 'status', status: 'running' }))).toBe(1 / 2)
  })
  it('a task for an offline server waits, but one installing (its agent restarts) is moving', () => {
    expect(isStalled(task({ online: 0 }))).toBe(true)
    expect(isMoving(task({ online: 0, status: 'installing' }))).toBe(true)
    expect(isStalled(task({ online: 0, status: 'failed' }))).toBe(false)
  })
  it('the panel’s own update: files, then the code', () => {
    expect(panelProgress(null)).toBe(0)
    expect(panelProgress({ version: '1.0.0', stage: 'assets', uploaded: 5, total: 10 })).toBeCloseTo(0.45)
    expect(panelProgress({ version: '1.0.0', stage: 'script' })).toBe(0.9)
    expect(panelProgress({ version: '1.0.0', stage: 'done' })).toBe(1)
  })
})
