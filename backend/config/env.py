"""Typed readers for environment variables. A malformed value stops startup
rather than quietly turning a protection off."""

import os
import re
from typing import NamedTuple

from django.core.exceptions import ImproperlyConfigured

_PERIOD_SECONDS = {"s": 1, "m": 60, "h": 3600, "d": 86400}


class Rate(NamedTuple):
    limit: int
    seconds: int


def env_bool(name: str, default: bool) -> bool:
    raw = os.environ.get(name, "").strip().lower()
    if not raw:
        return default
    if raw in ("true", "1", "yes", "on"):
        return True
    if raw in ("false", "0", "no", "off"):
        return False
    raise ImproperlyConfigured(f"{name} must be true or false, not {raw!r}.")


def env_int(name: str, default: int) -> int:
    raw = os.environ.get(name, "").strip()
    if not raw:
        return default
    if not raw.isdigit():
        raise ImproperlyConfigured(f"{name} must be a whole number, not {raw!r}.")
    return int(raw)


def env_rate(name: str, default: str) -> Rate | None:
    """'20/m' or '20/15m' (20 per 15 minutes; units s, m, h, d). 'off' disables."""
    raw = os.environ.get(name, "").strip().lower() or default
    if raw == "off":
        return None
    match = re.fullmatch(r"([1-9]\d*)/(?:([1-9]\d*))?([smhd])", raw)
    if not match:
        raise ImproperlyConfigured(f"{name} must look like 20/m, 20/15m or off, not {raw!r}.")
    limit, multiple, unit = match.groups()
    return Rate(int(limit), int(multiple or 1) * _PERIOD_SECONDS[unit])
