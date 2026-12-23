#!/usr/bin/env bash
# Builds the web app for release and checks its download size against the
# budget in tool/check_bundle.dart. CI and `make bundle` both use this script.
#
# Usage (from anywhere): frontend/tool/bundle.sh
# Set the toolchain with FLUTTER=... / DART=... (e.g. FLUTTER="fvm flutter").
set -euo pipefail

read -r -a flutter <<<"${FLUTTER:-flutter}"
read -r -a dart <<<"${DART:-dart}"

cd "$(dirname "$0")/.."

# Budget categories build their icon from a stored code, which icon tree
# shaking refuses to compile.
"${flutter[@]}" build web --release --no-tree-shake-icons --output=build/bundle \
  --dart-define=API_BASE_URL=https://api.example.com/api/v1
"${dart[@]}" run tool/check_bundle.dart build/bundle
