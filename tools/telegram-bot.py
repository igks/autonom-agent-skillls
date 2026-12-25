"""Telegram side of agent-kit: turns the owner's messages into agent-plan commands.

Started by agent-bot, which checks the settings. The token comes in on file descriptor 3, so it is
not in the environment or the process list. Everything about Git, GitHub and the planner is in agent-plan.
"""
import json
import os
import queue
import re
import secrets
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

HOME = os.environ["AGENT_HOME"]
OWNER_ID = int(os.environ["BOT_OWNER_ID"])
GITHUB_OWNER = os.environ["BOT_GITHUB_OWNER"]
ROOT = os.environ["PROJECTS_ROOT"]
BASE_URL = os.environ["TELEGRAM_BASE_URL"]
STATE = os.path.join(HOME, "state", "bot")
CONFIG_ERROR = 78  # the service does not restart after this

HELP = """/plan <repo> <what you want>: plan in that repo
/plan <what you want>: choose the repo with a button
/new <name> <what you want>: create a new project and plan it
/status: what every repo is doing
/reset <repo>: try again after BLOCKED or PAUSED
/cancel: end the planning chat
/help: this list

Any other text is an answer in the open planning chat. Never send passwords or tokens here."""


def log(text):
    print(text, flush=True)


# ---- Telegram ----------------------------------------------------------------

class Telegram:
    def __init__(self, token):
        self._url = f"{BASE_URL}/bot{token}/"

    def call(self, method, fields, wait=20):
        """Returns the result. Raises ApiError, whose text never holds the address or token."""
        data = urllib.parse.urlencode(fields).encode()
        try:
            with urllib.request.urlopen(self._url + method, data=data, timeout=wait) as reply:
                return json.load(reply)["result"]
        except urllib.error.HTTPError as error:
            try:
                body = json.load(error)
            except ValueError:
                body = {}
            pause = body.get("parameters", {}).get("retry_after") or error.headers.get("Retry-After") or 0
            raise ApiError(error.code, body.get("description", ""), int(pause)) from None
        except (OSError, ValueError, KeyError) as error:
            raise ApiError(0, type(error).__name__) from None

    def send(self, text, buttons=None):
        parts = split_message(text)
        for number, part in enumerate(parts, 1):
            fields = {"chat_id": OWNER_ID, "text": part}
            if buttons and number == len(parts):
                fields["reply_markup"] = json.dumps({"inline_keyboard": [
                    [{"text": label, "callback_data": data}] for label, data in buttons]})
            for attempt in range(5):
                try:
                    self.call("sendMessage", fields)
                    break
                except ApiError as error:
                    log(f"message not sent: {error}")
                    if error.code not in (0, 429) and error.code < 500:
                        return
                    time.sleep(min(error.wait or 2 ** attempt, 60))


class ApiError(Exception):
    def __init__(self, code, reason, wait=0):
        super().__init__(f"{code or 'no answer'} {reason}".strip())
        self.code = code
        self.wait = wait


