# Security

## Reporting a vulnerability

Please report security problems privately, through GitHub's **Report a vulnerability** button on this repository's Security tab (private vulnerability reporting). Don't open a public issue or pull request for them.

Say what you found, how to reproduce it, and what an attacker could do with it. You'll get an answer within a week. Once a fix is released, the advisory is published with credit to you, unless you'd rather not be named.

## Supported versions

Only the latest release gets fixes. Panels with automatic updates on install it during their update window; servers follow the panel.

## What matters most

- The panel's admin API and sign-in (`panel/worker/src/auth.ts`, `panel/worker/src/index.ts`).
- The endpoints servers and clients reach without an admin session: `/sub/…`, `/api/agent/…`.
- roomkey-agent and the `roomkey` command on servers, which run as root (`stack/agent/`, `stack/lib/`).
- Anything that lets a server become an open proxy or relay (`stack/lib/coreperm.sh`).
- The release workflows (`.github/workflows/`): a release reaches every panel with automatic updates on.
