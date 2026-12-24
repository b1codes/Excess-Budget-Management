# Renders the Widgetbook goldens on any computer as CI does. Built and run by
# tool/goldens.sh, which passes the Flutter version from .fvmrc.
FROM ubuntu:24.04

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
  && rm -rf /var/lib/apt/lists/*

ARG FLUTTER_VERSION
RUN git clone --quiet --depth 1 --branch "$FLUTTER_VERSION" \
    https://github.com/flutter/flutter.git /opt/flutter \
  && /opt/flutter/bin/flutter config --no-analytics --no-cli-animations >/dev/null \
  && /opt/flutter/bin/flutter precache --universal --no-android --no-ios \
    --no-web --no-linux --no-macos --no-windows --no-fuchsia

ENV PATH="/opt/flutter/bin:$PATH" TZ=UTC
