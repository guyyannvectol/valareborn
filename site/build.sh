#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
mkdir -p .build
exec 8>.build/build.lock
flock 8
stage=$(mktemp -d "$PWD/.build/export.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT

verify=${VALAREBORN_VERIFY:-0}
features=disabled
if [[ "$verify" == 1 ]]; then
    features=enabled
fi
options=(-Dsite=true "-Ddemo=$features" "-Dtests=$features" "-Dwasi_sysroot=${WASI_SYSROOT:-/usr}")
if [[ -f .build/meson/meson-private/coredata.dat ]]; then
    options+=(--reconfigure)
fi
meson setup .build/meson .. "${options[@]}"
meson compile -C .build/meson valareborn-site
if [[ "$verify" == 1 ]]; then
    cp -f ../src/valareborn.deps .build/meson/valareborn.deps
    VR_VAPIDIR="$PWD/.build/meson" meson test -C .build/meson --print-errorlogs
fi
node prepare.mjs "$stage/data" .build/meson/valareborn.vapi
version=$(meson introspect .build/meson --projectinfo | python3 -c 'import json, sys; print(json.load(sys.stdin)["version"])')
.build/meson/site/valareborn-site "$stage/data" "$stage/dist" "$version"
cp -R downloads "$stage/dist/downloads"
python3 check.py "$stage/dist"

if [[ -d dist ]]; then
    mv -T dist "$stage/previous"
fi
mv -T "$stage/dist" dist
