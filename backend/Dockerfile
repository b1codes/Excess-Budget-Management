# Stages: `dev` (docker-compose.yml: dev tools, code bind-mounted at /app) and
# `prod` (the default). scripts/container-smoke.sh tests both.

FROM ghcr.io/astral-sh/uv:0.14.0 AS uv

FROM python:3.12-slim AS base
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
WORKDIR /app

FROM base AS builder
COPY --from=uv /uv /usr/local/bin/uv
# Outside /app, so that mounting the source there in dev doesn't hide it, and
# the container never writes Linux packages into the host's backend/.venv.
ENV UV_PROJECT_ENVIRONMENT=/opt/venv \
    UV_PYTHON_DOWNLOADS=never \
    UV_LINK_MODE=copy \
    UV_COMPILE_BYTECODE=1
COPY pyproject.toml uv.lock ./
# --locked fails the build if uv.lock doesn't match pyproject.toml.
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --locked --no-dev

# Runs as root so that files it creates in the bind mount (makemigrations, for
# example) don't hit permission errors on Linux hosts.
FROM builder AS dev
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --locked
EXPOSE 8000
CMD ["uv", "run", "python", "manage.py", "runserver", "0.0.0.0:8000"]

FROM base AS prod
RUN useradd --system --uid 10001 --create-home app
ENV PATH="/opt/venv/bin:${PATH}"
COPY --from=builder /opt/venv /opt/venv
# Owned by root: the app can read its own code but not change it.
COPY . .
# app, by number so that hosts can tell it isn't root
USER 10001
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --start-interval=2s \
    CMD ["python", "docker/healthcheck.py"]
# No `uv run` here: it would sync the environment again at startup, which needs
# the network and installs the dev dependencies.
CMD ["gunicorn", "config.wsgi:application", "--bind", "0.0.0.0:8000", "--workers", "3"]
