#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/build_appimage.sh <bundle directory> <package.AppImage>

Packages a Linux bundle, with the bundled tools and the desktop files already
in it (see tool/bundle_tools.sh and tool/install_linux_desktop_files.sh), as an
AppImage. The bundle goes into usr/lib/open-video-enhancer of the AppDir and
AppRun starts it, so the AppImage runs both the application and its command
line. appimagetool and the AppImage runtime are downloaded at pinned versions
and checked against their checksums.

Environment:
  OPEN_VIDEO_ENHANCER_TOOLS_CACHE   download cache (default: .tools-cache/)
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

appimagetool_url=https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage
appimagetool_sha256=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
runtime_url=https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
runtime_sha256=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
bundle=$(cd "$1" && pwd -P)
package=$2
cache=${OPEN_VIDEO_ENHANCER_TOOLS_CACHE:-$root/.tools-cache}
id=org.openvideoenhancer.OpenVideoEnhancer

[[ "$package" == *.AppImage ]] || fail "the package name must end with .AppImage"
[[ -x "$bundle/open_video_enhancer" ]] || fail "$bundle is not a Linux bundle"
[[ -d "$bundle/helpers" && -d "$bundle/resources" ]] || fail "bundle the tools into $bundle with tool/bundle_tools.sh first"
[[ -f "$bundle/share/applications/$id.desktop" ]] || fail "install the desktop files with tool/install_linux_desktop_files.sh first"

# Downloads <url> into the cache as <name> unless it is there already, and
# checks it against <sha256>.
fetch() {
  local url=$1 sha256=$2 name=$3
  local file="$cache/$name"
  mkdir -p "$cache"
  if [[ ! -f "$file" ]] || ! echo "$sha256  $file" | sha256sum --check --status; then
    curl --fail --silent --show-error --location --retry 3 --output "$file.partial" "$url"
    echo "$sha256  $file.partial" | sha256sum --check --status || fail "the checksum of $url does not match"
    mv "$file.partial" "$file"
  fi
  printf '%s\n' "$file"
}

appimagetool=$(fetch "$appimagetool_url" "$appimagetool_sha256" appimagetool-1.9.1-x86_64.AppImage)
runtime=$(fetch "$runtime_url" "$runtime_sha256" appimage-runtime-20251108-x86_64)
chmod +x "$appimagetool"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
appdir="$work/AppDir"

mkdir -p "$appdir/usr/lib"
cp -R "$bundle" "$appdir/usr/lib/open-video-enhancer"
mv "$appdir/usr/lib/open-video-enhancer/share" "$appdir/usr/share"
# The AppImage catalog validates the desktop file with the desktop-file-validate
# of the oldest supported Ubuntu LTS, which does not know SingleMainWindow yet.
sed -i '/^SingleMainWindow=/d' "$appdir/usr/share/applications/$id.desktop"
cp "$appdir/usr/share/applications/$id.desktop" "$appdir/$id.desktop"
cp "$appdir/usr/share/icons/hicolor/512x512/apps/$id.png" "$appdir/$id.png"
ln -s "$id.png" "$appdir/.DirIcon"
cat >"$appdir/AppRun" <<'EOF'
#!/bin/sh
here=$(dirname "$(readlink -f "$0")")
exec "$here/usr/lib/open-video-enhancer/open_video_enhancer" "$@"
EOF
chmod 755 "$appdir/AppRun"
chmod -R u+rwX,go+rX,go-w "$appdir"

# The runners have no FUSE, so appimagetool unpacks itself instead of mounting.
# The metainfo is validated on its own before, see the release workflow.
mkdir -p "$(dirname "$package")"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$appimagetool" --no-appstream --runtime-file "$runtime" \
  "$appdir" "$package"
chmod +x "$package"
echo "Built $package"
