#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/build_deb.sh <bundle directory> <package.deb> <version>

Packages a Linux bundle, with the bundled tools and the desktop files already
in it (see tool/bundle_tools.sh and tool/install_linux_desktop_files.sh), as a
Debian package. The application is installed into /opt/open-video-enhancer and
started with open-video-enhancer.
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

bundle=$(cd "$1" && pwd -P)
package=$2
version=${3#v}
id=org.openvideoenhancer.OpenVideoEnhancer

[[ "$package" == *.deb ]] || fail "the package name must end with .deb"
[[ -x "$bundle/open_video_enhancer" ]] || fail "$bundle is not a Linux bundle"
[[ -d "$bundle/helpers" && -d "$bundle/resources" ]] || fail "bundle the tools into $bundle with tool/bundle_tools.sh first"
[[ -f "$bundle/share/applications/$id.desktop" ]] || fail "install the desktop files with tool/install_linux_desktop_files.sh first"
command -v dpkg-deb >/dev/null || fail "dpkg-deb is missing"

# A hyphen starts the Debian revision and sorts a prerelease after the release,
# a tilde sorts it before.
upstream=${version%%+*}
build=${version#"$upstream"}
debian_version="${upstream//-/\~}${build}-1"

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

mkdir -p "$root/opt" "$root/usr/bin" "$root/DEBIAN"
cp -R "$bundle" "$root/opt/open-video-enhancer"
mv "$root/opt/open-video-enhancer/share" "$root/usr/share"
ln -s /opt/open-video-enhancer/open_video_enhancer "$root/usr/bin/open-video-enhancer"
chmod -R u+rwX,go+rX,go-w "$root"

installed_size=$(du -sk --exclude=DEBIAN "$root" | cut -f 1)
cat >"$root/DEBIAN/control" <<EOF
Package: open-video-enhancer
Version: $debian_version
Architecture: amd64
Maintainer: Lukas Klingsbo <spydon@users.noreply.github.com>
Installed-Size: $installed_size
Depends: libc6 (>= 2.35), libgtk-3-0t64 | libgtk-3-0, libvulkan1, libgomp1, libegl1, libgles2
Section: video
Priority: optional
Homepage: https://openvideoenhancer.org
Description: Enhance old film, VHS and DV movies
 Open Video Enhancer cleans up the picture and the sound of any video without
 removing the look of the medium it was recorded on. It steadies shaking,
 removes noise, flicker, dust and color casts, and takes hum and hiss out of
 the sound and evens out its loudness.
EOF

mkdir -p "$(dirname "$package")"
dpkg-deb --root-owner-group -Zxz --build "$root" "$package"
dpkg-deb --info "$package"
echo "Built $package"
