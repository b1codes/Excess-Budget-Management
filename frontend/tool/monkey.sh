#!/usr/bin/env bash
# Runs the widget-test monkey (test/monkey): once with a fixed seed, or with
# fresh seeds until the time is up. CI, the nightly run and `make monkey` all
# use this script.
#
# Usage (from anywhere): frontend/tool/monkey.sh [extra flutter test args]
#
# Environment:
#   SEED             first seed (default 20260115); later rounds count up from it
#   MONKEY_STEPS     actions per session (default 400; there are 11 sessions)
#   MONKEY_MINUTES   keep starting rounds for this long (default 0: one round)
#   FLUTTER=...      toolchain (e.g. FLUTTER="fvm flutter")
#
# Failing sessions save their action log in frontend/build/monkey/.
set -euo pipefail

read -r -a flutter <<<"${FLUTTER:-flutter}"
seed="${SEED:-20260115}"
steps="${MONKEY_STEPS:-400}"
minutes="${MONKEY_MINUTES:-0}"
for number in "$seed" "$steps" "$minutes"; do
  # At most nine digits: no overflow, and no leading zero, which means octal.
  [[ "$number" =~ ^(0|[1-9][0-9]{0,8})$ ]] ||
    { echo "Not a whole number under a billion: '$number'" >&2; exit 2; }
done

cd "$(dirname "$0")/.."

end=$((SECONDS + minutes * 60))
failed=()
while :; do
  echo "--- SEED=$seed MONKEY_STEPS=$steps"
  "${flutter[@]}" test test/monkey --run-skipped --concurrency=1 \
    --dart-define=SEED="$seed" --dart-define=MONKEY_STEPS="$steps" "$@" ||
    failed+=("$seed")
  ((SECONDS < end)) || break
  seed=$((seed + 1))
done

if ((${#failed[@]})); then
  echo "Failing seeds: ${failed[*]}. Action logs: frontend/build/monkey/" >&2
  exit 1
fi
echo "The monkey found nothing."
