"""Stand-in for the Telegram API. Writes its port to <folder>/port and each request to <folder>/requests."""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs

folder = sys.argv[1]
refused_once = set()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        form = parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
        text = form["text"][0]
        code = 200
        if text.startswith("busy") and text not in refused_once:
            refused_once.add(text)
            code = 429
        if text.startswith("bad"):
            code = 400
        with open(f"{folder}/requests", "a") as log:
            log.write(json.dumps({"code": code, "path": self.path, **{k: v[0] for k, v in form.items()}}) + "\n")
        body = json.dumps({"ok": code == 200, "description": "Bad Request: chat not found"}).encode()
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
