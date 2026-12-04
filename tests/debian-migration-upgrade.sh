#!/usr/bin/env bash
set -euo pipefail

previous=$1
candidate=$2
candidate_version=$(dpkg-deb --field "$candidate" Version)
dpkg --compare-versions "$candidate_version" gt 0.13.0
fixture=$(realpath "$(dirname "${BASH_SOURCE[0]}")/debian-migration-upgrade.vala")
: "${VR_TEST_POSTGRES:?Une base PostgreSQL temporaire est requise}"
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT

compile() {
    local flag
    local -a flags args
    read -r -a flags <<< "$(pkg-config --cflags --libs valareborn)"
    args=(valac --vapidir="$(pkg-config --variable=vapidir valareborn)"
        --pkg=valareborn --pkg=gio-2.0 --pkg=libsoup-3.0)
    for flag in "${flags[@]}"; do
        args+=(-X "$flag")
    done
    "${args[@]}" "$fixture" "$@"
}

use_database() {
    if [[ $1 == postgres ]]; then
        export VR_DATABASE_URL=$VR_TEST_POSTGRES
    else
        unset VR_DATABASE_URL
    fi
}

apt-get install -y --no-install-recommends "$previous"
test "$(valareborn --version)" = "valareborn 0.13.0"
for backend in sqlite postgres; do
    mkdir "$work/$backend"
    cd "$work/$backend"
    use_database "$backend"
    compile -o legacy-project
    ./legacy-project snapshot > previous.snapshot
    ./legacy-project seed
    ./legacy-project before-upgrade
    compile -D CANDIDATE -o capture
    ./capture snapshot > current.snapshot
    valareborn makemigrations previous.snapshot current.snapshot \
        --drop-index tasks_legacy_note_idx \
        --drop-column tasks.legacy_note \
        --drop-table legacy_archive \
        --version 7 --output migration_7.vala
    compile -D CANDIDATE -D REVIEWED -o reviewed-project migration_7.vala
    ./reviewed-project migrate
    ./reviewed-project verify
done

apt-get install -y --no-install-recommends "$candidate"
test "$(valareborn --version)" = "valareborn ${candidate_version/\~/-}"
for backend in sqlite postgres; do
    cd "$work/$backend"
    use_database "$backend"
    compile -D CANDIDATE -D REVIEWED -o compatible-project migration_7.vala
    ./compatible-project verify
    compile -D CANDIDATE -D REVIEWED -D UPGRADED -o upgraded-project migration_7.vala
    ./upgraded-project migrate
    ./upgraded-project migrate
    ./upgraded-project verify
    ./upgraded-project verify-accounts
    echo "Mise à niveau du projet 0.13.0 → $candidate_version : $backend OK"
done
