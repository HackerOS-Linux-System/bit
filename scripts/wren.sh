#!/usr/bin/env bash
# Runs a Wren script of this repository, building the runner on first use.
#   bash scripts/wren.sh scripts/build-phone-app.wren check
#   bash scripts/wren.sh --check scripts/*.wren
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
bin="$root/cache/wren/wrenrun"
if [ ! -x "$bin" ] || [ "$root/scripts/wren/host.c" -nt "$bin" ]; then
  bash "$root/scripts/build-wren.sh" >&2
fi
exec "$bin" "$@"
