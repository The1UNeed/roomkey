# roomkey

A self-hosted panel for sharing a few proxy servers with friends and family: one key per person. The panel runs on your own Cloudflare account (Workers + D1); each server runs roomkey and connects out to it. Each user has a subscription link, a traffic limit, an expiry date and the nodes they may use, and the panel shows how much each of them used, day by day. Servers report in by themselves; the panel never carries proxy traffic.

The panel speaks Chinese and English (the language switch is in the top bar; it starts in the browser's language).

## Setup

One command, on your computer or a Linux server (it installs what it needs: git, curl, Node.js 22):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/The1UNeed/roomkey/main/setup.sh)
```

It asks what you want:

1. **A new panel.** It signs you in to Cloudflare, asks for your two addresses, makes an admin username and a strong password for you (or takes yours), deploys the panel, and gives you the install command for your first server. It can install that server right there, too.
2. **Connect this server to a panel you already have** (`--join`). It signs in to your panel, adds this server and installs it.

Every question shows a suggestion in [brackets]: press Enter to take it. The panel can keep itself and every server up to date: in Settings → Update, pick an update window and turn on automatic updates. A server must be **freshly installed**: roomkey refuses one that already runs other proxies or nginx, and changes nothing there. From a checkout, `./setup.sh` does the same. Details: [docs/DEPLOY.md](docs/DEPLOY.md).

### Servers installed before the rename

Servers set up while the server side was still called PSM (`/opt/psm`, `psm`, `psm-agent`) move to roomkey's names by themselves: press **Upgrade** for the server on the panel's Servers page. The first roomkey code that runs there moves directories, units, configs and firewall rules to the new names and keeps every user, node and traffic count (`stack/lib/legacy.sh`). Don't run the install command again on such a server.

## Layout

| Folder | What it is |
|---|---|
| `panel/` | The panel on Cloudflare Workers + D1: users, servers, nodes, per-user subscriptions and traffic. |
| `stack/` | roomkey on each server: installs and runs the proxy cores (Xray / sing-box / mihomo), and `roomkey-agent`, which talks to the panel. The command on a server is `roomkey`. |
| `docs/` | Deployment notes and the plan the build followed. |

roomkey started from other open-source projects and is its own program now; [NOTICE](NOTICE) names them all, with their licenses.

## Checks

```bash
cd panel && npm ci && npm run typecheck && npm test && npm run build && npm run e2e
cd stack && bash scripts/ci.sh                      # ShellCheck, i18n, shell tests (Debian)
cd stack/agent && go vet ./... && go test ./...
stack/tests/integration/legacy-move.sh <ref>        # a real PSM-era install, moved (Docker, systemd)
```

## Rules for this project

- The panel never carries proxy traffic. It only serves the admin page, subscriptions and the node API.
- REALITY's fallback (`dest` / `target`) points at the node's own site by default. Borrowing another site (www.samsung.com, say) is an explicit per-node choice: you tick that you accept the risk, the target is one domain on port 443 that is also the node's SNI, and a target on a shared CDN (Cloudflare, for example) gets a fallback speed limit and a warning. Every other off-server fallback is still refused when the core starts.
- Don't put "vpn" in hostnames. Use names like `sub.example.com` and `n1.example.com`.

## Security

To report a vulnerability, see [SECURITY.md](SECURITY.md). Please don't open a public issue for it.

## License

roomkey is licensed under the [GNU AGPL-3.0](LICENSE). [NOTICE](NOTICE) credits the projects it is built on. Under the AGPL, anyone who runs a changed roomkey for other people (for example, friends fetching subscriptions) must offer them that version's source; the footer of every panel page links to it.
