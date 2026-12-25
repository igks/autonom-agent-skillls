# agent-kit

Skills and a small cron loop that let a coding agent work through a written plan, one pull request at a time. You stay in control by reviewing and merging.

1. `create-plan` writes a plan with phases and tasks.
2. You put the plan on GitHub: with `agent-plan publish`, or by pushing it and registering the repo.
3. Every 5 minutes the loop checks GitHub. When there is work, it starts the agent.
4. The agent does one phase: tests first, one commit per task, then one pull request.
5. You **merge** to approve and start the next phase, or **comment** to ask for changes.

It works with **Kilo** or **Claude Code**. You only need one of them.

> **Before you start**
>
> - The loop starts the agent with permission checks off, so it runs commands without asking. Use a machine or user account where that is acceptable.
> - Each registered repo needs a folder that **only the loop uses**. Uncommitted work in it is deleted on every run.
> - Protect your main branch on GitHub, so that only you can merge.

## Setup

These steps are for Ubuntu or Debian. Run them as the user that will run the loop, not as root.

### 1. Prerequisites

```bash
sudo apt update
sudo apt install -y git gh jq curl cron python3
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
gh auth login
gh auth setup-git
```

Then add the folders for the kit and your agent to your `PATH`, so you can run their commands by name. This adds to your existing `PATH` and replaces nothing:

```bash
echo 'export PATH="$HOME/agent-kit/tools:$HOME/.npm-global/bin:$HOME/.local/bin:$PATH"' >> ~/.bashrc
export PATH="$HOME/agent-kit/tools:$HOME/.npm-global/bin:$HOME/.local/bin:$PATH"
```

Also install whatever your projects need to run their tests, such as Node.js.

**Check:** you are logged in to GitHub.

```bash
gh auth status
```

### 2. Get the kit

```bash
git clone https://github.com/igks/autonom-coding-agent.git ~/agent-kit
```

Clone it to exactly `~/agent-kit`: cron and the skills look for the scripts there.

**Check:** this prints the path of the script.

```bash
command -v agent-status
```

### 3. Set up your agent

