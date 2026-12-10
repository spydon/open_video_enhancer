#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/build_installer.sh <bundle directory> <installer.exe> [version]

Builds a Windows installer with Inno Setup from a bundle that already contains
the bundled tools (see tool/bundle_tools.sh). Runs on Windows in Git Bash and
installs Inno Setup with Chocolatey when it is missing.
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

bundle="$1"
installer="$2"
version="${3:-$(grep -m 1 -E '^version:' pubspec.yaml | awk '{print $2}')}"
version="${version%%+*}"
root="$(cd "$(dirname "$0")/.." && pwd)"

[[ -f "$bundle/open_video_enhancer.exe" ]] || fail "$bundle does not contain open_video_enhancer.exe"
[[ "$installer" == *.exe ]] || fail "the installer name must end with .exe"
command -v cygpath >/dev/null || fail "this script runs on Windows in Git Bash"

find_compiler() {
  local candidate
  for candidate in "/c/Program Files (x86)"/Inno\ Setup*/ISCC.exe "/c/Program Files"/Inno\ Setup*/ISCC.exe; do
    if [[ -x "$candidate" ]]; then
      echo "$candidate"
      return
    fi
  done
}

compiler="$(find_compiler)"
if [[ -z "$compiler" ]]; then
  command -v choco >/dev/null || fail "Inno Setup is not installed and Chocolatey is not available"
  choco install innosetup --no-progress -y >/dev/null
  compiler="$(find_compiler)"
  [[ -n "$compiler" ]] || fail "Inno Setup was installed but ISCC.exe was not found"
fi

mkdir -p "$(dirname "$installer")"
output_dir="$(cd "$(dirname "$installer")" && pwd)"

MSYS2_ARG_CONV_EXCL='*' "$compiler" /Q \
  "/DAppVersion=$version" \
  "/DNumericVersion=${version%%-*}" \
  "/DSourceDir=$(cygpath -w "$(cd "$bundle" && pwd)")" \
  "/DOutputDir=$(cygpath -w "$output_dir")" \
  "/DOutputBaseFilename=$(basename "$installer" .exe)" \
  "$(cygpath -w "$root/windows/installer.iss")"

echo "Built $installer"
