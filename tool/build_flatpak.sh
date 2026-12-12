#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/build_flatpak.sh <manifest.yml> <bundle.flatpak>

Builds the Flatpak from a manifest written by tool/flatpak_manifest.sh and
exports it as a single-file bundle. The runtime and the SDK are installed for
the user from Flathub, so the build needs flatpak and flatpak-builder but no
preinstalled runtime.
USAGE
}

fail() {
  echo "error: $*" >&2
  exit 1
}

if [[ $# -ne 2 ]]; then
  usage >&2
  exit 1
fi

manifest=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
bundle=$2
id=org.openvideoenhancer.OpenVideoEnhancer
flathub=https://dl.flathub.org/repo/flathub.flatpakrepo

[[ -f "$manifest" ]] || fail "$manifest does not exist"
[[ "$bundle" == *.flatpak ]] || fail "the bundle name must end with .flatpak"
command -v flatpak >/dev/null || fail "flatpak is missing"
command -v flatpak-builder >/dev/null || fail "flatpak-builder is missing"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

flatpak remote-add --user --if-not-exists flathub "$flathub"
flatpak-builder --user --install-deps-from=flathub --disable-rofiles-fuse --force-clean \
  --default-branch=master --state-dir="$work/state" --repo="$work/repo" "$work/build" "$manifest"
mkdir -p "$(dirname "$bundle")"
flatpak build-bundle --runtime-repo="$flathub" "$work/repo" "$bundle" "$id" master
echo "Built $bundle"
