#!/bin/bash
# Runs one Minecraft server with itzg/minecraft-server behind the server manager's entrypoint, with
# the options of x-game in deploy/games/compose.yml, then checks for each phase that it gets ready,
# answers on the console FIFO and saves and exits 0 on docker stop. Throwaway container and volumes,
# named mctest-NAME: nothing of the manager or its servers is touched.
#
#   test/case.sh NAME TAG [docker run options...]
#   test/case.sh vanilla java21 -e TYPE=VANILLA -e VERSION=1.21.1
#
# Environment:
#   PHASES       the phases, in order (default "online offline"). A phase named offline* runs with
#                --network none, the others with the network
#   FRESH        1 (default): new volumes, then PREP. 0: the volumes of the last run of NAME
#   PREP         shell command run once in /data as GAME_UID before the first phase, with the
#                network. /test is this folder, /smapi the jars of ServerManagerAPI
#   AFTER_READY  shell command run in the container as GAME_UID once the server is ready
#   GAME_UID     uid and gid of the server, 1000 by default (minecraft in the image)
#   ENTRYPOINT   the manager's entrypoint.sh (default: the server-manager repo next to this one)
#   SMAPI_OUT    the out/ folder of ServerManagerAPI (default: the repo next to this one)
#   RESULTS      where the summary and logs go (default: $TMPDIR/docker-minecraft-test)
# --platform must be given as --platform=X. Works with the bash 3.2 of macOS.
set -o pipefail

if [ $# -lt 2 ]; then
    sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'
    exit 2
fi
name=$1 tag=$2
shift 2
opts=("$@")

here=$(cd "$(dirname "$0")" && pwd)
repos=$(dirname "$(dirname "$here")")
: "${PHASES:=online offline}" "${FRESH:=1}" "${GAME_UID:=1000}"
: "${ENTRYPOINT:=$repos/server-manager/deploy/games/entrypoint.sh}"
: "${SMAPI_OUT:=$repos/ServerManagerAPI/out}"
: "${RESULTS:=${TMPDIR:-/tmp}/docker-minecraft-test}"

img=itzg/minecraft-server:$tag
c=mctest-$name
svc=mc@$name
out=$RESULTS/$name
uid=$GAME_UID
# nocopy: Docker would fill an empty volume with the /data of the image, its owner (1000) included
data=(-v "$c-data:/data:nocopy")
# The same platform for the helper containers
plat=()
for o in "${opts[@]}"; do
    case $o in --platform=*) plat=("$o") ;; esac
done

[ -f "$ENTRYPOINT" ] || { echo "No entrypoint at $ENTRYPOINT (set ENTRYPOINT)" >&2; exit 2; }
mkdir -p "$out"
[ "$FRESH" = 1 ] && : > "$out/summary"
say() { echo "$name $*" | tee -a "$out/summary"; }
helper() { # user, command: in the image, with the data volume
    local u=$1
    shift
    docker run --rm "${plat[@]}" -u "$u" "${data[@]}" --entrypoint bash "$img" -c "$@"
}
log() { # the last.log of the session, read from the volume (the container may be stopped)
    docker run --rm "${plat[@]}" -v "$c-log:/l" --entrypoint cat "$img" /l/last.log 2>/dev/null
}

docker rm -f "$c" >/dev/null 2>&1
if [ "$FRESH" = 1 ]; then
    for v in data run log; do
        docker volume rm -f "$c-$v" >/dev/null
        docker volume create "$c-$v" >/dev/null
    done
    # Like the host folders: owned by the user of the server, group writable
    helper 0 "chown $uid:$uid /data && chmod 770 /data"
    if [ -n "${PREP:-}" ]; then
        docker run --rm "${plat[@]}" -u "$uid:$uid" -w /data "${data[@]}" \
            -v "$here:/test:ro" -v "$SMAPI_OUT:/smapi:ro" \
            --entrypoint bash "$img" -c "$PREP" > "$out/prep.log" 2>&1 || say "prep: FAILED, see $out/prep.log"
    fi
fi

start() { # extra docker run options
    docker rm -f "$c" >/dev/null 2>&1
    docker run -d --name "$c" "$@" \
        -u 0:0 --read-only --tmpfs /tmp --cap-drop ALL \
        --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add SETUID --cap-add SETGID \
        --security-opt no-new-privileges:true \
        -e SERVICE="$svc" -e GAME_UID="$uid" -e GAME_GID="$uid" -e GAME_GROUPS="$uid" -e STOP_COMMAND=stop \
        -e EULA=TRUE -e MEMORY=1G -e OVERRIDE_SERVER_PROPERTIES=false -e ENABLE_RCON=false \
        "${opts[@]}" \
        -v "$ENTRYPOINT:/usr/local/bin/game-entrypoint:ro" "${data[@]}" \
        -v "$c-run:/run/web-manager/$svc" -v "$c-log:/var/log/web-manager/$svc" \
        --entrypoint bash "$img" /usr/local/bin/game-entrypoint /image/scripts/start >/dev/null
}

wait_ready() { # phase
    local t0=$SECONDS
    # Until the entrypoint replaced last.log, it is the one of the previous session
    sleep 5
    while [ $((SECONDS - t0)) -lt 900 ]; do
        if [ "$(docker inspect -f '{{.State.Running}}' "$c")" != true ]; then
            say "$1: EXITED before ready, code $(docker inspect -f '{{.State.ExitCode}}' "$c"), after $((SECONDS - t0))s"
            docker logs "$c" > "$out/$1.docker.log" 2>&1
            log > "$out/$1.last.log"
            return 1
        fi
        if docker exec "$c" grep -q 'Done (' "/var/log/web-manager/$svc/last.log" 2>/dev/null; then
            say "$1: ready in $((SECONDS - t0))s"
            return 0
        fi
        sleep 2
    done
    say "$1: NOT ready after 900s"
    return 1
}

phase() { # name
    local p=$1 t0 saved
    case $p in
        offline*) start --network none ;;
        *) start ;;
    esac
    wait_ready "$p" || return 1
    if [ -n "${AFTER_READY:-}" ]; then
        docker exec -u "$uid:$uid" "$c" bash -c "$AFTER_READY" > "$out/$p.after.log" 2>&1
        say "$p: after ready, exit $?, see $out/$p.after.log"
    fi
    # The console of the manager: a line written to the FIFO
    docker exec "$c" bash -c "echo list > /run/web-manager/$svc/socket"
    sleep 3
    if log | grep -qE 'There are [0-9]+ of a max'; then say "$p: list answered"; else say "$p: list NOT answered"; fi
    t0=$SECONDS
    docker stop -t 120 "$c" >/dev/null
    saved=no
    log | grep -qiE 'saving (worlds|chunks)|all dimensions are saved' && saved=yes
    say "$p: docker stop: exit $(docker inspect -f '{{.State.ExitCode}}' "$c") in $((SECONDS - t0))s, saved: $saved"
    log > "$out/$p.last.log"
}

for p in $PHASES; do
    phase "$p" || break
done
helper 0 'cd /data; ls -lan; echo; grep -E "^(level-name|server-port|motd|enable-rcon)=" server.properties' > "$out/data.txt" 2>&1
if grep -q 'rcon-cli' "$out/data.txt"; then say "rcon files: present"; else say "rcon files: none"; fi
