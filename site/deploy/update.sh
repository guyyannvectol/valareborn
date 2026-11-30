#!/usr/bin/env bash
set -euo pipefail

root=$(git -C "$(dirname -- "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
state=${XDG_STATE_HOME:-"$HOME/.local/state"}/valareborn-site
mkdir -p "$state"
exec 9>"$state/update.lock"
flock -n 9 || exit 0

branch=feat/release-candidate
public_ref="refs/remotes/origin/$branch"
git -C "$root" fetch --no-tags --no-write-fetch-head origin "refs/heads/$branch:$public_ref"
revision=$(git -C "$root" rev-parse --verify "${VALAREBORN_DEPLOY_REF:-$public_ref}^{commit}")
if ! git -C "$root" merge-base --is-ancestor "$revision" "$public_ref"; then
    printf 'Publication ignorée : %s est absent de la branche publique %s.\n' "$revision" "$branch"
    exit 0
fi
if [[ -f "$state/published" ]]; then
    read -r previous < "$state/published"
    if [[ "$revision" == "$previous" ]]; then
        exit 0
    fi
    if ! git -C "$root" merge-base --is-ancestor "$previous" "$revision"; then
        printf 'Publication ignorée : %s ne descend pas de la version en ligne (%s).\n' "$revision" "$previous"
        exit 0
    fi
fi

snapshot=$(mktemp -d "$state/source.XXXXXXXX")
trap 'rm -rf -- "$snapshot"' EXIT
git -C "$root" archive "$revision" | tar -xf - -C "$snapshot"
export VALAREBORN_VERIFY=1 VALAREBORN_REVISION="$revision"
if ! bash "$snapshot/site/deploy/publish.sh" >"$state/last-build.log" 2>&1; then
    tail -80 "$state/last-build.log" >&2
    exit 1
fi
printf '%s\n' "$revision" > "$snapshot/published"
mv -T "$snapshot/published" "$state/published"
tail -8 "$state/last-build.log"
