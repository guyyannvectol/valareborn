#!/usr/bin/env bash
# Package only committed files, with the version and timestamps of that commit.
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "Usage : bash tools/package-release.sh DOSSIER_DE_SORTIE" >&2
    exit 2
fi

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
commit=$(git -C "$root" rev-parse --verify HEAD)
version=$(git -C "$root" show "$commit:VERSION")
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
    echo "Version invalide dans $commit:VERSION" >&2
    exit 1
fi

name="valareborn-$version"
archive="$name.tar.gz"
mkdir -p -- "$1"
staging=$(mktemp -d -- "$1/.valareborn.XXXXXX")
trap 'rm -r -- "$staging"' EXIT

git -C "$root" -c tar.umask=0022 archive --format=tar --prefix="$name/" "$commit" \
    | gzip -n > "$staging/$archive"
(cd -- "$staging" && sha256sum -- "$archive" > "$archive.sha256")
mv -- "$staging/$archive" "$staging/$archive.sha256" "$1/"
echo "$1/$archive"
echo "$1/$archive.sha256"
