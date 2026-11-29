# roomkey on the server

What runs on each VPS: the `roomkey` command (this folder, installed to `/opt/roomkey`), the proxy cores it installs and configures (Xray, sing-box, mihomo, and standalone Snell / Shadowsocks 2022 where asked), and `roomkey-agent` (`agent/`), which connects out to the panel, takes its tasks and reports traffic. Nothing here opens an admin port to the internet.

Servers are installed from the panel: Servers → Add server gives a one-line command to run as root on a fresh VPS. After that the panel does the work; on the server, `roomkey` opens a menu and `roomkey doctor` checks the setup.

## What it guarantees

- **No open relay.** Every core start passes a check (`lib/coreperm.sh`): no listener without accounts, no fallback that leaves the server, no public control API, no proxy that roomkey did not make. REALITY falls back to the node's own site unless a borrowed site was chosen on purpose.
- **Users as the panel says.** `roomkey user import` takes the panel's full list (`lib/users.sh`). Each user has one UUID and one password on every node they get. Xray counts their traffic per user; the per-minute check banks those counts for every user, with or without a quota or an expiry date.
- **Meters that keep counting.** Node traffic is counted by Xray's stats and the firewall (`lib/traffic.sh`); counts survive restarts, node edits and moves.
- **One writer.** User, node and traffic changes take the same lock; restores and upgrades stage their work and never leave a core half-configured.

## Servers from before the rename

An install from when this was called PSM (`/opt/psm`, `psm`, `psm-agent`, `psm-*` units) moves to roomkey's names the first time roomkey's code runs from the old place, which is what the panel's Upgrade does. `lib/legacy.sh` says exactly what moves and what is left alone; `tests/legacy-move.sh` and `tests/integration/legacy-move.sh` cover it.

## Checks

```bash
bash scripts/ci.sh                                   # syntax, ShellCheck, i18n, shell tests
cd agent && go vet ./... && go test ./...
tests/integration/container.sh debian users          # real cores in a systemd container
```

## License

AGPL-3.0 (see `LICENSE`). [NOTICE](../NOTICE) names the projects roomkey is built on, with their licenses.
