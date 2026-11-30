#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
host=${VALAREBORN_SSH_HOST:-root@78.46.175.233}
root=/var/www/valareborn

npm ci --no-audit --no-fund
npm run build

if [[ -n ${VALAREBORN_REVISION:-} ]]; then
    printf '%s\n' "$VALAREBORN_REVISION" > dist/revision.txt
fi
release=$(ssh -o BatchMode=yes "$host" "mkdir -p '$root/releases' && mktemp -d '$root/releases/release.XXXXXXXX'")
if [[ ! "$release" =~ ^/var/www/valareborn/releases/release\.[[:alnum:]]{8}$ ]]; then
    printf 'Chemin de publication inattendu : %s\n' "$release" >&2
    exit 1
fi
tar -C dist -cf - . | ssh -o BatchMode=yes "$host" \
    "umask 022; tar --no-same-owner --no-same-permissions -xf - -C '$release'"

ssh -o BatchMode=yes "$host" "
    set -e
    test -s '$release/index.html'
    test -s '$release/docs/api/index.html'
    test -s '$release/assets/search.json'
    chmod 755 '$release'
    ln -s '$release' '$release.next'
    mv -Tf '$release.next' '$root/current'
"
printf 'Publication active : %s\n' "$release"
