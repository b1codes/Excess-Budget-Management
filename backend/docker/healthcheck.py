"""Container health check: the API answers on this container's own port."""

import http.client
import os
import sys

# Django rejects hosts that aren't in DJANGO_ALLOWED_HOSTS, and in production
# localhost usually isn't, so ask for one that is.
host = os.environ.get("DJANGO_ALLOWED_HOSTS", "").split(",")[0].strip().lstrip(".")
if host in ("", "*"):
    host = "localhost"

connection = http.client.HTTPConnection("127.0.0.1", 8000, timeout=4)
# X-Forwarded-Proto: what the TLS-terminating proxy in front of the API sends.
connection.request("GET", "/api/v1/health", headers={"Host": host, "X-Forwarded-Proto": "https"})
status = connection.getresponse().status
if status != 200:
    sys.exit(f"/api/v1/health answered {status}")
