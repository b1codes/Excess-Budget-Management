#!/usr/bin/env bash
# Compares the Widgetbook use cases with their goldens (widgetbook/test/goldens)
# or updates them. macOS draws text differently from Linux, so this always runs
# in the Linux container that tool/goldens.Dockerfile describes, on any host.
#
# Usage (from anywhere): frontend/tool/goldens.sh [--update-goldens] [flutter test args]
#
# Environment:
#   GOLDENS_PLATFORM   linux/amd64 or linux/arm64 (default: the host's own)
#
# Pictures of what failed end up in frontend/widgetbook/build/goldens/.
set -euo pipefail

cd "$(dirname "$0")/.."
version="$(sed -n 's/.*"flutter": *"\([^"]*\)".*/\1/p' .fvmrc)"
[[ -n "$version" ]] || { echo "No Flutter version in .fvmrc" >&2; exit 2; }

platform=()
image="excess-visual-goldens:$version"
if [[ -n "${GOLDENS_PLATFORM:-}" ]]; then
  platform=(--platform "$GOLDENS_PLATFORM")
  image="$image-${GOLDENS_PLATFORM##*/}"
fi

# Slow the first time (a few minutes), then cached.
docker build --quiet ${platform[@]+"${platform[@]}"} -t "$image" \
  --build-arg FLUTTER_VERSION="$version" - <tool/goldens.Dockerfile >/dev/null

rm -rf widgetbook/build/goldens
mkdir -p widgetbook/build/goldens widgetbook/test/goldens

# Works on a copy without pubspec.lock, as CI does: the lock files aren't
# committed, and `pub get` in the container would break the host's setup.
# shellcheck disable=SC2016 # expanded in the container
docker run --rm --init ${platform[@]+"${platform[@]}"} \
  --name "excess-visual-goldens-$$" \
  -v "$PWD:/src:ro" \
  -v "$PWD/widgetbook/test/goldens:/work/widgetbook/test/goldens" \
  -v "$PWD/widgetbook/build/goldens:/work/widgetbook/build/goldens" \
  -v "${image/:/-}-pub-cache:/root/.pub-cache" \
  -e OWNER="$(id -u):$(id -g)" \
  "$image" bash -c '
    set -euo pipefail
    tar -C /src --exclude=.dart_tool --exclude=build --exclude=pubspec.lock \
      --exclude=./widgetbook/test/goldens --exclude=.fvm -cf - . | tar -C /work -xf -
    cd /work/widgetbook
    flutter pub get >/tmp/pub.log 2>&1 || { cat /tmp/pub.log >&2; exit 1; }
    status=0
    flutter test test/goldens_test.dart "$@" || status=$?
    chown -R "$OWNER" test/goldens build/goldens
    exit "$status"
  ' goldens "$@"
