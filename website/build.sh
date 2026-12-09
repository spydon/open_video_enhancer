#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: website/build.sh [output directory]

Builds the website into the output directory, website/dist by default. The
download section links to the macOS disk image of the latest GitHub release,
read with the GitHub command line tool. Without a release it links to the
releases page instead.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

website="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$website")"
out="${1:-$website/dist}"
repository="${GITHUB_REPOSITORY:-spydon/open_video_enhancer}"

version="coming soon"
details="The first release is on its way."
download_url="https://github.com/$repository/releases"
download_label="Go to releases"

if release="$(gh api "repos/$repository/releases/latest" 2>/dev/null)"; then
  asset="$(jq -c '[.assets[] | select(.name | endswith("-macos.dmg"))][0] // empty' <<<"$release")"
  if [[ -n "$asset" ]]; then
    version="$(jq -r '.tag_name' <<<"$release")"
    download_url="$(jq -r '.browser_download_url' <<<"$asset")"
    download_label="Download disk image"
    size="$(jq -r '.size / 1048576 | round' <<<"$asset")"
    date="$(jq -r '.published_at | fromdateiso8601 | strftime("%d %B %Y")' <<<"$release" | sed 's/^0//')"
    details="$size MB disk image, released $date."
  fi
fi

rm -rf "$out"
mkdir -p "$out"

html="$(<"$website/index.html")"
html="${html//\{\{repository\}\}/$repository}"
html="${html//\{\{version\}\}/$version}"
html="${html//\{\{details\}\}/$details}"
html="${html//\{\{download_url\}\}/$download_url}"
html="${html//\{\{download_label\}\}/$download_label}"
if [[ "$html" == *"{{"* ]]; then
  echo "index.html has a placeholder that build.sh does not fill in" >&2
  exit 1
fi
printf '%s\n' "$html" >"$out/index.html"

cp "$website/style.css" "$website/compare.js" "$website/_headers" "$out/"
cp "$root/docs/icon.png" "$root/docs/screenshot.jpg" "$out/"

echo "Built the website for $version into $out"
