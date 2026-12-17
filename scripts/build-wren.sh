#!/usr/bin/env bash
# Builds cache/wren/wrenrun: the Wren VM (pinned release) + scripts/wren/host.c.
# Needs a C compiler and curl. WREN_SRC=<dir> uses an existing Wren 0.4.0 checkout.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/cache/wren"
version=0.4.0
sha=23c0ddeb6c67a4ed9285bded49f7c91714922c2e7bb88f42428386bf1cf7b339
mkdir -p "$out"

src="${WREN_SRC:-}"
if [ -z "$src" ]; then
  tgz="$out/wren-$version.tar.gz"
  curl -fsSL --retry 3 "https://github.com/wren-lang/wren/archive/refs/tags/$version.tar.gz" -o "$tgz"
  if command -v sha256sum >/dev/null; then got="$(sha256sum "$tgz" | cut -d' ' -f1)"
  else got="$(shasum -a 256 "$tgz" | cut -d' ' -f1)"; fi
  [ "$got" = "$sha" ] || { echo "::error::wren $version: checksum mismatch ($got)" >&2; exit 1; }
  tar -C "$out" -xzf "$tgz"
  src="$out/wren-$version"
fi

"${CC:-cc}" -O2 -w -DWREN_OPT_META=0 -DWREN_OPT_RANDOM=0 \
  -I"$src/src/include" -I"$src/src/vm" -I"$src/src/optional" \
  "$src"/src/vm/*.c "$root/scripts/wren/host.c" -lm -o "$out/wrenrun.tmp"
mv "$out/wrenrun.tmp" "$out/wrenrun"
echo "built $out/wrenrun (Wren $version)"
