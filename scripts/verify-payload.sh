#!/bin/bash
# Assert that every file in the official .deb is in the RPM, byte for byte.
# The RPM may add files (firmware links, files Anthropic's postinst writes),
# but must not change or drop anything Anthropic ships.
#
# Usage: verify-payload.sh <deb> <rpm>
set -euo pipefail

deb=$(realpath "$1") rpm=$(realpath "$2")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/deb" "$work/rpm"

(cd "$work" && ar x "$deb" && tar -xf data.tar.* -C deb)
(cd "$work/rpm" && rpm2cpio "$rpm" | cpio -idm --quiet --no-absolute-filenames)

checked=0 bad=0
while IFS= read -r -d '' f; do
  rel=${f#"$work/deb/"}
  case "$rel" in usr/share/lintian/*) continue ;; esac  # Debian-only metadata
  if [ -L "$f" ]; then
    [ "$(readlink "$f")" = "$(readlink "$work/rpm/$rel" 2>/dev/null)" ] \
      || { echo "symlink differs: /$rel"; bad=$((bad+1)); }
  elif ! cmp -s "$f" "$work/rpm/$rel"; then
    echo "differs or missing: /$rel"; bad=$((bad+1))
  fi
  checked=$((checked+1))
done < <(find "$work/deb" \( -type f -o -type l \) -print0)

if [ "$bad" -ne 0 ]; then
  echo "verify-payload: $bad of $checked files differ from the official .deb" >&2
  exit 1
fi
echo "verify-payload: $checked files identical to the official .deb"
