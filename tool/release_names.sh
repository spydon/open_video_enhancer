#!/usr/bin/env bash
# Prints the version in pubspec.yaml, its tag and the names of the released
# files as name=value lines for $GITHUB_OUTPUT. Fails when the version is
# released already.
set -euo pipefail

version="$(yq '.version' pubspec.yaml)"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*$ ]]; then
  echo "::error::Expected a version on the X.Y.Z format in pubspec.yaml, but found \"$version\"." >&2
  exit 1
fi
if git ls-remote --exit-code --tags origin "refs/tags/v$version" >/dev/null; then
  echo "::error::The tag v$version exists already. Prepare a new release instead." >&2
  exit 1
fi
short="${version%%+*}"
prerelease=false
[[ "$short" != *-* ]] || prerelease=true
# The AppImage catalog (appimage.github.io) names AppImages
# <Name>-<version>-<arch>.AppImage.
cat <<NAMES
tag=v$version
version=$version
prerelease=$prerelease
dmg=Open-Video-Enhancer-$short-macos.dmg
linux=Open-Video-Enhancer-$short-linux-x64.tar.gz
deb=Open-Video-Enhancer-$short-linux-amd64.deb
flatpak=Open-Video-Enhancer-$short-linux-x64.flatpak
appimage=Open_Video_Enhancer-$short-x86_64.AppImage
windows=Open-Video-Enhancer-$short-windows-x64-setup.exe
store=Open-Video-Enhancer-$short-microsoft-store.msix
NAMES
