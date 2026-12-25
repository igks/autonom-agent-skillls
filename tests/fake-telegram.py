"""Stand-in for the Telegram API. Writes its port to <folder>/port and each request to <folder>/requests.

getUpdates answers with the lines of <folder>/updates that the bot has not confirmed yet."""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs

folder = sys.argv[1]
refused_once = set()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        form = parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
        if self.path.endswith("/getUpdates"):
            self.updates(int(form["offset"][0]))
            return
        text = form.get("text", [""])[0]
        code = 200
        if text.startswith("busy") and text not in refused_once:
            refused_once.add(text)
            code = 429
        if text.startswith("bad"):
            code = 400
        with open(f"{folder}/requests", "a") as log:
            log.write(json.dumps({"code": code, "path": self.path, **{k: v[0] for k, v in form.items()}}) + "\n")
        self.reply(code, {"ok": code == 200, "result": {}, "description": "Bad Request: chat not found"})

    def updates(self, offset):
        found = []
        if os.path.exists(f"{folder}/updates"):
            with open(f"{folder}/updates") as lines:
                found = [update for update in map(json.loads, lines) if update["update_id"] >= offset]
        if not found:
            time.sleep(0.05)
        code = 502 if os.path.exists(f"{folder}/telegram-down") else 200
        self.reply(code, {"ok": code == 200, "result": found})

    def reply(self, code, answer):
        body = json.dumps(answer).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        if code == 429:
            self.send_header("Retry-After", "1")
        self.end_headers()
        self.wfile.write(body)


server = HTTPServer(("127.0.0.1", 0), Handler)
with open(f"{folder}/port", "w") as port:
    port.write(str(server.server_port))
server.serve_forever()
