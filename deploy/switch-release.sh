#!/bin/bash
# Point the app at a data release and restart it. If it does not become healthy, switch back.
#
# Runs on the server (make server-switch / server-rollback pipe it over ssh):
#
#     switch-release.sh <server_dir> <version|previous>
#
# Layout under <server_dir>:
#     releases/<version>/<table>/part-*.parquet   one folder per data version, never changed after upload
#     releases/<version>/SHA256SUMS
#     current -> releases/<version>               what the app serves
#     releases/PREVIOUS                           the version that was live before the last switch
#     deploy/.env                                 APP_DATA_DIR=<server_dir>/current, read by docker compose
set -euo pipefail

dir=${1:?server dir}
target=${2:?version or "previous"}
cd "$dir"

if [ "$target" = previous ]; then
    target=$(cat releases/PREVIOUS 2>/dev/null) || { echo "No previous release recorded"; exit 1; }
fi
[ -d "releases/$target" ] || { echo "No release $target in $dir/releases"; exit 1; }
if [ -f "releases/$target/SHA256SUMS" ]; then
    (cd "releases/$target" && sha256sum -c --quiet SHA256SUMS) || { echo "releases/$target does not match its SHA256SUMS"; exit 1; }
fi

old=""
if [ -L current ]; then old=$(basename "$(readlink current)"); fi
if [ "$old" = "$target" ]; then echo "Already serving $target"; exit 0; fi

compose() { docker compose -f deploy/docker-compose.yml "$@"; }

point_at() {
    # $1: a release, or "" for the folder the app used before releases existed (app/backend/data)
    if [ -n "$1" ]; then
        ln -sfn "releases/$1" current.new && mv -Tf current.new current
        printf 'APP_DATA_DIR=%s/current\n' "$dir" > deploy/.env
    else
        rm -f deploy/.env
    fi
    # The bind mount resolves the symlink when the container is created, so recreate it
    compose up -d --build --force-recreate
}

wait_healthy() {
    local id status
    id=$(compose ps -q app)
    for _ in $(seq 1 24); do
        status=$(docker inspect -f '{{.State.Health.Status}}' "$id" 2>/dev/null || echo missing)
        [ "$status" = healthy ] && return 0
        sleep 5
    done
    echo "App is $status after 2 minutes"
    return 1
}

echo "Switching ${old:-app/backend/data} -> $target"
point_at "$target"
if wait_healthy; then
    [ -n "$old" ] && echo "$old" > releases/PREVIOUS
    echo "Serving $target"
else
    echo "Switching back to ${old:-app/backend/data}"
    point_at "$old"
    wait_healthy && echo "Back on ${old:-app/backend/data}"
    exit 1
fi
