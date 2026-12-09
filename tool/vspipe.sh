#!/bin/sh
set -eu

here=$(cd -P "$(dirname "$0")" && pwd -P)
python_home=$(cd -P "$here/../python" && pwd -P)
case "$python_home" in
  *'"'* | *\\*)
    echo "vspipe: VapourSynth cannot run from a path that contains a double quote or a backslash: $python_home" >&2
    exit 1
    ;;
esac
library=$(echo "$python_home"/lib/libpython3.*.dylib)
version=${library##*/libpython}
version=${version%.dylib}
python="$python_home/bin/python$version"
package="$python_home/lib/python$version/site-packages/vapoursynth"

digest=$(printf '%s' "$python_home" | cksum | cut -d ' ' -f 1)
config_home="${TMPDIR:-/tmp}/open-video-enhancer-vapoursynth-$(id -u)-$digest"
mkdir -p "$config_home/vapoursynth"
config="$config_home/vapoursynth/vapoursynth.toml"
printf '"%s" = ["%s","%s","%s"]\n' \
  "$package/libvsscript.dylib" "$python" "$library" "$(stat -f %m "$python")" > "$config.$$"
mv -f "$config.$$" "$config"

unset PYTHONHOME PYTHONPATH VAPOURSYNTH_EXTRA_PLUGIN_PATH
export PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
export XDG_CONFIG_HOME="$config_home"
exec "$package/vspipe" "$@"
