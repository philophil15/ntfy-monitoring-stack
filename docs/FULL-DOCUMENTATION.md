# ntfy Monitoring Stack — Self-Hosted Server Alerting

Ein komplettes, self-hosted Monitoring- und Alerting-System für Linux-Server mit Docker.
Keine Cloud-Abhängigkeit, keine monatlichen Kosten, DSGVO-konform.

---

## Was ist das?

Ein sofort deploybares Alerting-System das einen Linux-Server vollständig überwacht und Push-Notifications auf iOS/Android/Desktop sendet. Basiert auf [ntfy](https://ntfy.sh) (Open Source, self-hosted) + eigenen Bash-Scripts.

**36 Integrationen out-of-the-box:**

| Kategorie | Alerts |
|-----------|--------|
| **Server** | CPU/Load, RAM/Swap, Disk, OOM-Killer |
| **Docker** | Container Crash, OOM, Restart-Loop, neue Container |
| **Security** | SSH-Login (Whitelist), authorized_keys Watch, fail2ban Spike |
| **Web** | nginx 5xx Spike, Rate-Limit-Violations, Port-Audit |
| **Backup** | Erfolg/Fehler, Restore-Drill, Staleness-Check |
| **TLS** | Zertifikat-Ablauf <14 Tage |
| **DNS** | Record-Drift-Detection |
| **Domain** | Ablauf-Warnung <30 Tage |
| **APT** | Security-Updates installiert, Reboot nötig |
| **systemd** | Unit-Failure Hooks |
| **Certbot** | Renewal Erfolg/Fehler |
| **Analytics** | Besucher-Digest, Lead-Detection, Traffic-Spike, Referrer-Alert |
| **Business** | Kontaktformular-Push, Conversion-Funnel, Kimai-Stunden |
| **Operations** | Dead Man's Switch, Feierabend-Summary, Wochenend-Modus |
| **Infra** | Docker Image Updates, Lighthouse Score, Cron-Failure-Wrapper |

---

## Quick Start (5 Minuten)

### Voraussetzungen

- Linux-Server (Ubuntu 22.04+ / Debian 12+)
- Docker + Docker Compose installiert
- Root-Zugang
- Eine Domain (z.B. `ntfy.example.com`) mit DNS A-Record auf den Server
- nginx als Reverse Proxy (oder Traefik/Caddy)

### 1. Setup-Wizard starten

```bash
curl -fsSL https://raw.githubusercontent.com/YOUR_ORG/ntfy-monitoring-stack/main/setup.sh | bash
```

Oder manuell:

```bash
git clone https://github.com/YOUR_ORG/ntfy-monitoring-stack.git /opt/monitoring-stack
cd /opt/monitoring-stack
./setup.sh
```

### 2. Was der Wizard macht

```
╔══════════════════════════════════════════════╗
║     ntfy Monitoring Stack — Setup Wizard     ║
╚══════════════════════════════════════════════╝

Schritt 1/6: Domain
  → ntfy.example.com

Schritt 2/6: ntfy Container starten
  → docker compose up -d
  → TLS via Certbot

Schritt 3/6: User anlegen
  → Admin-User (du)
  → Bot-User (server-alerts, write-only)
  → Optional: weitere User (Team-Mitglieder)

Schritt 4/6: Alert-Level wählen
  → [A] Minimal   (Server-Health + Backup only)
  → [B] Standard  (+ Security + Docker + Web)
  → [C] Vollständig (+ Analytics + Business + Operations)

Schritt 5/6: Credentials konfigurieren
  → /etc/ntfy.env generieren
  → Cron-Jobs registrieren

Schritt 6/6: Test-Notification
  → Push auf dein Phone → fertig!
```

### 3. Phone-App einrichten

1. **ntfy App** installieren: [iOS](https://apps.apple.com/us/app/ntfy/id1625396347) / [Android](https://play.google.com/store/apps/details?id=io.heckel.ntfy)
2. Settings → Default Server → `https://ntfy.example.com`
3. Login mit deinem Admin-User
4. Subscribe: `server-critical`, `server-warning`, `server-info`
5. `server-critical` → Sound + DnD-Override einschalten

---

## Architektur

```
┌─────────────────────────────────────────────┐
│                    Phone                     │
│  ntfy App (iOS/Android)                     │
│  Topics: critical / warning / info          │
└──────────────────┬──────────────────────────┘
                   │ Push (via upstream ntfy.sh
                   │       für iOS/Android)
┌──────────────────▼──────────────────────────┐
│              ntfy Server                     │
│  Docker Container (binwiederhier/ntfy)       │
│  Port 127.0.0.1:8090 → nginx TLS            │
│  Auth: deny-all + User-ACLs                 │
│  upstream-base-url: https://ntfy.sh          │
│  Fallback: public ntfy.sh Topic              │
└──────────────────▲──────────────────────────┘
                   │ curl -u bot:pw -d "msg"
┌──────────────────┴──────────────────────────┐
│           Alert Scripts (Bash)               │
│  /opt/alerts/lib/notify.sh (shared lib)      │
│  /opt/alerts/*.sh (29 Scripts)               │
│  /etc/cron.d/host-alerts (26 Cron-Jobs)      │
│  /var/lib/host-alerts/ (State-Files)         │
│  /etc/ntfy.env (Bot-Credentials)             │
└─────────────────────────────────────────────┘
```

---

## Docker Compose

```yaml
# /opt/ntfy/docker-compose.yml
services:
  ntfy:
    image: binwiederhier/ntfy:v2.21.0
    container_name: ntfy
    command: serve
    restart: unless-stopped
    environment:
      - TZ=Europe/Berlin
    volumes:
      - ./etc/server.yml:/etc/ntfy/server.yml:ro
      - ./cache:/var/lib/ntfy
    ports:
      - "127.0.0.1:8090:80"
    healthcheck:
      test: ["CMD-SHELL", "wget -q --tries=1 -O- http://localhost/v1/health || exit 1"]
      interval: 60s
      timeout: 10s
      retries: 3
```

### server.yml

```yaml
# /opt/ntfy/etc/server.yml
base-url: "https://ntfy.example.com"
listen-http: ":80"
behind-proxy: true

cache-file: "/var/lib/ntfy/cache.db"
cache-duration: "24h"
auth-file: "/var/lib/ntfy/user.db"
auth-default-access: "deny-all"

# KRITISCH für iOS/Android Background-Push:
upstream-base-url: "https://ntfy.sh"

attachment-cache-dir: "/var/lib/ntfy/attachments"
attachment-total-size-limit: "500M"

enable-signup: false
enable-login: true
```

### nginx vhost

```nginx
server {
    server_name ntfy.example.com;

    client_max_body_size 16M;
    proxy_buffering off;
    proxy_request_buffering off;

    location / {
        proxy_pass http://127.0.0.1:8090;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_connect_timeout 3m;
        proxy_send_timeout 3m;
        proxy_read_timeout 3m;
    }

    # TLS via certbot --nginx
}
```

---

## Alert-Scripts

### Shared Library: `/opt/alerts/lib/notify.sh`

```bash
#!/usr/bin/env bash
# Source this in every alert script:
#   source /opt/alerts/lib/notify.sh
#   notify <critical|warning|info> <title> <message> [tags]

notify() {
  local priority="$1" title="$2" message="$3" tags="${4:-}"
  [[ -f /etc/ntfy.env ]] || return 1

  local NTFY_URL NTFY_USER NTFY_PASSWORD
  local NTFY_TOPIC_CRITICAL NTFY_TOPIC_WARNING NTFY_TOPIC_INFO
  local NTFY_FALLBACK_URL NTFY_FALLBACK_TOPIC
  set -a; source /etc/ntfy.env; set +a

  local topic prio_num
  case "$priority" in
    critical) topic="$NTFY_TOPIC_CRITICAL"; prio_num=5 ;;
    warning)  topic="$NTFY_TOPIC_WARNING";  prio_num=4 ;;
    info)     topic="$NTFY_TOPIC_INFO";     prio_num=2 ;;
    *)        return 1 ;;
  esac

  # Primary: self-hosted ntfy
  if curl -sf --max-time 10 \
      -u "$NTFY_USER:$NTFY_PASSWORD" \
      -H "Title: $title" -H "Priority: $prio_num" -H "Tags: $tags" \
      -d "$message" "$NTFY_URL/$topic" > /dev/null; then
    return 0
  fi

  # Fallback: public ntfy.sh
  if [[ -n "${NTFY_FALLBACK_URL:-}" && -n "${NTFY_FALLBACK_TOPIC:-}" ]]; then
    curl -sf --max-time 10 \
      -H "Title: [BACKUP] $title" -H "Priority: $prio_num" \
      -d "[FALLBACK] $message" \
      "$NTFY_FALLBACK_URL/$NTFY_FALLBACK_TOPIC" > /dev/null || return 1
  fi
}
```

### `/etc/ntfy.env` Template

```bash
NTFY_URL=https://ntfy.example.com
NTFY_USER=server-bot
NTFY_PASSWORD=GENERATED_PASSWORD

NTFY_TOPIC_CRITICAL=server-critical
NTFY_TOPIC_WARNING=server-warning
NTFY_TOPIC_INFO=server-info

# Fallback wenn self-hosted down
NTFY_FALLBACK_URL=https://ntfy.sh
NTFY_FALLBACK_TOPIC=RANDOM_OBSCURE_TOPIC
```

---

## Alert-Level

### A) Minimal (5 Scripts)

Für Server die einfach laufen sollen:

| Script | Schedule | Prüft |
|--------|----------|-------|
| `resource-monitor.sh` | 2 min | Load, Swap, OOM-Killer |
| `disk-monitor.sh` | 10 min | Disk >80%/>92% |
| `event-monitor.sh` | 1 min | Container Crash/OOM/Restart |
| `backup-notify` | nach Backup | Erfolg/Fehler |
| `daily-health.sh` | 09:00 | Tages-Zusammenfassung |

### B) Standard (15 Scripts)

Minimal + Security + Web:

| Script | Schedule | Prüft |
|--------|----------|-------|
| `ssh-login-notify.sh` | PAM Hook | SSH-Login (Whitelist) |
| `ssh-daily-digest.sh` | 22:00 | Login-Zusammenfassung |
| `authkeys-watch.sh` | stündlich | authorized_keys Änderung |
| `f2b-spike-monitor.sh` | 5 min | fail2ban >50 Bans/h |
| `nginx-error-monitor.sh` | 5 min | 5xx Spike |
| `dns-watch.sh` | 09:10 | DNS-Record Drift |
| `port-audit.sh` | 09:05 | 0.0.0.0 Port-Bindings |
| `certbot-notify` | Post-Hook | TLS Renewal |
| `apt-post-hook.sh` | Post-Upgrade | APT Updates |
| `systemd-notify.sh` | OnFailure | Unit Crashes |

### C) Vollständig (29 Scripts)

Standard + Analytics + Business + Operations:

| Script | Schedule | Prüft |
|--------|----------|-------|
| `umami-daily.sh` | 21:00 | Besucher gestern |
| `umami-alerts.sh` | 15 min | Null-Traffic, Leads, Spikes |
| `umami-referrer.sh` | 30 min | Neue Traffic-Quellen |
| `first-visitor.sh` | 15 min (6-10h) | Erster Besucher |
| `conversion-funnel.sh` | So 17:00 | Leistung→Kontakt Funnel |
| `weekly-digest.sh` | So 18:00 | Wochen-Zusammenfassung |
| `kimai-weekly.sh` | Fr 18:00 | Arbeitsstunden |
| `feierabend-summary.sh` | 18:00 | Positives Tages-Feedback |
| `dead-man-switch.sh` | 10:00 | Prüft ob Crons liefen |
| `weekend-mode.sh` | Fr/Mo | Wochenend-Ruhe |
| `image-update-check.sh` | Mo 03:00 | Docker Image Updates |
| `lighthouse-monthly.sh` | 1. Monat | Performance-Tracking |
| `restore-drill.sh` | 1. Monat | Backup-Restore-Test |
| `domain-expiry.sh` | Mi 10:00 | Domain-Ablauf |
| `cron-wrapper.sh` | on-demand | Wraps beliebige Crons |

---

## Setup-Wizard Script

```bash
#!/usr/bin/env bash
#
# setup.sh — Interaktiver Setup-Wizard für den ntfy Monitoring Stack
#
# Usage: ./setup.sh
#        curl -fsSL https://example.com/setup.sh | bash
#
set -euo pipefail

echo "╔══════════════════════════════════════════════╗"
echo "║     ntfy Monitoring Stack — Setup Wizard     ║"
echo "╚══════════════════════════════════════════════╝"
echo

# --- Schritt 1: Domain ---
echo "Schritt 1/6: Domain"
read -p "  ntfy Domain (z.B. ntfy.example.com): " NTFY_DOMAIN
echo

# --- Schritt 2: ntfy Container starten ---
echo "Schritt 2/6: ntfy Container"
mkdir -p /opt/ntfy/etc /opt/ntfy/cache

cat > /opt/ntfy/etc/server.yml <<YAML
base-url: "https://${NTFY_DOMAIN}"
listen-http: ":80"
behind-proxy: true
cache-file: "/var/lib/ntfy/cache.db"
cache-duration: "24h"
auth-file: "/var/lib/ntfy/user.db"
auth-default-access: "deny-all"
upstream-base-url: "https://ntfy.sh"
enable-signup: false
enable-login: true
YAML

cat > /opt/ntfy/docker-compose.yml <<COMPOSE
services:
  ntfy:
    image: binwiederhier/ntfy:v2.21.0
    container_name: ntfy
    command: serve
    restart: unless-stopped
    environment:
      - TZ=$(timedatectl show -p Timezone --value 2>/dev/null || echo UTC)
    volumes:
      - ./etc/server.yml:/etc/ntfy/server.yml:ro
      - ./cache:/var/lib/ntfy
    ports:
      - "127.0.0.1:8090:80"
    healthcheck:
      test: ["CMD-SHELL", "wget -q --tries=1 -O- http://localhost/v1/health || exit 1"]
      interval: 60s
      timeout: 10s
      retries: 3
COMPOSE

cd /opt/ntfy && docker compose up -d
echo "  ✅ ntfy Container läuft"
echo

# --- Schritt 3: User anlegen ---
echo "Schritt 3/6: User anlegen"
read -p "  Admin-Username: " ADMIN_USER
read -sp "  Admin-Passwort: " ADMIN_PW
echo
docker exec -i ntfy ntfy user add --role=admin "$ADMIN_USER" <<< "$ADMIN_PW
$ADMIN_PW"

BOT_PW=$(openssl rand -base64 24 | tr -d '/+=')
docker exec -i ntfy ntfy user add server-bot <<< "$BOT_PW
$BOT_PW"
docker exec ntfy ntfy access server-bot 'server-*' write-only
echo "  ✅ Admin ($ADMIN_USER) + Bot (server-bot) erstellt"
echo

# --- Schritt 4: Alert-Level ---
echo "Schritt 4/6: Alert-Level"
echo "  [A] Minimal   (Server-Health + Backup)"
echo "  [B] Standard  (+ Security + Docker + Web)"
echo "  [C] Vollständig (+ Analytics + Business)"
read -p "  Wähle [A/B/C]: " LEVEL
LEVEL=${LEVEL^^}
echo

# --- Schritt 5: Credentials ---
echo "Schritt 5/6: Credentials konfigurieren"

FALLBACK_TOPIC="alert-$(openssl rand -hex 12)"

cat > /etc/ntfy.env <<ENV
NTFY_URL=https://${NTFY_DOMAIN}
NTFY_USER=server-bot
NTFY_PASSWORD=${BOT_PW}
NTFY_TOPIC_CRITICAL=server-critical
NTFY_TOPIC_WARNING=server-warning
NTFY_TOPIC_INFO=server-info
NTFY_FALLBACK_URL=https://ntfy.sh
NTFY_FALLBACK_TOPIC=${FALLBACK_TOPIC}
ENV
chmod 600 /etc/ntfy.env
echo "  ✅ /etc/ntfy.env erstellt"

# Install alert scripts based on level
mkdir -p /opt/alerts/lib /var/lib/host-alerts
cp alerts/lib/notify.sh /opt/alerts/lib/
chmod +x /opt/alerts/lib/notify.sh

case "$LEVEL" in
  A) scripts=(resource-monitor disk-monitor event-monitor daily-health) ;;
  B) scripts=(resource-monitor disk-monitor event-monitor daily-health
              ssh-login-notify ssh-daily-digest authkeys-watch
              f2b-spike-monitor nginx-error-monitor dns-watch
              port-audit apt-post-hook systemd-notify) ;;
  C) scripts=(resource-monitor disk-monitor event-monitor daily-health
              ssh-login-notify ssh-daily-digest authkeys-watch
              f2b-spike-monitor nginx-error-monitor dns-watch
              port-audit apt-post-hook systemd-notify
              umami-daily umami-alerts umami-referrer first-visitor
              conversion-funnel weekly-digest kimai-weekly
              feierabend-summary dead-man-switch weekend-mode
              image-update-check lighthouse-monthly restore-drill
              domain-expiry cron-wrapper) ;;
esac

for s in "${scripts[@]}"; do
  cp "alerts/${s}.sh" /opt/alerts/
  chmod +x "/opt/alerts/${s}.sh"
done

cp "cron/host-alerts-${LEVEL,,}" /etc/cron.d/host-alerts
echo "  ✅ ${#scripts[@]} Alert-Scripts installiert (Level $LEVEL)"
echo

# --- Schritt 6: Test ---
echo "Schritt 6/6: Test-Notification"
source /opt/alerts/lib/notify.sh
notify info "Setup abgeschlossen" \
  "ntfy Monitoring Stack ist live auf $(hostname)."$'\n'"Level: $LEVEL (${#scripts[@]} Scripts)"$'\n'"Domain: ${NTFY_DOMAIN}" \
  "white_check_mark,rocket"
echo "  ✅ Test-Push gesendet!"
echo
echo "╔══════════════════════════════════════════════╗"
echo "║              Setup abgeschlossen!            ║"
echo "╠══════════════════════════════════════════════╣"
echo "║  ntfy:     https://${NTFY_DOMAIN}"
echo "║  Admin:    ${ADMIN_USER}"
echo "║  Bot:      server-bot"
echo "║  Level:    ${LEVEL} (${#scripts[@]} Scripts)"
echo "║  Fallback: ntfy.sh/${FALLBACK_TOPIC}"
echo "║                                              ║"
echo "║  Nächster Schritt:                           ║"
echo "║  → ntfy App auf Phone installieren           ║"
echo "║  → Server: https://${NTFY_DOMAIN}            ║"
echo "║  → Topics: server-critical/warning/info      ║"
echo "╚══════════════════════════════════════════════╝"
echo
echo "WICHTIG: Speichere diese Credentials im Passwort-Manager:"
echo "  Admin-PW:    (das was du eingegeben hast)"
echo "  Bot-PW:      ${BOT_PW}"
echo "  Fallback:    ${FALLBACK_TOPIC}"
```

---

## Produkt-Roadmap

### v1.0 (aktuell)
- 29 Bash-Scripts, Cron-basiert
- ntfy als Push-Backend
- 3 Alert-Level (Minimal/Standard/Vollständig)
- Setup-Wizard CLI

### v1.1 (geplant)
- Web-Dashboard für Alert-Konfiguration
- Slack/Discord/Teams Webhook als Alternative zu ntfy
- Grafana-Integration (Alerts → ntfy)
- Prometheus AlertManager Bridge

### v2.0 (Vision)
- Helm Chart für Kubernetes
- Multi-Server-Support (Fleet Monitoring)
- Custom Alert Builder (YAML-basiert, kein Bash)
- SaaS-Option (hosted ntfy + Alert-Scripts)

---

## Lizenz

MIT — frei nutzbar für kommerzielle und private Zwecke.

---

## Credits

Entwickelt von Testzimmer GbR, Hamburg.
Basiert auf [ntfy](https://ntfy.sh) von Philipp C. Heckel.
