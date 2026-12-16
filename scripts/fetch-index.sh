#!/usr/bin/env bash
# The library index lives in its own repository (HackerOS-Linux-System/bit.io).
# This puts a copy at index/repository.json (git-ignored) for the builds and checks.
#
#   bash scripts/fetch-index.sh [dest]      an existing file is kept (delete it to refresh)
#   BIT_INDEX_URL=...                       fetch from somewhere else
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dest="${1:-$root/index/repository.json}"
url="${BIT_INDEX_URL:-https://raw.githubusercontent.com/HackerOS-Linux-System/bit.io/main/index/repository.json}"

[ -s "$dest" ] && exit 0

mkdir -p "$(dirname "$dest")"
tmp="$(mktemp "$dest.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 "$url" -o "$tmp" \
  || { echo "::error::cannot download the library index from $url" >&2; exit 1; }
grep -q '"libraries"' "$tmp" || { echo "::error::$url is not a library index" >&2; exit 1; }
chmod 644 "$tmp"
mv "$tmp" "$dest"
echo "fetched library index -> $dest"
