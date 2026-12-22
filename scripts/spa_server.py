#!/usr/bin/env python3
"""Serves a Flutter web build the way CloudFront does (infra/cloudfront.tf):
GET and HEAD only, and index.html with a 200 for any path that isn't a file.

    scripts/spa_server.py frontend/build/web 58212
"""

import sys
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer


class SpaHandler(SimpleHTTPRequestHandler):
    def translate_path(self, path):
        file = Path(super().translate_path(path))
        return str(file if file.is_file() else Path(self.directory) / "index.html")

    def log_message(self, *args):
        pass


class LocalServer(ThreadingHTTPServer):
    # HTTPServer also looks up this machine's name, which can take half a minute.
    server_bind = TCPServer.server_bind


def serve(directory, port: int) -> LocalServer:
    return LocalServer(("127.0.0.1", port), partial(SpaHandler, directory=str(directory)))


if __name__ == "__main__":
    serve(sys.argv[1], int(sys.argv[2])).serve_forever()
