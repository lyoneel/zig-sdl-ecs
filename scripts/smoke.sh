#!/usr/bin/env bash
# Headless scripted run: the simulated contacts must reach the world, and the
# dependency's component-registration noise must stay below the app log level.
# Only counters fed by pushed events are asserted; keys and other count ambient
# desktop input under evdev.
set -euo pipefail

cd "$(dirname "$0")/.."
ZIG="${ZIG:-zig}"
count="${1:-5}"
driver="${DRIVER:-offscreen}"

"$ZIG" build -fsys=sdl

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
zig-out/bin/sdl3-ecs --simulate "$count" --driver "$driver" --exit-after 0.3 --log \
    >"$out/stdout" 2>"$out/stderr" || true

summary="$(tail -n 1 "$out/stdout")"
if [[ -z "$summary" ]]; then
    echo "no summary line from sdl3-ecs" >&2
    exit 1
fi
echo "summary: $summary"

status=0
for want in "down=$count" "peak=$count" "total=$count" "simulated=$count"; do
    if [[ "$summary" != *"$want"* ]]; then
        echo "missing: $want" >&2
        status=1
    fi
done

if grep -q "debug(ecs)" "$out/stderr"; then
    echo "ecs registration noise reached stderr, so the log scope gate is off" >&2
    status=1
fi

exit "$status"
