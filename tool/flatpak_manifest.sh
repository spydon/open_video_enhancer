#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/flatpak_manifest.sh <output directory> <Linux archive>
       tool/flatpak_manifest.sh <output directory> <Linux archive> <download URL>

Writes the Flatpak manifest of the application, and the flathub.json that keeps
Flathub to x86_64, into the output directory, with the Linux archive of a
release as the source. Without a download URL the manifest takes the archive
from where it is, to build a Flatpak locally. With one it downloads the
archive from the URL and checks it against the checksum of the given archive,
as Flathub needs it.
USAGE
}

fail() {
  echo "error: $*" >&2
  exit 1
}

if [[ $# -lt 2 || $# -gt 3 ]]; then
  usage >&2
  exit 1
fi

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
id=org.openvideoenhancer.OpenVideoEnhancer
output=$1
archive=$2
url=${3:-}

[[ -f "$archive" ]] || fail "$archive does not exist"
mkdir -p "$output"

if [[ -n "$url" ]]; then
  sha256=$(sha256sum "$archive" | cut -d ' ' -f 1)
  source="url: $url"$'\n'"        sha256: $sha256"
else
  source="path: $(cd "$(dirname "$archive")" && pwd -P)/$(basename "$archive")"
fi

manifest="$output/$id.yml"
template="$root/linux/packaging/flatpak/$id.yml"
while IFS= read -r line; do
  if [[ "$line" == *'# SOURCE' ]]; then
    echo "${line%%#*}$source"
  else
    echo "$line"
  fi
done <"$template" >"$manifest"
grep -q '^        \(url\|path\): ' "$manifest" || fail "could not fill in the source of $manifest"

echo '{"only-arches": ["x86_64"]}' >"$output/flathub.json"
echo "Wrote $manifest"
