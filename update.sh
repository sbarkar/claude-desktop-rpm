#!/bin/bash
# Check Anthropic's apt repository for a new Claude Desktop and, if there is
# one, repackage it as a signed RPM in the local zypper repository.
# Run by the systemd user timer; safe to run by hand.
#
# Usage: update.sh [--force]    --force rebuilds even if the version is published
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
STATE=${CLAUDE_RPM_STATE:-${XDG_DATA_HOME:-$HOME/.local/share}/claude-desktop-rpm}
REPO=$STATE/repo
SIGNHOME=$STATE/signing-gnupg
SIGN_UID="claude-desktop-rpm local repo"
IMAGE=localhost/claude-desktop-rpm-builder
KEEP=3

export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
export DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}

log() { echo "[$(date -Is)] $*"; }
notify() { # urgency(0-2) summary body
  gdbus call --session --dest org.freedesktop.Notifications \
    --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.Notify \
    "Claude Desktop RPM" 0 claude-desktop "$2" "$3" '[]' "{'urgency': <byte $1>}" 0 \
    >/dev/null 2>&1 || true
}
in_builder() { # run a command in the Tumbleweed builder, repo mounted at /src
  podman run --rm --network=none -v "$SRC":/src:ro,Z "$@"
}

mkdir -p "$REPO"
exec 9>"$STATE/lock"
flock -n 9 || { log "another run is active"; exit 0; }

# Safety net for an upstream bug that can wipe the MCP config: keep the last
# 10 distinct valid versions.
backup_config() {
  local cfg=$HOME/.config/Claude/claude_desktop_config.json dir=$STATE/config-backups last
  [ -s "$cfg" ] && python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$cfg" 2>/dev/null || return 0
  mkdir -p "$dir"
  # Backups are named by timestamp, so name order is age order.
  last=$(find "$dir" -name '*.json' | sort | tail -1)
  if [ -z "$last" ] || ! cmp -s "$cfg" "$last"; then
    cp "$cfg" "$dir/$(date +%Y%m%dT%H%M%S).json"
    find "$dir" -name '*.json' | sort | head -n -10 | xargs -r rm -f
  fi
}

ensure_builder() { # (re)build when missing, older than a week, or Containerfile changed
  local want have created
  want=$(sha256sum "$SRC/container/Containerfile" | cut -c1-16)
  have=$(podman image inspect -f '{{index .Labels "containerfile"}}' "$IMAGE" 2>/dev/null || true)
  created=$(podman image inspect -f '{{.Created.Unix}}' "$IMAGE" 2>/dev/null || echo 0)
  if [ "$have" != "$want" ] || [ $(( $(date +%s) - created )) -gt 604800 ]; then
    log "building builder image"
    podman build -q --pull=always --label containerfile="$want" -t "$IMAGE" "$SRC/container" >/dev/null
  fi
}

ensure_signing_key() {
  [ -d "$SIGNHOME" ] && return 0
  log "creating local signing key"
  mkdir -m700 "$SIGNHOME"
  GNUPGHOME=$SIGNHOME gpg -q --batch --pinentry-mode loopback --passphrase '' \
    --quick-gen-key "$SIGN_UID" rsa4096 sign never
}

publish() { # sign the RPM, regenerate and sign repo metadata
  local rpm=$1
  rpmsign --addsign --define "_gpg_path $SIGNHOME" --define "_gpg_name $SIGN_UID" "$rpm" >/dev/null
  install -m0644 "$rpm" "$REPO/"
  find "$REPO" -maxdepth 1 -name 'claude-desktop-*.x86_64.rpm' | sort -V | head -n -"$KEEP" | xargs -r rm -f
  podman run --rm --network=none -v "$REPO":/repo:Z "$IMAGE" createrepo_c -q --update /repo >/dev/null
  GNUPGHOME=$SIGNHOME gpg -q --batch --yes --armor --export "$SIGN_UID" > "$REPO/RPM-GPG-KEY-claude-desktop-rpm"
  cp "$REPO/RPM-GPG-KEY-claude-desktop-rpm" "$REPO/repodata/repomd.xml.key"
  GNUPGHOME=$SIGNHOME gpg -q --batch --yes --armor --detach-sign -u "$SIGN_UID" \
    -o "$REPO/repodata/repomd.xml.asc" "$REPO/repodata/repomd.xml"
}

backup_config

TMP=$(mktemp -d)
on_exit() {
  local rc=$?
  rm -rf "$TMP"
  if [ "$rc" -ne 0 ]; then
    log "FAILED (exit $rc)"
    notify 2 "Claude Desktop update failed" "journalctl --user -u claude-desktop-rpm"
  fi
}
trap on_exit EXIT

version=$("$SRC/scripts/fetch-official-deb.sh" --version-only "$TMP")
release=$(sed -n 's/^Release: *//p' "$SRC/packaging/claude-desktop.spec")
rpm_name=claude-desktop-$version-$release.x86_64.rpm
if [ -f "$REPO/$rpm_name" ] && [ "${1:-}" != --force ]; then
  log "up to date ($version-$release)"
  exit 0
fi
log "building $version-$release"

"$SRC/scripts/fetch-official-deb.sh" "$TMP/in" >/dev/null
version=$(cat "$TMP/in/VERSION")  # re-read: upstream may have moved on meanwhile
rpm_name=claude-desktop-$version-$release.x86_64.rpm
ensure_builder
mkdir "$TMP/out"
in_builder -v "$TMP/in":/in:ro,Z -v "$TMP/out":/out:Z "$IMAGE" \
  /src/scripts/build-rpm.sh /in/claude-desktop.deb "$version" /out
in_builder -v "$TMP/in":/in:ro,Z -v "$TMP/out":/out:ro,Z "$IMAGE" \
  /src/scripts/verify-payload.sh /in/claude-desktop.deb "/out/$rpm_name"

ensure_signing_key
publish "$TMP/out/$rpm_name"
log "published $version-$release"
notify 1 "Claude Desktop $version is ready" "Install with: sudo zypper up claude-desktop"
