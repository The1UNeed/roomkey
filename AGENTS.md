# Working on roomkey

Instructions for coding agents (and people). [README.md](README.md) has the layout, the checks to run and the rules for the proxy side. `CLAUDE.md` imports this file, so edit this one.

## Actions: show them, and never start one twice

**Design principle.** Whenever someone starts something in the panel, they can see it is under way, they can't start it again (or start something that conflicts with it) until it ends, and they see how it ended. This applies to **every** action: new buttons, menu items, forms, selects that save when changed, and Enter in a field.

What it looks like is already built, so use it rather than adding another spinner, banner or progress bar. [docs/DESIGN.md](docs/DESIGN.md) is the design guide (the mark, colour, motion, and where each goes):

- **A toast** says what was started, and how it ended when that matters.
- **The task ring** (`TaskDock.vue`) is the small circle in the bottom-right corner. The mark in it circles and fills to the progress of everything under way, and a click opens the list. It is mounted once, in `App.vue`.
- **The control that started it** is disabled, shows the mark circling (`<RkMark class="inline-mark" state="loading" mono decorative />`), and says what is happening when there is room ("Updating…").

### 1. Every request that changes something goes through `runAction()`

`runAction(key, title, run)` is in `panel/web/src/tasks.ts`. While a request with that key is under way, another one does nothing. One that takes over a second appears in the ring.

```ts
async function remove(s: Subscription) {
  if (!(await confirmAction({ … }))) return                       // ask first, outside runAction
  await runAction(`sub:${s.id}`, t('删除 {name}', { name: s.name }), async () => {
    try { await api(`/api/subscriptions/${s.id}`, { method: 'DELETE' }); await load() }
    catch (e) { toast(errorText(e), 'err') }
  })
}
```

```html
<button :disabled="isRunning(`sub:${s.id}`)" @click="remove(s)">
```

- **The key names the thing being changed** (`user:3`, `node:7`, `settings:telegram`), not the button. Two different changes to the same thing then can't cross. Use a separate key only for actions that are safe side by side.
- **Disable every control that uses the key** with `isRunning(key)`. Don't add a local `busy` ref: it is lost when the dialog closes or the page changes.
- Disabling the button is not enough by itself. Enter in a field still calls the handler, and `runAction` is what stops that.

### 2. Work a server does is a task

A task goes on after the request returns, so the rules are stricter:

- **The Worker refuses duplicates.** Disabled buttons don't cover a second tab, a reload or two clicks at once. Queue with `enqueueOnce()` or `taskOnceStmt()` (`panel/worker/src/tasks.ts`), which check in the insert itself. Never check with a `SELECT` and then insert. A node's change or removal is claimed instead, by `UPDATE … WHERE status = <the status that was read>`, and goes out only if that changed a row.
- **When one is already under way**, return it (`already: true`) if the new request wants the same result. If it doesn't (another site to probe, say), answer 409 `busy` with a message that says what to wait for.
- **The newest list or setting wins** for `user.sync` and `traffic.set`. They carry a whole state, not a step, so a newer one is never refused.
- **Every task kind is in `SHOWN` or `BACKGROUND`** in `panel/worker/src/tasks.ts`. Use `SHOWN` if someone starts it or waits for it, and give it a title in `TASK_ZH` (`panel/web/src/tasks.ts`). `BACKGROUND` is only for follow-ups nobody waits for.
- **Disable its controls** with `underWay(kind, serverId, nodeId)`. Reload what the page shows with `watch(tasksEnded, load)`, not a timer.
- **Block conflicts too**, on the page and in the Worker. For example, a server can't be removed while it is updating, because the update could reinstall roomkey-agent.

### 3. Progress is what was reported

- **Never animate progress from a timer.** `taskProgress()` uses only the steps the server has reported, and the panel's update uses its file count.
- **"Done" means the result is there**, not that the server accepted the request. roomkey-agent answers `agent.update` *before* it installs anything, so that task stays `installing` until the new version is reported. A new kind that works this way needs its own step too.
- **A task waiting for an offline server is waiting, not progressing.** It shows a clock and does not move the ring.

### 4. Nothing stays locked for ever

- A step that depends on a later report needs a time limit, and ends with a reason (see `endOverdueUpdates()`).
- A way out, such as Force remove, uses `inProgress()`. It is blocked while the work is going well, and available once the server is offline or 15 minutes have passed.
- After a failure the action can be started again. The failure stays in the ring until it is cleared or retried.

### Exceptions

- **Reading** (`GET`), copying, opening a dialog, and changing the theme or language are not actions.
- **The panel's own update** is many requests, so `runPanelUpdate()` has its own lock and its own line in the list. The Worker runs one step at a time, whoever asks for it. After a reload, its progress is on the Settings page, and its button continues it.
- **User lists for a server that is offline** are not listed, because one can wait there for as long as the server is off. One that a page saw on its way before the server went offline stays, as waiting.
- **Diagnose** stays available while a report is on its way, because it also opens the report. The Worker still queues only one.

### Before you finish

1. `npm test` in `panel/`. `web/src/actions.test.ts` fails for a request that changes something outside `runAction()`, a task kind that is in neither list, and a shown task with no title. Fix the code; don't loosen the test. It can't see a missing `:disabled`, or a plain `enqueue()` where `enqueueOnce()` belongs, so check those yourself.
2. For a new kind of task, add an e2e check to `panel/e2e/e2e.mjs` that sends the request several times at once with `Promise.all` and finds one task.
3. Try it in a browser: double-click, press Enter twice, close and reopen the dialog, reload the page, open a second tab, and take the server offline.

## Design

Follow [docs/DESIGN.md](docs/DESIGN.md). In short:
- Anything under way shows the mark (`components/RkMark.vue`) as arcs only. The key appears only when it has ended.
- Progress fills only to a value that was reported, and waiting shows as waiting.
- Use colours from the tokens in `style.css`, never your own.
- Don't add a spinner or animation of your own: `web/src/mark.test.ts` fails on a `.spinner`.

## Texts

Pages are written in Chinese with `t('…')`. Every text needs its English in `panel/web/src/locales/en.ts` (a test checks). Never name a variable `t` in a template, such as `v-for="t in …"`: it hides `t()`, and any text inside it crashes the page. `npm run typecheck` does not check `.vue` files, so it won't catch this.