def split_message(text, limit=4000):
    """Telegram allows 4096 UTF-16 units per message. Splits at line ends where possible."""
    def size(part):
        return len(part.encode("utf-16-le", "surrogatepass")) // 2

    parts, current = [], ""
    for line in text.strip().splitlines(keepends=True):
        while size(line) > limit:
            if current:
                parts.append(current)
                current = ""
            parts.append(line[:limit // 2])
            line = line[limit // 2:]
        if size(current) + size(line) > limit:
            parts.append(current)
            current = ""
        current += line
    parts.append(current)
    return [part for part in parts if part.strip()] or ["(empty)"]


# ---- small files that survive a restart --------------------------------------

def load(name, default):
    try:
        with open(os.path.join(STATE, name), encoding="utf-8") as file:
            return json.load(file)
    except (OSError, ValueError):
        return default


def save(name, value):
    path = os.path.join(STATE, name)
    with open(path + ".new", "w", encoding="utf-8") as file:
        json.dump(value, file)
        file.flush()
        os.fsync(file.fileno())
    os.replace(path + ".new", path)


# ---- agent-plan --------------------------------------------------------------

def run(*command, text=""):
    """Runs a kit command with the owner's text on stdin. Returns (worked, output)."""
    result = subprocess.run([os.path.join(HOME, command[0]), *command[1:]], input=text, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False)
    return result.returncode == 0, result.stdout.strip("\n")


def repos():
    """{name: (state, details)} or an error text."""
    worked, output = run("agent-plan", "repos")
    if not worked:
        return output
    rows = (line.split("\t") for line in output.splitlines() if line.count("\t") == 2)
    return {name: (state, details) for name, state, details in rows}


def record(name, key):
    try:
        with open(os.path.join(HOME, "state", "planning", name, key), encoding="utf-8") as file:
            return file.read().strip()
    except OSError:
        return ""


def open_chat():
    """Name of the repo with a planning chat, or None."""
    folder = os.path.join(HOME, "state", "planning")
    names = sorted(os.listdir(folder)) if os.path.isdir(folder) else []
    return next((name for name in names if record(name, "status") == "CHATTING"), None)


# ---- the bot -----------------------------------------------------------------

class Bot:
    def __init__(self, telegram):
        self.telegram = telegram
        self.jobs = queue.Queue()
        self.lock = threading.Lock()
        self.active = None    # repo the worker is planning for
        self.waiting = []     # messages sent while the planner works
        self.cancelled = False

    def send(self, text, repo=None, buttons=None):
        self.telegram.send(f"[{repo}] {text}" if repo else text, buttons)

    # Planning takes minutes, so it runs here while the main thread keeps listening.
    def work(self):
        while True:
            repo, action, text = self.jobs.get()
            try:
                self.plan(repo, action, text)
            except Exception as error:  # pylint: disable=broad-except
                log(f"error while planning: {type(error).__name__}: {error}")
                self.send("Something went wrong here. See the log of the bot.", repo)
                with self.lock:
                    self.active, self.waiting = None, []

    def plan(self, repo, action, text):
        while True:
            _, output = run("agent-plan", action, repo, text=text)
            still_open = record(repo, "status") == "CHATTING"
            with self.lock:
                cancelled = self.cancelled
                waiting, self.waiting = self.waiting, []
                if cancelled or not waiting or not still_open:
                    self.active = None
            if cancelled:
                return      # cancel sends its own answer
            self.send(output or "No answer.", repo)
            if not waiting:
                return
            if not still_open:
                self.send("Your last message was not used, because the planning chat had already ended.", repo)
                return
            action, text = "say", "\n".join(waiting)
            self.send("Continuing with the message you sent meanwhile…", repo)

    def begin(self, repo, action, text, note):
        with self.lock:
            busy = self.active
            if not busy:
                self.active, self.waiting, self.cancelled = repo, [], False
        if busy:
            self.send(f"I'm still working on {busy}. Wait for the answer, or /cancel.")
            return
        self.send(note, repo)
        self.jobs.put((repo, action, text))

    def chat_blocks(self):
        """Tells the owner if a planning chat is open. Only one is possible."""
        repo = self.active or open_chat()
        if repo:
            self.send("A planning chat is still open. Finish it, or /cancel first.", repo)
        return bool(repo)

    # --- commands

    def on_text(self, text):
        match = re.match(r"/(\w+)(?:@\w+)?(?:\s+|$)(.*)", text, re.DOTALL)
        if not match:
            self.on_answer(text)
            return
        command, rest = match.group(1).lower(), match.group(2).strip()
        handler = {"plan": self.on_plan, "new": self.on_new, "cancel": self.on_cancel, "reset": self.on_reset}.get(command)
        if handler:
            handler(rest)
        elif command == "status":
            threading.Thread(target=self.on_status, daemon=True).start()
        elif command in ("help", "start"):
            self.send(HELP)
        else:
            self.send(f"I don't know /{command}.\n\n{HELP}")

    def on_answer(self, text):
        with self.lock:
            busy = self.active
            if busy:
                self.waiting.append(text)
        if busy:
            self.send("I'm still working. I'll use this message next.", busy)
            return
        repo = open_chat()
        if repo:
            self.begin(repo, "say", text, "Working on it…")
        else:
            self.send(f"No planning chat is open.\n\n{HELP}")

    def on_plan(self, rest):
        if self.chat_blocks():
            return
        known = repos()
        if isinstance(known, str):
            self.send(known)
            return
        first, request = (rest.split(None, 1) + ["", ""])[:2]
        if first in known:
            if request:
                self.start(first, request)
            else:
                self.send(f"What do you want to plan? Send: /plan {first} <what you want>", first)
            return
        if not rest:
            self.send("What do you want to plan? Send: /plan <what you want>")
            return
        idle = [name for name, (state, _) in known.items() if state == "idle"]
        if not idle:
            self.send("No repo is free for planning. See /status, or start a new project with /new.")
            return
        key = secrets.token_hex(4)
        save("pending.json", {"key": key, "kind": "plan", "names": idle, "text": rest})
        self.send("Which repo?", buttons=[(name, f"{key}:{number}") for number, name in enumerate(idle)])

    def start(self, repo, request):
        self.begin(repo, "start", request, "Reading the code. This can take a few minutes…")

    def on_new(self, rest):
        if self.chat_blocks():
            return
        words = rest.split(None, 1)
        if len(words) < 2:
            self.send("Send: /new <name> <what you want>")
            return
        name, request = words
        if not re.fullmatch(r"[a-z][a-z0-9-]{0,62}", name):
            self.send("Use lowercase letters, numbers and '-' for the name, starting with a letter.")
            return
        key = secrets.token_hex(4)
        save("pending.json", {"key": key, "kind": "new", "names": [name], "text": request})
        self.send(f"Create this project?\n\nGitHub: {GITHUB_OWNER}/{name} (private)\nFolder: {os.path.join(ROOT, name)}",
                  buttons=[("Create", f"{key}:0"), ("Cancel", f"{key}:no")])

    def on_button(self, data):
        pending = load("pending.json", {})
        key, _, choice = data.partition(":")
        if not pending or not secrets.compare_digest(key, pending["key"]):
            self.send("That button is no longer valid. Send the command again.")
            return
        save("pending.json", {})      # before acting, so a second press or a restart does nothing
        if choice == "no":
            self.send("Cancelled. Nothing was created.")
            return
        if not choice.isdecimal() or int(choice) >= len(pending["names"]) or self.chat_blocks():
            return
        name = pending["names"][int(choice)]
        if pending["kind"] == "new":
            self.begin(name, "new", pending["text"], "Creating the project…")
        else:
            self.start(name, pending["text"])

    def on_cancel(self, _):
        with self.lock:
            repo = self.active
            starting = repo and not record(repo, "status")
            self.cancelled = bool(repo) and not starting
        if starting:
            self.send("I'm still preparing this. Send /cancel again in a moment.", repo)
            return
        repo = repo or open_chat()
        if not repo:
            self.send("No planning chat is open. To drop a plan that is on GitHub, close its pull request.")
            return
        worked, output = run("agent-plan", "cancel", repo)
        if not worked:
            with self.lock:
                self.cancelled = False
        self.send(output, repo)

    def on_status(self):
        known = repos()
        if isinstance(known, str):
            self.send(known)
            return
        words = {"CHATTING": "planning chat is open", "PR_OPEN": "plan waits for your review", "MERGED": "plan is approved, not started yet",
                 "START": "starts on the next check", "PHASE_CLOSED": "phase waits for your review", "FIXED": "comments handled, waits for your review",
                 "WAITING": "waits for your review", "FAILED": "last run did not finish, tries again", "PAUSED": "paused after failed runs",
                 "BLOCKED": "blocked, needs you"}
        lines = [f"{name}: {words.get(state, state)}" + (f"\n    {details}" if details else "") for name, (state, details) in known.items()]
        self.send("\n".join(lines) or f"No repos of {GITHUB_OWNER} in {ROOT}.")

    def on_reset(self, name):
        known = repos()
        if isinstance(known, str):
            self.send(known)
        elif name not in known:
            self.send("Send: /reset <repo>. See /status for the names.")
        elif known[name][0] not in ("BLOCKED", "PAUSED"):
            self.send("Only a repo that is BLOCKED or PAUSED can be reset.", name)
        else:
            _, output = run("agent-register", "--reset", os.path.join(os.path.realpath(ROOT), name))
            self.send(output, name)

    # --- listening

    def handle(self, update):
        """Only the owner, in the private chat with the bot. Everything else is ignored without an answer."""
        button = update.get("callback_query")
        message = (button or {}).get("message") if button else update.get("message")
        sender = (button or message or {}).get("from", {}).get("id")
        chat = (message or {}).get("chat", {})
        if sender != OWNER_ID or chat.get("id") != OWNER_ID or chat.get("type") != "private":
            return
        if button:
            try:
                self.telegram.call("answerCallbackQuery", {"callback_query_id": button["id"]})
            except ApiError:
                pass          # only stops the button's spinner
            self.on_button(str(button.get("data", "")))
        elif message.get("text", "").strip():
            self.on_text(message["text"].strip())
        else:
            self.send("I can only read text messages.")

    def listen(self):
        threading.Thread(target=self.work, daemon=True).start()
        repo = open_chat()
        if repo and record(repo, "turn"):
            self.send("I was restarted while working on this. Send your last message again.", repo)
        offset, failures = load("offset.json", 0), 0
        log("listening")
        while True:
            try:
                updates = self.telegram.call("getUpdates", {"offset": offset, "timeout": 50,
                                                            "allowed_updates": '["message","callback_query"]'}, wait=70)
                failures = 0
            except ApiError as error:
                if error.code in (401, 404):
                    log("Telegram does not accept the token")
                    sys.exit(CONFIG_ERROR)
                failures += 1
                if failures in (1, 10) or failures % 100 == 0:
                    log(f"can't read messages: {error}")
                time.sleep(error.wait or min(2 ** failures, 60))
                continue
            for update in updates:
                offset = update["update_id"] + 1
                save("offset.json", offset)       # before acting, so a restart never repeats a command
                try:
                    self.handle(update)
                except Exception as error:  # pylint: disable=broad-except
                    log(f"error while handling a message: {type(error).__name__}: {error}")
                    self.send("Something went wrong here. See the log of the bot.")


def main():
    with os.fdopen(3) as pipe:
        token = pipe.read().strip()
    os.umask(0o077)
    os.makedirs(STATE, exist_ok=True)
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    Bot(Telegram(token)).listen()


if __name__ == "__main__":
    main()
