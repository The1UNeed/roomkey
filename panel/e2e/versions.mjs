// The panel's version (PANEL_VERSION in worker/src/index.ts) and the mock's
// "newer release" one minor above it, so the update checks hold after any bump
// (the release workflow bumps PANEL_VERSION by itself).
import { readFileSync } from 'node:fs'

const src = readFileSync(new URL('../worker/src/index.ts', import.meta.url), 'utf8')
export const PANEL_VERSION = /^const PANEL_VERSION = '(\d+)\.(\d+)\.(\d+)'/m.exec(src)?.slice(1, 4).join('.')
if (!PANEL_VERSION) throw new Error('worker/src/index.ts has no PANEL_VERSION x.y.z')
const [major, minor] = PANEL_VERSION.split('.').map(Number)
export const NEXT_VERSION = `${major}.${minor + 1}.0`
