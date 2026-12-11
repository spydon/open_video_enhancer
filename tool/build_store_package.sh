#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/build_store_package.sh <package.msix> [version]

Packages build/windows/x64/runner/Release, with the bundled tools already in it
(see tool/bundle_tools.sh), as an MSIX package for the Microsoft Store. The
Store signs the package itself. Runs on Windows in Git Bash.

The package identity comes from Partner Center, through these variables:

  MICROSOFT_STORE_IDENTITY_NAME            Package/Identity/Name
  MICROSOFT_STORE_PUBLISHER                Package/Identity/Publisher
  MICROSOFT_STORE_PUBLISHER_DISPLAY_NAME   Package/Properties/PublisherDisplayName

Build the application with
--dart-define=OPEN_VIDEO_ENHANCER_MICROSOFT_STORE=true first, so that it leaves
updates to the Store.
USAGE
}

fail() {
  echo "error: $*" >&2
  exit 1
}

if [[ $# -lt 1 || $# -gt 2 ]]; then
  usage >&2
  exit 1
fi

package="$1"
version="${2:-$(grep -m 1 -E '^version:' pubspec.yaml | awk '{print $2}')}"
version="${version%%+*}"
release=build/windows/x64/runner/Release

[[ "$package" == *.msix ]] || fail "the package name must end with .msix"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "the Microsoft Store only takes plain versions such as 1.2.3, not $version"
[[ -f "$release/open_video_enhancer.exe" ]] || fail "build the application with flutter build windows first"
[[ -f "$release/open-video-enhancer.exe" ]] || fail "$release has no open-video-enhancer.exe command launcher"
[[ -d "$release/helpers" && -d "$release/resources" ]] || fail "bundle the tools into $release with tool/bundle_tools.sh first"
command -v cygpath >/dev/null || fail "this script runs on Windows in Git Bash"
: "${MICROSOFT_STORE_IDENTITY_NAME:?is not set}"
: "${MICROSOFT_STORE_PUBLISHER:?is not set}"
: "${MICROSOFT_STORE_PUBLISHER_DISPLAY_NAME:?is not set}"

mkdir -p "$(dirname "$package")"
output_dir="$(cd "$(dirname "$package")" && pwd)"

options=(
  --version "$version.0"
  --identity-name "$MICROSOFT_STORE_IDENTITY_NAME"
  --publisher "$MICROSOFT_STORE_PUBLISHER"
  --publisher-display-name "$MICROSOFT_STORE_PUBLISHER_DISPLAY_NAME"
  --output-path "$(cygpath -w "$output_dir")"
  --output-name "$(basename "$package" .msix)"
)
dart run msix:build "${options[@]}"

# msix points the execution alias at the application itself, which is a
# windowed program that terminals do not wait for. The open-video-enhancer
# console launcher next to it runs it and waits, see windows/launcher.
manifest="$release/AppxManifest.xml"
alias='Category="windows.appExecutionAlias" Executable="open_video_enhancer.exe"'
grep -q "$alias" "$manifest" || fail "the manifest has no execution alias for open_video_enhancer.exe"
sed -i "s/$alias/Category=\"windows.appExecutionAlias\" Executable=\"open-video-enhancer.exe\"/" "$manifest"

dart run msix:pack "${options[@]}"

[[ -f "$package" ]] || fail "msix did not create $package"
echo "Built $package"
