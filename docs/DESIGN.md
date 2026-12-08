# roomkey design guide

<img src="../panel/web/public/logo.svg" width="72" alt="the roomkey mark">

roomkey is a front desk for a handful of friends' keys. It should feel calm, plain and trustworthy: porcelain and ink, lobby green for what you act on, brass for where you are, and one mark that tells you whether something is still under way or has ended. This guide covers the mark, colour, type and motion, and where each one is used. [AGENTS.md](../AGENTS.md) has the rules for actions that this design makes visible, so read both.

## 1. The mark

Two jade arcs around a brass key. The arcs are the servers dialling out to one panel, and the key is the one key each person gets.

| Part | Spec (64 × 64 box) |
|---|---|
| Arcs | A circle of radius 23.5 at (32, 32), stroke 7.4, round caps. Two arcs of **134°** each, starting at 152° and 332° (clockwise from 3 o'clock), which leaves two **46°** gaps, at the top right and the bottom left. The mark looks the same after half a turn. |
| Key | `M28.2 32.4 A7.1 7.1 0 1 1 35.8 32.4 L38.9 44 L25.1 44 Z`: a round head over a flared body, with no outline. |
| Colours | Arcs: jade `#2d9173` (`--mark-arc`). Key: brass `#e0a430` (`--mark-key`). The same on light and dark backgrounds. |

**Files.** `panel/web/public/logo.svg` and `favicon.svg` are the still mark. `components/RkMark.vue` (with `mark.ts`) is the mark everywhere it moves. The subscription page draws it inline (`MARK_SVG` in `worker/src/roomkey.ts`, because its CSP allows no images). roomkey-agent's local page uses `stack/agent/local/favicon.svg`. The terminal menu (`stack/manager.sh`) draws it in box characters:

```
 ╭────
 │  ●  ╷
 │  ▲  │
 ╵     │
   ────╯
```

**Use it like this:**
- **No tile.** It reads on light and dark backgrounds alike. In the task button it sits on the ink circle, and takes `--ring-*` colours there so it keeps its contrast.
- **At least 16 px.** At 16 px and below, use one colour (`mono`, which takes the text colour).
- **Clear space** of at least an eighth of its size on every side.
- **The wordmark** is lowercase **roomkey** in the page font at weight 650, to the right of the mark, with a 9 px gap at a 22 px mark (the top bar). Never put the name inside the mark.

**Don't:**
- colour the two arcs differently;
- add a third arc, or close the gaps (they close only for a moment, in the sign-in ending);
- show it rotated when it's at rest;
- outline it, or add shadows or gradients to it;
- stretch it;
- show the key while something is under way (see Motion).

## 2. Colour

Colours are tokens in `panel/web/src/style.css`, and components use nothing else. Dark mode is its own set of values, not the light set inverted.

| Token | Light | Dark | For |
|---|---|---|---|
| `--bg` `--panel` `--wash` `--wash-2` | porcelain → white | deep green-greys | the page, cards, quiet fills |
| `--line` `--line-strong` | | | borders |
| `--ink` `--ink-2` `--ink-3` | `#16201c` … | `#e6ebe8` … | text, from primary to faint |
| `--lobby` `--lobby-ink` `--lobby-soft` | `#1e4a3c` | `#bfdccd` | what you act on (primary buttons) |
| `--brass` `--brass-mark` `--brass-soft` | `#8c6414` / `#c2922e` | `#dcac52` | where you are: links, the active tab, focus |
| `--ok` `--warn` `--err` `--info` (+ `-soft`) | | | status text and soft backgrounds |
| `--series-1…8`, `--series-other` | | | one colour per user, the same on every chart and list |
| `--ring-go` `--ring-ok` `--ring-err` `--ring-mute` | | | colours that read on the ink circle (the task button) |
| `--mark-arc` `--mark-key` `--mark-mute` `--mark-err` | `#2d9173` `#e0a430` `#9aa7a1` `--err` | (same) | the mark |
| `--qr-bg` `--qr-ink` | `#ffffff` `#16201c` | (same) | QR codes: dark on light in both themes, so every scanner reads them |

Nothing else on the page is loud. The users' series colours and the mark are the only colour that isn't status.

## 3. Type, shape and depth

- **Font:** Instrument Sans, falling back to PingFang SC, Hiragino Sans GB, Noto Sans SC, Microsoft YaHei, then the system font. Monospace for addresses, tokens and commands.
- **Size:** 14 px base, line height 1.55. Headings use weight 600 with slightly tight letter spacing. Numbers use tabular figures (`.num`).
- **Corners:** `--r-s` 6 px (inputs, buttons, badges), `--r-m` 10 px (cards, toasts), `--r-l` 16 px (dialogs).
- **Depth:** a single raised shadow, `--shadow-pop`, for dialogs, toasts, menus and the task button. Nothing else floats.

## 4. Motion

Motion reports what's happening. It never decorates, and it never pretends.

1. **While something is under way, there are only the arcs.** They circle. The key is not there.
2. **The key means it has ended.** When the work ends, the arcs slow to rest from wherever they are (they never jump to a stop), then the mark splashes and the key appears.
3. **Progress is what was reported.** A determinate mark fills only to a value the server reported (AGENTS.md § "Progress is what was reported"). Nothing advances it on a timer, and `mark.test.ts` checks this.
4. **Waiting is not progress.** A task waiting for an offline server stops, turns grey and shows a ticking clock.
5. **A failure stays.** A failed mark keeps its red key until the task is cleared or tried again.
6. **Reduced motion:** with `prefers-reduced-motion`, every state shows still, and every ending still fires its `end` event.

### The states (`<RkMark :state>`)

| State | What it looks like | Used for |
|---|---|---|
| `idle` | the logo | at rest |
| `loading` | the arcs circle (one turn every 1.6 s) and stretch; no key | under way, how far unknown: the first load, a button that is working, waiting for a server to join |
| `progress` + `:progress` | it keeps circling at half speed while the arcs fill to the reported value (never quite empty); no key | a task with reported steps: the task ring |
| `waiting` | it slows to a stop, goes grey, and a clock hand ticks (every half second, 12 steps per turn) | a task waiting for an offline server |
| `done` | it slows to rest (750 ms), the arcs burst out to 112 %, a ring goes out, and the key pops in | anything that ended well |
| `unlock` | `done`, then the key turns a quarter turn and back while the ring closes in brass | signing in, and nothing else |
| `failed` | it slows to rest (600 ms), the key appears red and the mark jiggles; it stays red | anything that failed |
| `joined` | two dots fly in and grow into the arcs, then the key lights up | a server that has just joined (once) |
| `online` | the key beats every 2.4 s and a ring goes out | a server that is reporting in |

**Timing.** Landing uses `cubic-bezier(.12,.7,.25,1)`, and the splash uses `cubic-bezier(.3,.7,.3,1)` over 620 ms, with an 820 ms ripple. Smaller movements elsewhere stay quick: dialogs rise in 180 ms, toasts in 160 ms, sheets slide in 200 ms.

## 5. Where each one goes

| Place | What it shows |
|---|---|
| First load (`App.vue`, `index.html`) | The arcs circle while the session is checked (`index.html` draws them before the code arrives), then the mark splashes and the cover fades out. |
| Sign-in (`Login.vue`) | The mark above the form: `loading` while signing in, then `unlock` before the page opens, or `failed` until the next try. |
| A button that is working | `<RkMark class="inline-mark" state="loading" mono decorative />` before the text, with the button disabled and its text saying what is happening ("Updating…"). This replaces every spinner. |
| The task ring (`TaskDock.vue`) | `progress` with the number of tasks in the middle; `waiting` when only offline servers are left; then `done` (and it leaves); or `failed` (and it stays). Rows in the list that are under way show a small `progress` mark. |
| The install command (`Servers.vue`) | "Waiting for hk1 to join…" with `loading`, which turns to `done` when the server joins. |
| Server status (`Servers.vue`, `Overview.vue`) | An online server shows `online` (15 px) in place of the green dot. One seen joining plays `joined` once and gets a toast. |
| Page content loading | **Skeleton rows, not the mark.** Skeletons keep the page's layout in place while the data arrives. |
| The subscription page (friends) | The still mark above the name, with lobby green as its accent. |
| roomkey-agent's local page | The still mark beside the host name, and as the favicon. |
| The terminal (`manager.sh`) | The box-character mark beside the ROOMKEY lettering, in jade and brass (truecolor or 256 colours, plain green and yellow otherwise). |

## 6. Building with it

```html
<!-- in a button whose action is running (AGENTS.md: runAction, isRunning) -->
<button class="btn" :disabled="isRunning(key)"><RkMark v-if="isRunning(key)" class="inline-mark" state="loading" mono decorative />{{ t('保存') }}</button>

<!-- a task with reported progress, ending in the splash -->
<RkMark :state="ended ? (ok ? 'done' : 'failed') : 'progress'" :progress="reported" @end="onEnd" />
```

- **Size it with CSS:** `.inline-mark` 16 px, `.status-mark` 15 px, the login mark 40 px, the boot mark 56 px, the task button 42 px.
- **`decorative`** when nearby text already says what's happening. Otherwise the mark labels itself ("Loading", "Done"…), and in `progress` it's a progressbar with its value.
- **`@end`** fires when an ending (`done`, `unlock`, `failed`, `joined`) has played out. Go to the next page from there, not on a timer.
- **Don't add** a spinner, a progress bar, or keyframes of your own for something under way. If the mark can't say it, change the mark and this guide.

## 7. Words

Pages are written in Chinese with `t('…')`, and every text needs its English in `locales/en.ts` (AGENTS.md § Texts).

- **Say what is happening, then what happened:** "Updating…", then "Updated to 0.15.0".
- **Name the thing:** "hk1 joined", not "Success".
- **Say what to do next** when something fails.

## Before you finish

- [ ] No spinner, progress bar or animation of your own: use `RkMark` (`mark.test.ts` fails on a `.spinner`).
- [ ] No key while something is under way, and the key appears when it ends.
- [ ] Progress comes from a reported value. Waiting shows as waiting.
- [ ] Only tokens from `style.css`, checked in light and dark mode.
- [ ] Checked with reduced motion: everything still makes sense when it's still.
- [ ] Every new text has its English.
