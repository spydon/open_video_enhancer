#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/aur_package.sh <output directory> <archive.tar.gz> <version>

Writes the PKGBUILD of the open-video-enhancer-bin AUR package, from
linux/packaging/aur/PKGBUILD, for the released Linux archive, along with the
LICENSE it installs. Generate .SRCINFO from it with makepkg --printsrcinfo.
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

root=$(cd "$(dirname "$0")/.." && pwd -P)
output=$1
archive=$2
version=${3#v}

[[ -f "$archive" ]] || fail "$archive does not exist"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\+[0-9]+)?$ ]] \
  || fail "expected a release version on the X.Y.Z or X.Y.Z+N format, but found \"$version\""
expected="Open-Video-Enhancer-${version%%+*}-linux-x64.tar.gz"
[[ "$(basename "$archive")" == "$expected" ]] || fail "expected the archive to be named $expected"

archive_sha256=$(sha256sum "$archive" | cut -d ' ' -f 1)
license_sha256=$(sha256sum "$root/LICENSE" | cut -d ' ' -f 1)

mkdir -p "$output"
sed -e "s/@VERSION@/$version/" \
  -e "s/@SHA256@/$archive_sha256/" \
  -e "s/@LICENSE_SHA256@/$license_sha256/" \
  "$root/linux/packaging/aur/PKGBUILD" >"$output/PKGBUILD"
! grep -q '@[A-Z0-9_]*@' "$output/PKGBUILD" || fail "a placeholder is left in $output/PKGBUILD"
cp "$root/LICENSE" "$output/LICENSE"
echo "Wrote the PKGBUILD for $version into $output"
