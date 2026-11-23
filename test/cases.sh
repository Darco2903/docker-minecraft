#!/bin/bash
# The tested cases with their pinned versions, run in parallel with case.sh, then their summaries.
#
#   test/cases.sh                  # all of them
#   test/cases.sh paper api        # some
#   test/clean.sh                  # then remove the containers and volumes
#
# curseforge needs CF_API_KEY (environment or .env of this repo) and CF_SLUG, optionally CF_FILE_ID
# (else the latest file of the pack). ITZG_RELEASE: the itzg release to test (2026.11.0). The logs are in $RESULTS/<case>/, see case.sh.
set -o pipefail
here=$(cd "$(dirname "$0")" && pwd)
case=$here/case.sh
: "${RESULTS:=${TMPDIR:-/tmp}/docker-minecraft-test}"
export RESULTS
# The itzg release the services pin, one tag per Java version
: "${ITZG_RELEASE:=2026.11.0}"
j21=$ITZG_RELEASE-java21 j17=$ITZG_RELEASE-java17

all="vanilla fabric paper forge neoforge modrinth api migration-vanilla migration-custom migration-uid amd64 curseforge"

c_vanilla() { "$case" vanilla "$j21" -e TYPE=VANILLA -e VERSION=1.21.1; }
c_fabric() {
    "$case" fabric "$j21" -e TYPE=FABRIC -e VERSION=1.21.1 \
        -e FABRIC_LOADER_VERSION=0.20.1 -e FABRIC_LAUNCHER_VERSION=1.1.2
}
# itzg 2026.11.0 asks fill.papermc.io at every start even with PAPER_BUILD (not its main branch of
# 2026-11-21): offline, the jar it installed, with PAPER_CUSTOM_JAR
c_paper() {
    PHASES=online "$case" paper "$j21" -e TYPE=PAPER -e VERSION=1.21.1 -e PAPER_BUILD=133 &&
        FRESH=0 PHASES=offline-jar "$case" paper "$j21" -e TYPE=PAPER -e VERSION=1.21.1 \
            -e PAPER_CUSTOM_JAR=/data/paper-1.21.1-133.jar
}
c_forge() { "$case" forge "$j21" -e TYPE=FORGE -e VERSION=1.21.1 -e FORGE_VERSION=52.1.20 -e MEMORY=2G; }
c_neoforge() {
    "$case" neoforge "$j21" -e TYPE=NEOFORGE -e VERSION=1.21.1 -e NEOFORGE_VERSION=21.1.267 -e MEMORY=2G
}
# A pack asks Modrinth at every start, even pinned: installed online, then started offline as what
# it installed (Fabric and the loader of the pack, .fabric-manifest.json), its mods untouched
c_modrinth() {
    PHASES=online "$case" modrinth "$j21" -e TYPE=MODRINTH \
        -e MODRINTH_MODPACK=adrenaserver -e MODRINTH_VERSION=7U9BhPKK &&
        FRESH=0 PHASES=offline-as-fabric "$case" modrinth "$j21" -e TYPE=FABRIC -e VERSION=1.21.1 \
            -e FABRIC_LOADER_VERSION=0.16.2 -e FABRIC_LAUNCHER_VERSION=1.1.2
}
# ServerManagerAPI (Fabric 1.20.1, so Java 17) with Fabric API from MODRINTH_PROJECTS, which also
# asks Modrinth at every start: offline without it, the mods stay
c_api() {
    local env=(-e TYPE=FABRIC -e VERSION=1.20.1 -e FABRIC_LOADER_VERSION=0.20.1 -e FABRIC_LAUNCHER_VERSION=1.1.2
        -e SERVER_MANAGER_API_SOCKET=/run/web-manager/mc@api/api.sock)
    # The mod opens its socket about a second after "Done ("
    local check='for i in $(seq 30); do [ -S "$SERVER_MANAGER_API_SOCKET" ] && break; sleep 1; done
        ls -la "$(dirname "$SERVER_MANAGER_API_SOCKET")"
        curl -fsS --unix-socket "$SERVER_MANAGER_API_SOCKET" http://localhost/v1/ping; echo
        token=$(sed -n "s/^token=//p" /data/config/server_manager_api.properties)
        curl -fsS --unix-socket "$SERVER_MANAGER_API_SOCKET" -H "Authorization: Bearer $token" http://localhost/v1/status'
    PHASES=online PREP='mkdir -p mods && cp /smapi/ServerManagerAPI-fabric-1.20.1-*.jar mods/' AFTER_READY=$check \
        "$case" api "$j17" "${env[@]}" -e MODRINTH_PROJECTS=fabric-api:rvI2dfzR &&
        FRESH=0 PHASES=offline AFTER_READY=$check "$case" api "$j17" "${env[@]}"
}
# An old systemd folder (test/old-server.sh): itzg's jar, or its own with TYPE=CUSTOM
c_migration-vanilla() { PREP='bash /test/old-server.sh' "$case" migration-vanilla "$j21" -e TYPE=VANILLA -e VERSION=1.21.1; }
c_migration-custom() {
    PREP='bash /test/old-server.sh' "$case" migration-custom "$j21" -e TYPE=CUSTOM -e CUSTOM_SERVER=/data/server.jar
}
# The same, run as the server's own user (mc@fk is 1001), not the minecraft of the image
c_migration-uid() {
    GAME_UID=1001 PREP='bash /test/old-server.sh' "$case" migration-uid "$j21" -e TYPE=VANILLA -e VERSION=1.21.1
}
# Emulated on an arm64 host
c_amd64() { "$case" amd64 "$j21" --platform=linux/amd64 -e TYPE=VANILLA -e VERSION=1.21.1; }
c_curseforge() {
    if [ -z "${CF_API_KEY:-}" ] && [ -f "$here/../.env" ]; then
        # Read as is: a CurseForge key has $ in it
        CF_API_KEY=$(sed -n 's/^CF_API_KEY=//p' "$here/../.env")
    fi
    if [ -z "${CF_API_KEY:-}" ] || [ -z "${CF_SLUG:-}" ]; then
        mkdir -p "$RESULTS/curseforge"
        echo "curseforge skipped: needs CF_API_KEY and CF_SLUG" | tee "$RESULTS/curseforge/summary"
        return 0
    fi
    # Given by name: docker reads the value from the environment, not the command line
    CF_API_KEY=$CF_API_KEY "$case" curseforge "$j21" -e TYPE=AUTO_CURSEFORGE -e CF_API_KEY \
        -e CF_SLUG="$CF_SLUG" ${CF_FILE_ID:+-e CF_FILE_ID="$CF_FILE_ID"} -e MEMORY=2G
}

cases=${*:-$all}
for n in $cases; do
    case " $all " in
        *" $n "*) ;;
        *) echo "Unknown case $n (one of: $all)" >&2; exit 2 ;;
    esac
done
mkdir -p "$RESULTS"
for n in $cases; do
    "c_$n" > "$RESULTS/$n.out" 2>&1 &
done
wait
for n in $cases; do
    cat "$RESULTS/$n/summary" 2>/dev/null || { echo "$n: no summary"; cat "$RESULTS/$n.out"; }
done
