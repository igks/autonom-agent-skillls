---
name: notifier
description: Send the owner a Telegram message from any task or script with the agent-notify command. Use when the user asks to be notified or messaged, or when another skill says to send a notification.
---

# Notifier

```bash
~/agent-kit/tools/agent-notify - <<'MESSAGE'
<project>: deploy finished
Details on the next lines
MESSAGE
```

Start with a short title that names the project. The quoted `'MESSAGE'` keeps backticks, `$` and quotes as plain text. For a short fixed text, `agent-notify "deploy finished"` also works.

Optional arguments are another chat and a format:

```bash
~/agent-kit/tools/agent-notify "deploy finished" "<other-chat-id>"
~/agent-kit/tools/agent-notify "*deploy* finished" "" Markdown
```

| Output | Meaning | What to do |
| --- | --- | --- |
| `sent` | Delivered to Telegram | Nothing |
| `notifications are not set up, message skipped` | The owner has not set up Telegram | Continue; this is not an error |
| An error, exit code 1 | The settings are wrong or Telegram can't be reached | Report the error and continue; don't retry |

## Rules

- The command reads its settings itself. Never read, print or change the token or chat ID in `~/agent-kit/tools/config.local.sh`.
- No secrets or `.env*` values in messages.
- Text only, up to 4000 characters. Longer messages are cut off.
- Use plain text unless formatting matters. Telegram rejects Markdown with an unclosed `_` or `*`, which is common in file and branch names.
