#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/install_linux_desktop_files.sh <bundle directory> <version> [date]

Writes the desktop entry, the AppStream metainfo and the icon of the
application into share/ of a Linux bundle, where the Flatpak, the Snap and
the Debian package take them from. The metainfo names <version>, released on
[date] (YYYY-MM-DD, the date of the last commit by default).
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
bundle=$1
version=${2#v}
version=${version%%+*}
date=${3:-$(git -C "$root" log -1 --format=%cs)}
id=org.openvideoenhancer.OpenVideoEnhancer
packaging="$root/linux/packaging"

[[ -x "$bundle/open_video_enhancer" ]] || fail "$bundle is not a Linux bundle"
[[ "$date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || fail "the date must be on the YYYY-MM-DD format, not $date"

share="$bundle/share"
rm -rf "$share"
install -Dm644 "$packaging/$id.desktop" "$share/applications/$id.desktop"
install -Dm644 "$root/media/icon.png" "$share/icons/hicolor/512x512/apps/$id.png"
mkdir -p "$share/metainfo"
release="<release version=\"$version\" date=\"$date\"/>"
sed "s|<!-- RELEASES -->|$release|" "$packaging/$id.metainfo.xml" >"$share/metainfo/$id.metainfo.xml"
grep -q "$release" "$share/metainfo/$id.metainfo.xml" || fail "could not add the release to the metainfo"
echo "Installed the desktop files for $version into $share"
