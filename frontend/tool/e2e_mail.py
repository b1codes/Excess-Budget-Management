"""The E2E suite's mailbox: lets a journey in the browser read emails.

Usage: e2e_mail.py <port> <backend log> <web app origin>

The API prints its emails to its log. GET /latest-link?to=<address> answers with
the link in the newest one to that address, or 404.
"""

import re
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

port, log, origin = int(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]


class Mailbox(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/":
            return self.reply(200, "ready")
        to = parse_qs(url.query).get("to", [""])[0]
        emails = log.read_text(errors="replace").split(f"\nTo: {to}\n")
        link = re.search(r"^https?://\S+$", emails[-1], re.M) if to and emails[1:] else None
        self.reply(200, link[0]) if link else self.reply(404, "no email")

    def reply(self, status, text):
        self.send_response(status)
        self.send_header("Access-Control-Allow-Origin", origin)
        self.send_header("Content-Type", "text/plain")
        self.end_headers()
        self.wfile.write(text.encode())


ThreadingHTTPServer(("127.0.0.1", port), Mailbox).serve_forever()
