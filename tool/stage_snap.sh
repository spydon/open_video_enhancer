#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/stage_snap.sh <bundle directory> <project directory> <version>

Lays out a snapcraft project in the project directory from a Linux bundle,
with the bundled tools and the desktop files already in it (see
tool/bundle_tools.sh and tool/install_linux_desktop_files.sh). Build the Snap
with snapcraft pack in the project directory.
USAGE
}

fail() {
  echo "error: $*" >&2
  exit 1
}

if [[ $# -ne 3 ]]; then
  usage >&2
  exit 1
fi

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
bundle=$(cd "$1" && pwd -P)
project=$2
version=${3#v}
id=org.openvideoenhancer.OpenVideoEnhancer

[[ -x "$bundle/open_video_enhancer" ]] || fail "$bundle is not a Linux bundle"
[[ -d "$bundle/helpers" && -d "$bundle/resources" ]] || fail "bundle the tools into $bundle with tool/bundle_tools.sh first"
[[ -f "$bundle/share/applications/$id.desktop" ]] || fail "install the desktop files with tool/install_linux_desktop_files.sh first"
[[ "$version" =~ ^[A-Za-z0-9][A-Za-z0-9.+~-]{0,31}$ ]] || fail "$version is not a valid Snap version"

rm -rf "$project"
mkdir -p "$project/snap" "$project/root/lib"
cp -R "$bundle" "$project/root/lib/open-video-enhancer"
mv "$project/root/lib/open-video-enhancer/share" "$project/root/share"

# Inside a Snap the icon is found by its path, not by its name.
desktop="$project/root/share/applications/$id.desktop"
sed -i "s|^Icon=.*|Icon=\${SNAP}/share/icons/hicolor/512x512/apps/$id.png|" "$desktop"

sed "s|^version: VERSION$|version: '$version'|" "$root/linux/packaging/snap/snapcraft.yaml" >"$project/snap/snapcraft.yaml"
grep -q "^version: '$version'$" "$project/snap/snapcraft.yaml" || fail "could not set the version of the Snap"
echo "Staged the Snap project in $project"
