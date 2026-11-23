#!/bin/bash
# Removes the containers and volumes of the test cases: all of them (mctest-*), or the given ones.
#   test/clean.sh            test/clean.sh paper api
set -euo pipefail

if [ $# -eq 0 ]; then
    containers=$(docker ps -a --format '{{.Names}}' | grep '^mctest-' || true)
    volumes=$(docker volume ls -q | grep '^mctest-' || true)
else
    containers=$(for n in "$@"; do docker ps -a --format '{{.Names}}' | grep -x "mctest-$n" || true; done)
    volumes=$(for n in "$@"; do docker volume ls -q | grep -xE "mctest-$n-(data|run|log)" || true; done)
fi
# shellcheck disable=SC2086 # one name per word
[ -z "$containers" ] || docker rm -f $containers
# shellcheck disable=SC2086
[ -z "$volumes" ] || docker volume rm $volumes
