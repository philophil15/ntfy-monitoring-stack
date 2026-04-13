# ntfy-monitoring-stack

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Alerts](https://img.shields.io/badge/alerts-36-blue.svg)](#what-you-get)
[![Scripts](https://img.shields.io/badge/scripts-29-orange.svg)](#alert-levels)
[![Bash](https://img.shields.io/badge/made%20with-bash-1f425f.svg)](https://www.gnu.org/software/bash/)

**Self-hosted server monitoring with push notifications.** No cloud, no subscription, no tracking.

> Know when your server needs you. Sleep when it doesn't.

Deploy 36 alert integrations on any Linux server in 5 minutes. Get push notifications on your phone when something needs attention — and silence when everything is fine.

## What you get

| Category | Alerts |
|----------|--------|
| **Server** | CPU/Load spike, RAM/Swap pressure, OOM killer, Disk space |
| **Docker** | Container crash, OOM kill, restart loop, new container |
| **Security** | SSH login (IP whitelist), authorized_keys changed, fail2ban spike |
| **Web** | nginx 5xx spike, rate limit violations, port audit |
| **Backup** | Success/failure heartbeat, restore drill, staleness check |
| **TLS** | Certificate expiry warning (<14 days) |
| **DNS** | Record drift detection |
| **System** | APT security updates, systemd unit failures, certbot renewal |
| **Analytics** | Visitor count, lead detection, traffic spike, new referrers |
| **Operations** | Dead man's switch, daily summary, weekend quiet mode |

## Quick start

```bash
git clone https://github.com/testzimmer/ntfy-monitoring-stack.git
cd ntfy-monitoring-stack
sudo ./setup.sh
```

The setup wizard walks you through:

1. **Domain** — where your ntfy instance will live
2. **Container** — starts ntfy via Docker Compose
3. **Users** — creates admin + bot accounts
4. **Alert level** — choose what to monitor (see below)
5. **Credentials** — generates `/etc/ntfy.env`
6. **Test** — sends a push to verify it works

Then install the [ntfy app](https://ntfy.sh) on your phone and subscribe to your topics.

## Alert levels

### Minimal (5 scripts)

Server health basics. Good for stable servers that just need a safety net.

- Resource monitor (CPU, RAM, swap, OOM killer) — every 2 min
- Disk space (warning 80%, critical 92%) — every 10 min
- Container events (crash, restart loop) — every 1 min
- Daily health digest — 09:00
- Backup heartbeat

### Standard (15 scripts)

Minimal + security + web monitoring. Good for production servers.

Everything in Minimal, plus:
- SSH login alerts (IP whitelist, daily digest)
- authorized_keys file watch
- fail2ban spike detection (>50 bans/hour)
- nginx 5xx error spike
- DNS record drift detection
- Port binding audit
- TLS certificate expiry
- APT security update notifications
- systemd unit failure hooks

### Full (29 scripts)

Standard + analytics + business intelligence. For when you want complete visibility.

Everything in Standard, plus:
- Umami analytics integration (visitor count, leads, referrers, traffic spikes)
- Conversion funnel tracking
- Docker image update checker
- Monthly Lighthouse performance scan
- Monthly backup restore drill
- Dead man's switch (verifies critical crons ran)
- Daily end-of-day summary
- Weekend quiet mode
- Weekly digest with trends

## Requirements

- Linux server (Ubuntu 22.04+ / Debian 12+)
- Docker + Docker Compose
- Root access
- A domain with DNS pointing to your server
- nginx, Caddy, or Traefik as reverse proxy

## Important: iOS/Android push notifications

Self-hosted ntfy requires `upstream-base-url: "https://ntfy.sh"` in `server.yml` for **background push delivery** on iOS and Android. Without this line:

- Notifications only arrive when the ntfy app is **open in the foreground**
- Background/locked-screen pushes **silently fail**
- No error message — it just doesn't work

The setup wizard configures this automatically. If you edit `server.yml` manually, **do not remove this line**.

After changing `upstream-base-url`, all phones must **delete and re-subscribe** to their topics for the new upstream registration to take effect.

How it works: your self-hosted ntfy sends a lightweight ping to `ntfy.sh`, which triggers Apple APNs / Google FCM to wake up the app. The actual message content stays on your server — `ntfy.sh` only sees a hash, not your data.

## How it works

```
Phone (ntfy app)
  ↑ push notification
ntfy server (Docker, self-hosted)
  ↑ curl POST from alert scripts
29 bash scripts (/opt/alerts/)
  ↑ triggered by cron or system hooks
Your server (the thing being monitored)
```

Every alert script:
1. Checks a specific condition (disk full? container dead? SSL expiring?)
2. Compares against previous state (to avoid repeat alerts)
3. Sends a push via the shared `notify()` function
4. Respects cooldowns (no spam)

The shared library (`/opt/alerts/lib/notify.sh`) handles:
- Three priority levels: `critical` (wakes you up), `warning` (sound), `info` (silent)
- Authentication with your ntfy server
- Automatic fallback to public ntfy.sh if your server is down

## Configuration

All credentials live in `/etc/ntfy.env` (chmod 600):

```bash
NTFY_URL=https://ntfy.example.com
NTFY_USER=server-bot
NTFY_PASSWORD=your-bot-password

NTFY_TOPIC_CRITICAL=server-critical
NTFY_TOPIC_WARNING=server-warning
NTFY_TOPIC_INFO=server-info

# Optional: fallback to public ntfy.sh when self-hosted is down
NTFY_FALLBACK_URL=https://ntfy.sh
NTFY_FALLBACK_TOPIC=your-random-fallback-topic
```

## Phone setup

1. Install **ntfy** app: [iOS](https://apps.apple.com/us/app/ntfy/id1625396347) / [Android](https://play.google.com/store/apps/details?id=io.heckel.ntfy) / [F-Droid](https://f-droid.org/packages/io.heckel.ntfy/)
2. Settings → Default server → `https://ntfy.example.com`
3. Add your user credentials
4. Subscribe to `server-critical`, `server-warning`, `server-info`
5. Set `server-critical` to override Do Not Disturb

## Directory structure

```
/opt/alerts/
├── lib/notify.sh          Shared notification library
├── resource-monitor.sh    CPU/RAM/Swap/OOM (every 2 min)
├── disk-monitor.sh        Disk space (every 10 min)
├── event-monitor.sh       Docker containers (every 1 min)
├── daily-health.sh        Morning digest (09:00)
├── ...                    (29 scripts total)
/etc/ntfy.env              Bot credentials (chmod 600)
/etc/cron.d/host-alerts    All cron schedules
/var/lib/host-alerts/      State files (cooldowns, hashes)
/opt/ntfy/                 ntfy Docker Compose + config
```

## Customization

### Adding your own alerts

```bash
#!/usr/bin/env bash
source /opt/alerts/lib/notify.sh

# Your check logic here
if some_condition; then
  notify warning "Something happened" \
    "Details about what happened" \
    "warning,custom_tag"
fi
```

Add to `/etc/cron.d/host-alerts`:
```
*/5 * * * * root /opt/alerts/my-check.sh >> /var/log/host-alerts.log 2>&1
```

### SSH login whitelist

Known IPs that don't trigger alerts, one per line:

```bash
# /etc/ssh-ip-whitelist
203.0.113.10
198.51.100.20
```

Unknown IPs get an immediate warning push. All logins appear in the 22:00 daily digest.

## Security

**Always review `setup.sh` before running it as root.** This applies to any software you install from the internet.

- All credentials stored in `/etc/ntfy.env` (root-only, chmod 600)
- ntfy runs with `auth-default-access: deny-all` — no anonymous access
- Bot user has write-only access to alert topics
- State files contain no secrets (only hashes, timestamps, counters)
- Atomic state file writes prevent corruption
- Scripts use `set -euo pipefail` and `flock` where needed
- Fallback to public ntfy.sh sends operational data (container names, IPs) — accept this risk or disable fallback

## FAQ

**Will this work with an existing ntfy instance?**
Yes. Skip the Docker setup, just install the scripts and point `/etc/ntfy.env` at your ntfy server.

**Can I use this without Docker?**
The alert scripts work on any Linux server. Only ntfy itself needs Docker (or you can install it natively).

**How much resources does this use?**
Negligible. The scripts are bash + cron, no daemons. ntfy uses ~30 MB RAM.

**Can I use Slack/Discord instead of ntfy?**
Not yet. The `notify()` function could be extended to support webhooks. PRs welcome.

**Does this support multiple servers?**
Each server runs its own scripts. They can all push to the same ntfy instance using different topic prefixes (e.g., `server1-critical`, `server2-critical`).

## Contributing

PRs welcome. Please:
- One script per file
- Source `lib/notify.sh` for notifications
- Use state files in `/var/lib/host-alerts/`
- Include cooldown logic for recurring checks
- Test with `bash -n` before submitting

## License

MIT — free for commercial and personal use.

## Credits

Built by [Testzimmer GbR](https://testzimmer.de), Hamburg.
Powered by [ntfy](https://ntfy.sh) by Philipp C. Heckel.
