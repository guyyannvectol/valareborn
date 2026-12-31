#!/usr/bin/env bash
# Build the native starter toolchain package on Debian 13.
set -euo pipefail
umask 022

if [[ $# != 1 ]]; then
    echo "Usage : bash tools/package-deb.sh DOSSIER_DE_SORTIE" >&2
    exit 2
fi

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
version=$(<"$root/VERSION")
# Debian sorts a prerelease before its corresponding final version.
deb_version=${version/-/\~}
dpkg --validate-version "$deb_version"
arch=$(dpkg --print-architecture)
case "$arch" in
    amd64|arm64) ;;
    *)
        echo "Architecture Debian non prise en charge : $arch (attendu : amd64 ou arm64)" >&2
        exit 1
        ;;
esac
mkdir -p -- "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT

meson setup "$work/build" "$root" --prefix=/usr --buildtype=release --wrap-mode=nodownload \
    -Ddemo=disabled -Dtests=disabled
compile_args=()
if [[ -n "${VR_BUILD_JOBS:-}" ]]; then
    compile_args=(-j "$VR_BUILD_JOBS")
fi
meson compile -C "$work/build" "${compile_args[@]}"
stage="$work/package"
meson install -C "$work/build" --no-rebuild --destdir "$stage"
install -Dm644 "$root/LICENSE" "$stage/usr/share/doc/valareborn/copyright"
mkdir -p -m 0755 -- "$stage/DEBIAN"
chmod 0755 "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<EOF
Package: valareborn
Version: $deb_version
Architecture: $arch
Maintainer: ValaReborn <71882794+guyyannvectol@users.noreply.github.com>
Section: devel
Priority: optional
Depends: python3, build-essential, valac, meson (>= 1.2.0), ninja-build, pkg-config, libglib2.0-dev (>= 2.70), libsoup-3.0-dev, libsqlite3-dev, libpq-dev, libssl-dev (>= 3.0), libjson-glib-dev (>= 1.8)
Description: ValaReborn SSR application starter and development library
 Generates, builds and runs a Vala web application with server-side rendering.
 Includes the static library, Vala bindings, header and pkg-config metadata.
EOF

# Use the upstream version in the filename because GitHub rewrites tildes.
package="valareborn_${version}_${arch}.deb"
dpkg-deb --root-owner-group --build "$stage" "$work/$package"
(cd -- "$work" && sha256sum -- "$package" > "$package.sha256")
mv -- "$work/$package" "$work/$package.sha256" "$output/"
