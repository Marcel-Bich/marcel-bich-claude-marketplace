// Engine tests of the credo band's toasts (run: claude plugin test plugins/credo).
// The hooks below stand for the engine: credo's core scripts answer from a
// table, the clock is mocked, and every $.ui.toast is recorded.

import { expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'

const BASE = { clarify: 1, go: 3, blocked: 0, done: 5, verified: 2, archived: 0, hold: 0, future: 0 }
const STATUS = { mode: 'active', role: null, autonomy: { running: false, paused: false, wake_scheduled: null } }

type Reply = { counts: object; delayMs: number }

// the world beneath the band; `replies` answers the count polls in order (the
// last one repeats), each after its own delay on the mocked clock
function world(on: On, replies: Reply[], status: () => object = () => STATUS, marker: object | null = null) {
  const clock = mock.clock(on)
  mock.env(on, { HOME: '/home/myuser' })
  const toasts: string[] = []
  let polls = 0
  on('ui.toast', (_, e) => {
    toasts.push(e.text)
    return { value: undefined }
  })
  on('ui.log', () => ({ value: undefined }))
  on('ui.panes', () => ({ value: [] }))
  on('session.id', () => ({ value: 'sid-1' }))
  on('session.info', () => ({ value: { platform: 'linux' } as never }))
  on('command.register', () => ({ value: { command: 'credo-items' } as never }))
  // the self-restart marker (credo-self-restart.py), when the test gives one
  on('fs.stat', (_, e) =>
    marker && e.path.endsWith('self-restart.json')
      ? ({ value: { kind: 'file', size: 1, mtimeMs: 1 } } as never)
      : ({ deny: 'no marker' } as never),
  )
  on('fs.read', (_, e) => ({
    value: marker && e.path.endsWith('self-restart.json') ? JSON.stringify(marker) : '[]',
  }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.call', () => ({ result: {} }) as never)
  on('process.run', async (_, e) => {
    const script = e.argv[0] ?? ''
    if (script.endsWith('credo-item-counts.sh')) {
      const r = replies[Math.min(polls, replies.length - 1)]!
      polls += 1
      if (r.delayMs > 0) await clock.sleep(r.delayMs)
      return { value: { exitCode: 0, stdout: JSON.stringify(r.counts), stderr: '' } as never }
    }
    if (script.endsWith('credo-session-status.sh'))
      return { value: { exitCode: 0, stdout: JSON.stringify(status()), stderr: '' } as never }
    return { value: { exitCode: 1, stdout: '', stderr: '' } as never }
  })
  return { clock, toasts }
}

test('one item move polled by several overlapping refreshes gives one toast', async ($, on) => {
  const moved = { ...BASE, clarify: 0, go: 4 }
  const { clock, toasts } = world(on, [
    { counts: BASE, delayMs: 0 },
    { counts: moved, delayMs: 0 },
    { counts: moved, delayMs: 0 },
    { counts: moved, delayMs: 0 },
  ])
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.settle()
  // two Bash calls and the 10 s poll all ask before any answer is back
  void $.tool.call({ tool: 'Bash', command: 'mv a b' })
  void $.tool.call({ tool: 'Bash', command: 'ls' })
  await clock.settle()
  await clock.advance(10000)
  await clock.advance(10000)
  expect(toasts.filter(t => t.startsWith('credo:'))).toEqual(['credo: cf 1→0 · go 3→4'])
})

test('an older poll answering after a newer one does not toast the move back and again', async ($, on) => {
  const moved = { ...BASE, clarify: 0, go: 4 }
  const { clock, toasts } = world(on, [
    { counts: BASE, delayMs: 0 },
    // started before the move, answers last with the old counts
    { counts: BASE, delayMs: 2000 },
    { counts: moved, delayMs: 100 },
    { counts: moved, delayMs: 100 },
  ])
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.settle()
  void $.tool.call({ tool: 'Bash', command: 'ls' })
  await clock.settle()
  void $.tool.call({ tool: 'Bash', command: 'mv a b' })
  await clock.advance(3000)
  // the next poll (10 s interval) sees the moved counts again
  await clock.advance(10000)
  await clock.advance(10000)
  expect(toasts.filter(t => t.startsWith('credo:'))).toEqual(['credo: cf 1→0 · go 3→4'])
})

test('a genuinely new move with the same numbers toasts again', async ($, on) => {
  const moved = { ...BASE, clarify: 0, go: 4 }
  const { clock, toasts } = world(on, [
    { counts: BASE, delayMs: 0 },
    { counts: moved, delayMs: 0 },
    { counts: BASE, delayMs: 0 },
    { counts: moved, delayMs: 0 },
  ])
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.settle()
  for (let i = 0; i < 3; i++) {
    await $.tool.call({ tool: 'Bash', command: 'mv a b' })
    await clock.advance(7000)
  }
  expect(toasts.filter(t => t.startsWith('credo:'))).toEqual([
    'credo: cf 1→0 · go 3→4',
    'credo: cf 0→1 · go 4→3',
    'credo: cf 1→0 · go 3→4',
  ])
})

test('a pause seen by overlapping status polls gives one toast', async ($, on) => {
  let paused = false
  const { clock, toasts } = world(on, [{ counts: BASE, delayMs: 0 }], () => ({
    mode: 'autonomous',
    role: null,
    autonomy: { running: false, paused, wake_scheduled: null },
  }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.settle()
  paused = true
  void $.tool.call({ tool: 'Bash', command: 'a' })
  void $.tool.call({ tool: 'Bash', command: 'b' })
  void $.tool.call({ tool: 'Bash', command: 'c' })
  await clock.settle()
  await clock.advance(10000)
  await clock.advance(10000)
  expect(toasts.filter(t => t.includes('autonomous run'))).toEqual(['credo: autonomous run paused'])
})

const MARKER = { session_id: 'sid-1', status: 'pending', reason: 'cc-up after push', scheduled: '2030-01-01T00:05:00+00:00' }
const restartToasts = (toasts: string[]) => toasts.filter(t => t.includes('self-restart'))

test('a pending self-restart shows one standing toast while the band ticks', async ($, on) => {
  const { clock, toasts } = world(on, [{ counts: BASE, delayMs: 0 }], () => STATUS, MARKER)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(5000)
  void $.tool.call({ tool: 'Bash', command: 'ls' })
  await clock.advance(5000)
  expect(restartToasts(toasts).length).toBe(1)
})

test('a reloaded band does not repeat the restart toast an earlier copy showed', async ($, on) => {
  // what the copy before the reload stored: the key of the toast it showed
  const key = `sid-1|${Date.parse(MARKER.scheduled)}|${MARKER.reason}`
  let version = 1
  on('state.get', { plugin: 'credo', key: 'restartToastKey' }, () => ({ value: { value: key, version } }) as never)
  on('state.set', { plugin: 'credo', key: 'restartToastKey' }, () => ({ value: { isSet: true, version: ++version } }) as never)
  const { clock, toasts } = world(on, [{ counts: BASE, delayMs: 0 }], () => STATUS, MARKER)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.advance(5000)
  expect(restartToasts(toasts)).toEqual([])
})
