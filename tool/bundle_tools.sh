#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "error: $*" >&2
  exit 1
}

[[ $# -eq 1 ]] || fail "usage: tool/bundle_tools.sh <path to .app or to a Linux or Windows bundle directory>"

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
vendor=${OPEN_VIDEO_ENHANCER_VENDOR:-$root/vendor}
app=$(cd "$1" && pwd -P)
contents="$app/Contents"

[[ -d "$vendor/Helpers" ]] || fail "$vendor is missing, run tool/fetch_tools.sh first"

if [[ ! -d "$contents" ]]; then
  for section in Helpers Resources; do
    target="$app/$(tr '[:upper:]' '[:lower:]' <<<"$section")"
    rm -rf "$target"
    cp -R "$vendor/$section" "$target"
  done
  echo "Copied the tools into $app"
  exit 0
fi

[[ -f "$contents/Info.plist" ]] || fail "$app is not an application bundle"
[[ -x "$vendor/Helpers/ffmpeg" ]] || fail "$vendor is missing, run tool/fetch_tools.sh first"

entitlements_of() {
  codesign --display --entitlements - --xml "$1" 2>/dev/null || true
}

main_executable_of() {
  local bundle=$1
  case "$bundle" in
    *.framework)
      local name
      name=$(basename "$bundle" .framework)
      if [[ -d "$bundle/Versions/Current" ]]; then
        echo "$(cd -P "$bundle/Versions/Current" && pwd -P)/$name"
      else
        echo "$bundle/$name"
      fi
      ;;
    *)
      local plist="$bundle/Contents/Info.plist" directory="$bundle/Contents/MacOS"
      if [[ ! -f "$plist" ]]; then
        plist="$bundle/Info.plist"
        directory="$bundle"
      fi
      local executable
      if [[ -f "$plist" ]] && executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist" 2>/dev/null); then
        echo "$directory/$executable"
      fi
      ;;
  esac
}

entitlements_before=$(entitlements_of "$app")

# MACOS_SIGNING_IDENTITY names a Developer ID Application certificate in the keychain. Without it the
# bundle is signed ad hoc, which runs locally but is refused by Gatekeeper once downloaded.
identity=${MACOS_SIGNING_IDENTITY:--}
if [[ "$identity" == - ]]; then
  sign=(codesign --force --sign - --timestamp=none)
  preserve=--preserve-metadata=identifier,entitlements,flags,runtime
  app_entitlements=("$preserve")
  helper_entitlements=()
else
  sign=(codesign --force --sign "$identity" --timestamp --options runtime)
  preserve=--preserve-metadata=identifier,entitlements
  # The ad hoc signature from the Flutter build carries get-task-allow, which notarization refuses, so the
  # application gets the entitlements of the release configuration instead of keeping its own.
  app_entitlements=(--preserve-metadata=identifier --entitlements "$root/macos/Runner/Release.entitlements")
  # The standalone helpers (ffmpeg, vspipe, Python and so on) run under the hardened runtime too and
  # get the same exceptions as the python.org builds of Python.
  helper_entitlements=(--entitlements "$root/tool/macos_helpers.entitlements")
fi

for section in Helpers Resources; do
  mkdir -p "$contents/$section"
  for entry in "$vendor/$section"/*; do
    target="$contents/$section/$(basename "$entry")"
    rm -rf "$target"
    ditto "$entry" "$target"
  done
done

xattr -cr "$app"

nested_bundles=()
while IFS= read -r -d '' bundle; do
  nested_bundles+=("$bundle")
done < <(find "$contents" -depth -type d \( -name '*.app' -o -name '*.framework' -o -name '*.appex' \
  -o -name '*.xpc' -o -name '*.bundle' -o -name '*.plugin' \) -print0)

main_executables=$'\n'"$(main_executable_of "$app")"$'\n'
for bundle in ${nested_bundles[@]+"${nested_bundles[@]}"}; do
  main_executables+="$(main_executable_of "$bundle")"$'\n'
done

signed=0
while IFS= read -r -d '' file; do
  [[ "$(file --brief "$file")" == Mach-O* ]] || continue
  [[ "$main_executables" == *$'\n'"$file"$'\n'* ]] && continue
  if [[ "$(file --brief "$file")" == *executable* ]]; then
    "${sign[@]}" ${helper_entitlements[@]+"${helper_entitlements[@]}"} "$file"
  else
    "${sign[@]}" "$file"
  fi
  signed=$((signed + 1))
done < <(find "$contents" -type f -print0)
echo "Signed $signed Mach-O files individually"

for bundle in ${nested_bundles[@]+"${nested_bundles[@]}"}; do
  "${sign[@]}" "$preserve" "$bundle"
done
"${sign[@]}" "${app_entitlements[@]}" "$app"

if [[ "$identity" == - ]]; then
  [[ "$(entitlements_of "$app")" == "$entitlements_before" ]] || fail "the entitlements of $app changed while signing"
elif entitlements_of "$app" | grep -q get-task-allow; then
  fail "$app still has the get-task-allow entitlement, which notarization refuses"
fi
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "$identity" != - ]]; then
  [[ "$(codesign --display --verbose=2 "$app" 2>&1)" == *flags=*runtime* ]] || fail "$app is not signed with the hardened runtime"
fi