Follow **one** option only: [A for Kilo](#option-a-kilo) or [B for Claude Code](#option-b-claude-code). The `ln` command makes the kit's skills available to the agent. If it says "File exists", move the old file or folder away and run it again.

#### Option A: Kilo

Kilo is installed with npm. If `node -v` does not work yet, install Node.js first:

```bash
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
sudo apt install -y nodejs
```

Install Kilo in your home folder, log in and link the skills:

```bash
mkdir -p ~/.npm-global
npm config set prefix ~/.npm-global
npm install -g @kilocode/cli
kilo auth login
mkdir -p ~/.kilo/skills
ln -sT ~/agent-kit ~/.kilo/skills/agent-kit
```

**Check:** the first command prints `create-plan`, `execute-plan` and `resolve-pr`. The second lists the free models.

```bash
kilo debug skill 2>/dev/null | jq -r '.[].name' | grep -xE 'create-plan|execute-plan|resolve-pr'
kilo models | grep free
```

Continue with step 4.

#### Option B: Claude Code

```bash
curl -fsSL https://claude.ai/install.sh | bash
claude auth login
mkdir -p ~/.claude/skills
ln -sT ~/agent-kit ~/.claude/skills/agent-kit
```

**Check:** you are logged in, and the second command lists `create-plan`, `execute-plan` and `resolve-pr` under Skills.

```bash
claude auth status
claude plugin details agent-kit@skills-dir
```

### 4. Add your settings

```bash
cd ~/agent-kit/tools
cp config.local.example.sh config.local.sh
chmod 600 config.local.sh
nano config.local.sh
```

Set these two. Everything else is optional, and git ignores this file.

| Setting | Value                                            |
| ------- | ------------------------------------------------ |
| `OWNER` | Your GitHub login                                |
| `AGENT` | `kilo` or `claude`, the one you set up in step 3 |

Without a `MODELS` setting, the loop uses these:

| Agent       | Models                                                                                            |
| ----------- | ------------------------------------------------------------------------------------------------- |
| Kilo        | `openrouter/openrouter/free`, then `kilo/kilo-auto/free`. Use only names that `kilo models` lists |
| Claude Code | `sonnet`. Every run counts toward your Claude plan or API costs                                   |

**Check:** this prints an empty table, without errors.

```bash
agent-status
```

### 5. Set up messages (optional)

The kit can send you a Telegram message when a pull request is ready, when your comments are addressed, or when a repo is blocked, paused or complete. Nothing extra needs to be installed. If you skip this step, messages are skipped and everything else works.

1. In Telegram, message `@BotFather`, send `/newbot` and copy the token.
2. Send any message to your new bot.
3. Open `https://api.telegram.org/bot<token>/getUpdates` in a browser and copy the number at `chat` → `id`.
4. Put both in `config.local.sh` as `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID`, without the `#` at the start of the lines.

**Check:** it prints `sent` and the message arrives.

```bash
agent-notify "hello from agent-kit"
```

To plan from Telegram too, see [Plan from Telegram](#plan-from-telegram) after your first plan works.

### 6. Start the loop

```bash
(crontab -l 2>/dev/null; echo '*/5 * * * * $HOME/agent-kit/tools/agent-tick.sh') | crontab -
```

**Check:** the line is there, and cron is running.

```bash
crontab -l
systemctl is-active cron
```

Setup is done. With no repos registered, the loop does nothing.

## Your first plan

Try it on a small test repo first.

1. Clone the repo into a folder only the loop will use:

   ```bash
   git clone https://github.com/<you>/<repo>.git ~/apps/<repo>
   cd ~/apps/<repo>
   ```

2. Start your agent in that folder (`kilo` or `claude`) and describe the work:

   ```
   plan to add rate limiting to the login endpoint
   ```

3. Read `.plan/PLAN_<name>.md` and settle the open decisions. The agent follows this file closely, so this is where your review matters most.

4. Open a pull request with the plan:

   ```bash
   agent-plan publish .plan/PLAN_<name>.md
   ```

   **Merge it** to start phase 1, or **comment** on it to have the plan changed, just like on the pull request of a phase. The loop looks every 5 minutes. You can also edit the plan file on the branch, or close the pull request to drop the plan. Then continue with step 5.

   <details>
   <summary>Or push the plan and register it yourself</summary>

   Use this if the plan is already on the main branch, or if you don't want a pull request for it. Merging your own pull request does not start the plan; only `agent-plan publish` and `agent-register` do.

   ```bash
   git add .plan
   git commit -m "plan: rate limiting"
   git push
   agent-register .plan/PLAN_<name>.md
   ```

   If the branch is protected, get the plan onto it with your own pull request before you register.

   </details>

5. Wait for the next tick, or start one now. It returns when the agent has finished, which can take a long time.

   ```bash
   agent-tick.sh
   ```

6. Review the pull request of the phase:
   - **Merge it** to approve the phase and start the next one.
   - **Comment** to ask for changes, in the conversation, on a line, or in a review. Say which file you mean when you comment in the conversation.
   - Closing it without merging blocks the repo.

After the last phase, the agent opens one more pull request that marks the plan as complete.

## Plan from Telegram

Optional. You describe the work in Telegram, answer a few questions, and get a pull request with the plan. Merging it starts phase 1. Planning in the terminal keeps working.

> **Before you start**
>
> - Whoever controls your Telegram account can start work on this machine. Turn on two-step verification in Telegram.
> - Never send passwords or tokens in the chat.
> - `PROJECTS_ROOT` must hold only folders for the loop, because it deletes uncommitted work in them. Keep your own working copies elsewhere.
> - `PROJECTS_ROOT` limits where the kit looks for and creates projects. It is not a sandbox: the agent that builds still runs without permission checks. The agent that plans can only read the repo and write in `.plan/`.

1. Finish [step 5](#5-set-up-messages-optional) of the setup. `TELEGRAM_CHAT_ID` must be your private chat with the bot, not a group.

2. Add these to `config.local.sh`:

   | Setting         | Value                                                                                      |
   | --------------- | ------------------------------------------------------------------------------------------ |
   | `PROJECTS_ROOT` | The folder with your project folders, e.g. `"$HOME/apps"`                                  |
   | `PLAN_MODEL`    | The model that writes plans. Every phase depends on the plan, so use a good one            |
   | `PLANNER`       | Only if another agent than `AGENT` should plan: `kilo` or `claude`                         |

   For Kilo, `PLAN_MODEL` is a name from `kilo models`, for example `"openrouter/anthropic/claude-sonnet-5.6"`, which uses paid credits. Without it, Kilo uses the first of `MODELS`. Claude Code uses `opus`.

   **Check:** this prints that the settings are fine.

   ```bash
   agent-bot --check
   ```

3. Start the bot, and keep it running after you log out and after a restart:

   ```bash
   mkdir -p ~/.config/systemd/user
   cp ~/agent-kit/tools/telegram-bot.service ~/.config/systemd/user/agent-bot.service
   systemctl --user daemon-reload
   systemctl --user enable --now agent-bot
   sudo loginctl enable-linger "$USER"
   ```

   **Check:** send `/status` to your bot. It answers with your repos.

| Message                         | What it does                                                         |
| ------------------------------- | -------------------------------------------------------------------- |
| `/plan <repo> <what you want>`  | Plan in that repo                                                    |
| `/plan <what you want>`         | The same, and you choose the repo with a button                      |
| `/new <name> <what you want>`   | Create a private GitHub repo and its folder, then plan it            |
| any other text                  | An answer in the open planning chat                                  |
| `/status`                       | Show what every repo is doing                                        |
| `/reset <repo>`                 | Try again after `BLOCKED` or `PAUSED`                                |
| `/cancel`                       | End the planning chat                                                |

One planning chat can be open at a time, and only for a repo without unfinished work. The bot ignores everyone but you.

`/new` asks you to confirm first. Then it protects the main branch if GitHub allows it, so changes need a pull request, also yours. Private repos may need a paid GitHub plan for that; the bot tells you if it did not work. `gh auth status` must list the `repo` scope. Secrets, databases and missing tools such as Node.js are still yours to set up on the machine.

To read the log, run `journalctl --user -u agent-bot -f`. The answers of the planner are in `~/agent-kit/tools/logs`.

While the bot runs, it receives your messages, so the `getUpdates` page from step 5 stays empty. Use a bot token for one machine only.

## Day to day

| Command                                                          | What it does                                    |
| ---------------------------------------------------------------- | ----------------------------------------------- |
| `agent-status`                                                   | Show every repo and what it is waiting for      |
| `agent-plan publish <plan> [folder] [base-branch]`               | Open a pull request with the plan; merging it starts the plan |
| `agent-plan cancel [folder]`                                     | End the planning chat, or forget the plan PR so merging it starts nothing |
| `agent-plan repos`                                               | Show the repos the bot can plan for             |
| `agent-register <plan> [folder] [base-branch]`                   | Add a repo, or give it a new plan               |
| `agent-register --reset [folder]`                                | Start again after `BLOCKED`, `PAUSED` or `DONE` |
| `agent-register --remove [folder]`                               | Stop working on a repo                          |
| `agent-feedback <pr>`                                            | Show the comments the agent has not handled yet |
| `tail -f ~/agent-kit/tools/logs/tick.log`                        | Follow the loop                                 |

| Status         | Meaning                       | What to do                                 |
| -------------- | ----------------------------- | ------------------------------------------ |
| `START`        | Registered, not run yet       | Wait for the next tick                     |
| `PHASE_CLOSED` | A pull request is ready       | Review it                                  |
| `FIXED`        | Your comments were handled    | Review it again                            |
| `WAITING`      | Still waiting for your review | Review it                                  |
| `FAILED`       | The last run did not finish   | Nothing, it tries again                    |
| `PAUSED`       | Several runs failed in a row  | Read the log; it tries again after 6 hours |
| `BLOCKED`      | The agent needs you           | Fix the cause, then use `--reset`          |
| `DONE`         | The plan is complete          | Merge the last pull request                |

While a planning chat or plan PR is open, `agent-status` shows it as `CHATTING` or `PR_OPEN` in a second table, and the loop leaves that repo alone. `MERGED` there means the plan is approved but can't start yet. You get one message with the reason, for example an earlier plan that is still running.

To work on a pull request that is not part of a plan, open the agent in that repo and say `resolve pr 42`.

## Update

```bash
cd ~/agent-kit
git pull
```

If you plan from Telegram, also update and restart the bot:

```bash
cp ~/agent-kit/tools/telegram-bot.service ~/.config/systemd/user/agent-bot.service
systemctl --user daemon-reload
systemctl --user restart agent-bot
```

Scripts and skills update together. Compare `tools/config.local.example.sh` with your `config.local.sh` for new settings.

## Uninstall

```bash
crontab -l | grep -v agent-tick.sh | crontab -
rm ~/.kilo/skills/agent-kit      # Kilo
rm ~/.claude/skills/agent-kit    # Claude Code
```

If you plan from Telegram, also remove the bot:

```bash
systemctl --user disable --now agent-bot
rm ~/.config/systemd/user/agent-bot.service
```

Run only the `rm` line for your agent, and remove `$HOME/agent-kit/tools:` from the `PATH` line in `~/.bashrc`. Your settings, logs and repo list stay in `~/agent-kit/tools` until you delete `~/agent-kit`.

## Changing the kit

Run the tests after every change to `tools/` or this README. They take a few seconds and use stand-ins for GitHub, the agent and Telegram, so they never touch your repos or send messages.

```bash
tests/run.sh
shellcheck -x -P tools:tests tools/*.sh tools/agent-* tests/*.sh
```

`shellcheck` is optional: `sudo apt install shellcheck`.

## Troubleshooting

| Problem                                       | Likely cause                                                                                                                          |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `agent-status: command not found`             | Open a new terminal, or run the `PATH` lines in step 1                                                                                |
| `OWNER is not set` or `AGENT must be ...`     | Step 4 is not done                                                                                                                    |
| Nothing happens                               | See if `agent-status` shows a cooldown, then read `tick.log`. No `tick.log` lines at all: check `crontab -l`                          |
| It works by hand but not from cron            | cron can't find your agent, `node` or `gh`. Run `command -v kilo claude node gh` and add those folders to `PATH` in `config.local.sh` |
| `could not clean or fetch the repo`           | GitHub can't be reached or the login expired. Run `gh auth status`, then `git fetch` in the repo                                      |
| `gh` works by hand, but cron is not logged in | The login is in your desktop keyring. Run `gh auth login --insecure-storage`, which saves it in a file in your home folder            |
| `plan is not on origin/...`                   | Push or merge the plan to the main branch first                                                                                       |
| A merged plan does not start                  | Only plans opened with `agent-plan publish` start by themselves. See if `agent-status` shows `MERGED`, then read `tick.log`            |
| The bot does not answer                       | Run `systemctl --user status agent-bot` and `agent-bot --check`. `409` in the log: the same token is used somewhere else               |
| A message says changes are in `git stash`     | Files other than the plan changed during planning. Look at them with `git stash show -p -u`; remove them with `git stash drop`         |
| Cooldown after every run                      | No model gave a result. Read the newest file in `~/agent-kit/tools/logs`, and check your `MODELS` names                               |
| A comment is ignored                          | Only comments by `OWNER` count, and text on an approval does not                                                                      |
