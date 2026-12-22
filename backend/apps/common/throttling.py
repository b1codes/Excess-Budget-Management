"""Rate limits.

Rates live in settings.THROTTLE_RATES by scope (THROTTLE_* in the environment).
Endpoints opt in with django-ninja's `throttle=`. Limits that need the request
body, which ninja hasn't parsed at that point, call `enforce` from a service.

History is kept in the default cache, which must be shared by every worker for
the limits to mean what they say. Reads and writes aren't atomic, so requests
handled at the same instant may overshoot a limit by up to the number of workers.
"""

import hashlib
import ipaddress
import logging
import math
import threading
import time

from django.conf import settings
from django.core.cache import cache
from ninja.throttling import BaseThrottle

from .exceptions import RateLimitedError

logger = logging.getLogger(__name__)


def client_ip(request) -> str:
    """The caller's address, for use as a rate-limit key.

    X-Forwarded-For is written by the client as well as by proxies, so only the
    entry added by the outermost of our own proxies (NUM_PROXIES) is believed.
    """
    address = request.META.get("REMOTE_ADDR") or ""
    proxies = settings.NUM_PROXIES
    if proxies:
        hops = [h.strip() for h in request.META.get("HTTP_X_FORWARDED_FOR", "").split(",")]
        if len(hops) >= proxies and hops[-proxies]:
            address = hops[-proxies]
    try:
        ip = ipaddress.ip_address(address)
    except ValueError:
        return address
    if ip.version == 6:
        if ip.ipv4_mapped:
            return str(ip.ipv4_mapped)
        # One subscriber gets a whole /64, and could otherwise use a new
        # address for every request.
        return str(ipaddress.ip_network((ip, 64), strict=False))
    return str(ip)


def _key(scope: str, ident: str) -> str:
    # Hashed: idents include email addresses, and arbitrary client input.
    return f"throttle:{scope}:{hashlib.sha256(ident.encode()).hexdigest()}"


def _recent(scope: str, ident: str, now: float) -> list[float]:
    seconds = settings.THROTTLE_RATES[scope].seconds
    return [t for t in cache.get(_key(scope, ident), []) if t > now - seconds]


def seconds_blocked(scope: str, ident: str) -> int | None:
    """How long until `ident` may try again, or None if it may now."""
    rate = settings.THROTTLE_RATES[scope]
    if rate is None:
        return None
    now = time.time()
    recent = _recent(scope, ident, now)
    if len(recent) < rate.limit:
        return None
    return max(1, math.ceil(recent[-rate.limit] + rate.seconds - now))


def record(scope: str, ident: str) -> None:
    rate = settings.THROTTLE_RATES[scope]
    if rate is None:
        return
    now = time.time()
    history = [*_recent(scope, ident, now), now][-rate.limit :]
    cache.set(_key(scope, ident), history, rate.seconds)


def refuse_if_blocked(scope: str, ident: str) -> None:
    wait = seconds_blocked(scope, ident)
    if wait is not None:
        logger.warning("Rate limit reached: %s", scope)
        raise RateLimitedError(wait)


def enforce(scope: str, ident: str) -> None:
    """Count this attempt, or refuse it if there have been too many."""
    refuse_if_blocked(scope, ident)
    record(scope, ident)


class Throttle(BaseThrottle):
    """Limits an endpoint per user when it's authenticated, else per IP."""

    def __init__(self, scope: str):
        self.scope = scope
        # ninja shares one instance between threads and asks for the wait in a
        # second call.
        self._local = threading.local()

    def allow_request(self, request) -> bool:
        user = getattr(request, "auth", None)
        ident = f"user:{user.pk}" if user else f"ip:{client_ip(request)}"
        self._local.wait = seconds_blocked(self.scope, ident)
        if self._local.wait is not None:
            logger.warning("Rate limit reached: %s by %s", self.scope, ident)
            return False
        record(self.scope, ident)
        return True

    def wait(self) -> float | None:
        return self._local.wait
