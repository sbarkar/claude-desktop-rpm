#!/bin/bash
# Build the RPM from a verified official .deb. Runs on openSUSE Tumbleweed
# (the builder container, or CI) so auto-generated dependencies use
# Tumbleweed package names.
#
# Usage: build-rpm.sh <deb> <version> <outdir>
set -euo pipefail

deb=$(realpath "$1") version=$2 out=$(realpath "$3")
spec=$(cd "$(dirname "$0")/../packaging" && pwd)/claude-desktop.spec

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

ar x "$deb"
mkdir payload
tar -xf data.tar.* -C payload

rpmbuild -bb "$spec" \
  --define "_topdir $work/rpmbuild" \
  --define "upstream_version $version" \
  --define "payload $work/payload" \
  --quiet

install -m0644 "$work"/rpmbuild/RPMS/x86_64/claude-desktop-"$version"-*.x86_64.rpm "$out"/
