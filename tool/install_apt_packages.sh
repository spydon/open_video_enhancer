#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tool/install_apt_packages.sh <package>...

Installs packages with apt-get on an Ubuntu CI runner. Some hosted runners come
without the Ubuntu archive among their apt sources, so that only third-party
repositories are updated and every Ubuntu package is missing. In that case the
Ubuntu archive and its security pocket are added before the packages are
installed.
USAGE
}

if [[ $# -eq 0 || $1 == -h || $1 == --help ]]; then
  usage
  [[ $# -eq 0 ]] && exit 1
  exit 0
fi

# shellcheck source=/dev/null
codename="$(. /etc/os-release && echo "$VERSION_CODENAME")"

# Mirrors can be configured in ways a look at the sources files misses (such as
# mirror+file:/etc/apt/apt-mirrors.txt), so check what apt-get update loaded.
sudo apt-get update
if ! apt-cache policy | grep -q "o=Ubuntu,a=$codename,"; then
  case "$(dpkg --print-architecture)" in
    amd64 | i386)
      archive=http://archive.ubuntu.com/ubuntu
      security=http://security.ubuntu.com/ubuntu
      ;;
    *)
      archive=http://ports.ubuntu.com/ubuntu-ports
      security=$archive
      ;;
  esac
  echo "apt-get update loaded no Ubuntu archive, adding $archive for $codename"
  sudo tee /etc/apt/sources.list.d/ubuntu-archive.sources >/dev/null <<SOURCES
Types: deb
URIs: $archive
Suites: $codename $codename-updates $codename-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $security
Suites: $codename-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
SOURCES
  sudo apt-get update
fi

sudo apt-get install -y "$@"
