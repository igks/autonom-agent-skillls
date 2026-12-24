---
name: notifier
description: Send Telegram notifications from any local process via the machine-wide notifier service (HTTP at 127.0.0.1:8765/notify or the `notify` CLI client).
---

# Notifier Skill

A machine-wide Telegram notifier service running on this host. Any local app or process can send notifications to a Telegram chat.

## How to Use

### Option 1: HTTP POST to the service (recommended for apps)

Endpoint: `POST http://127.0.0.1:8765/notify`
Content-Type: `application/json`
Body: `{"text": "message", "chat_id": "optional_override", "parse_mode": "Markdown|HTML"}`

Example (curl):
```bash
curl -X POST http://127.0.0.1:8765/notify \
  -H "Content-Type: application/json" \
  -d '{"text":"deploy finished","chat_id":"-5299447427"}'
```

GET also supported: `GET http://127.0.0.1:8765/notify?text=hello`

### Option 2: `notify` CLI client (bash)

Installed at `~/.local/bin/notify`. Load `.env` first so token/chat_id are in the shell environment:

```bash
set -a; . /home/igks/apps/notifier/.env; set +a
notify "deploy finished"           # uses default chat_id from .env
notify "custom target" "-5299447427"  # override chat_id
notify "bold text" "" "Markdown"    # message, chat_id (default), parse_mode
```

The client tries the local HTTP service first, then falls back to calling the Telegram Bot API directly if the service is unreachable.

### Option 3: systemd service management

```bash
systemctl --user status notifier      # check health
systemctl --user restart notifier     # restart after .env changes
systemctl --user logs -u notifier     # view journald logs
tail -f /home/igks/apps/notifier/notifier.log  # file log
```

## Key Facts

- **Bind address**: `127.0.0.1` only (localhost, not exposed externally)
- **Port**: `8765`
- **Service**: `notifier.service` (user systemd, enabled + running)
- **Config**: `/home/igks/apps/notifier/.env` (TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID, etc.)
- **Client**: `~/.local/bin/notify`
- **Logs**: `/home/igks/apps/notifier/notifier.log` + journald

## Notes for Agents

- Always load `.env` (`set -a; . /home/igks/apps/notifier/.env; set +a`) before invoking `notify` directly, since the bash client reads `TELEGRAM_BOT_TOKEN`/`TELEGRAM_CHAT_ID` from the environment, not from `.env` automatically.
- The HTTP service reads `.env` at startup; restart the systemd service after editing `.env`.
- Auth: none on the HTTP endpoint (localhost-bound only). Secrets live in `.env` (mode 600).
- Text-only notifications (no photos/files in v1).
