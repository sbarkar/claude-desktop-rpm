#!/bin/bash
# Fetch the newest official claude-desktop .deb from Anthropic's apt repository
# and verify the whole chain of trust:
#   pinned key fingerprint -> signed Release (not expired) -> Packages hash -> .deb hash
#
# Usage: fetch-official-deb.sh [--version-only] <outdir>
#   Writes <outdir>/claude-desktop.deb and <outdir>/VERSION.
#   With --version-only, verifies the metadata and prints the version only.
set -euo pipefail

APT_BASE=${APT_BASE:-https://downloads.claude.ai/claude-desktop/apt/stable}
ARCH=amd64
# Published in https://code.claude.com/docs/en/desktop-linux
ANTHROPIC_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE

version_only=false
if [ "${1:-}" = --version-only ]; then version_only=true; shift; fi
out=${1:?usage: fetch-official-deb.sh [--version-only] <outdir>}
here=$(cd "$(dirname "$0")" && pwd)
keyfile=$here/../keys/anthropic-claude-desktop.asc

die() { echo "fetch-official-deb: $*" >&2; exit 1; }

mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME=$work/gnupg
mkdir -m700 "$GNUPGHOME"

gpg -q --import "$keyfile"
grep -q "^fpr:::::::::$ANTHROPIC_FPR:" <<<"$(gpg --with-colons --fingerprint)" \
  || die "bundled key does not have the pinned fingerprint"

curl -fsSo "$work/Release"     "$APT_BASE/dists/stable/Release"
curl -fsSo "$work/Release.gpg" "$APT_BASE/dists/stable/Release.gpg"
status=$(gpg --status-fd 1 --verify "$work/Release.gpg" "$work/Release" 2>/dev/null || true)
grep -q "^\[GNUPG:\] VALIDSIG $ANTHROPIC_FPR " <<<"$status" \
  || die "Release is not signed by $ANTHROPIC_FPR"

valid_until=$(sed -n 's/^Valid-Until: //p' "$work/Release")
if [ -n "$valid_until" ] && [ "$(date -d "$valid_until" +%s)" -le "$(date +%s)" ]; then
  die "Release expired at $valid_until (possible replay)"
fi

index=main/binary-$ARCH/Packages
index_sha=$(awk -v f="$index" '/^SHA256:/{s=1;next} /^[^ ]/{s=0} s&&$3==f{print $1}' "$work/Release")
[ -n "$index_sha" ] || die "$index not listed in Release"
curl -fsSo "$work/Packages" "$APT_BASE/dists/stable/$index"
echo "$index_sha  $work/Packages" | sha256sum -c --quiet || die "Packages hash mismatch"

version=$(awk '/^Package: /{p=($2=="claude-desktop")} p&&/^Version: /{print $2}' "$work/Packages" \
  | sort -V | tail -1)
[ -n "$version" ] || die "no claude-desktop package in the index"

if $version_only; then echo "$version"; exit 0; fi

stanza=$(awk -v v="$version" 'BEGIN{RS=""} /^Package: claude-desktop\n/ && index($0, "\nVersion: " v "\n")' "$work/Packages")
deb_path=$(sed -n 's/^Filename: //p' <<<"$stanza")
deb_sha=$(sed -n 's/^SHA256: //p' <<<"$stanza")
[ -n "$deb_path" ] && [ -n "$deb_sha" ] || die "incomplete index entry for $version"

curl -fsSo "$out/claude-desktop.deb" "$APT_BASE/$deb_path"
echo "$deb_sha  $out/claude-desktop.deb" | sha256sum -c --quiet || die ".deb hash mismatch"
echo "$version" > "$out/VERSION"
echo "$version"
