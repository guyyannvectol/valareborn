#!/usr/bin/env bash
# Build the native starter toolchain package on Debian 13.
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "Usage : bash tools/package-deb.sh DOSSIER_DE_SORTIE" >&2
    exit 2
fi

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
version=$(<"$root/VERSION")
# Debian sorts a prerelease before its corresponding final version.
version=${version/-/\~}
arch=$(dpkg --print-architecture)
mkdir -p -- "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT

meson setup "$work/build" "$root" --prefix=/usr --buildtype=release --wrap-mode=nodownload \
    -Ddemo=disabled -Dtests=disabled
meson compile -C "$work/build"
stage="$work/package"
meson install -C "$work/build" --no-rebuild --destdir "$stage"
mkdir -p -- "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<EOF
Package: valareborn
Version: $version
Architecture: $arch
Maintainer: ValaReborn <71882794+guyyannvectol@users.noreply.github.com>
Section: devel
Priority: optional
Depends: python3, build-essential, valac, meson (>= 1.2.0), ninja-build, pkg-config, libglib2.0-dev (>= 2.70), libsoup-3.0-dev, libsqlite3-dev, libpq-dev, libssl-dev (>= 3.0)
Description: ValaReborn SSR application starter and development library
 Generates, builds and runs a Vala web application with server-side rendering.
 Includes the static library, Vala bindings, header and pkg-config metadata.
EOF
dpkg-deb --root-owner-group --build "$stage" "$output/valareborn_${version}_${arch}.deb"
