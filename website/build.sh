#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: website/build.sh [output directory]

Builds the website into the output directory, website/dist by default. The
download section links to the macOS and Windows downloads and the Linux
archive, Debian package, Flatpak bundle and AppImage of the latest GitHub
release, read with the GitHub command line tool. A download that the release does not have
links to the releases page instead.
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

releases="https://github.com/$repository/releases"
version="coming soon"
details="The first release is on its way."
platforms=(macos windows linux deb flatpak appimage)
suffixes=(-macos.dmg -windows-x64-setup.exe -linux-x64.tar.gz -linux-amd64.deb -linux-x64.flatpak -linux-x64.AppImage)
urls=("$releases" "$releases" "$releases" "$releases" "$releases" "$releases")
sizes=("" "" "" "" "" "")

if release="$(gh api "repos/$repository/releases/latest" 2>/dev/null)"; then
  for index in "${!platforms[@]}"; do
    asset="$(jq -c --arg suffix "${suffixes[$index]}" \
      '[.assets[] | select(.name | endswith($suffix))][0] // empty' <<<"$release")"
    if [[ -n "$asset" ]]; then
      version="$(jq -r '.tag_name | sub("\\+.*$"; "")' <<<"$release")"
      urls[index]="$(jq -r '.browser_download_url' <<<"$asset")"
      sizes[index]="$(jq -r '.size / 1048576 | round' <<<"$asset") MB"
    fi
  done
  if [[ "$version" != "coming soon" ]]; then
    date="$(jq -r '.published_at | fromdateiso8601 | strftime("%d %B %Y")' <<<"$release" | sed 's/^0//')"
    details="Released $date."
  fi
fi

rm -rf "$out"
mkdir -p "$out"

html="$(<"$website/index.html")"
html="${html//\{\{repository\}\}/$repository}"
html="${html//\{\{version\}\}/$version}"
html="${html//\{\{details\}\}/$details}"
for index in "${!platforms[@]}"; do
  platform=${platforms[index]}
  html="${html//\{\{${platform}_url\}\}/${urls[index]}}"
  html="${html//\{\{${platform}_size\}\}/${sizes[index]}}"
done
if [[ "$html" == *"{{"* ]]; then
  echo "index.html has a placeholder that build.sh does not fill in" >&2
  exit 1
fi

cp "$website/style.css" "$website/compare.js" "$website/_headers" "$website/privacy.txt" "$out/"
cp "$root/media/icon.png" "$root/media/screenshot.jpg" "$out/"
cp "$website/media/comparison.mp4" "$website/media/comparison.jpg" "$out/"

for asset in style.css compare.js icon.png comparison.mp4 comparison.jpg; do
  checksum="$(cksum <"$out/$asset" | cut -d ' ' -f 1)"
  html="${html//=\"$asset\"/=\"$asset?v=$checksum\"}"
done
printf '%s\n' "$html" >"$out/index.html"

echo "Built the website for $version into $out"
