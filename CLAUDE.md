# docker-minecraft: brief for the session that continues it

Nothing is built yet: this repo only holds this brief (written 2026-11-22, after docker-beammp).
GitHub: `Darco2903/docker-minecraft` (created empty by the user).

## Goal

Run Minecraft servers of any version and loader (vanilla, Paper, Fabric, Forge, NeoForge) and
modpacks (Modrinth, CurseForge) in the server manager, without hand-installing each one. The user
wants every server in Docker: the new ones first, probably the old (systemd) ones later.

## Decision (2026-11-22): itzg/minecraft-server as the runtime

`itzg/minecraft-server` (github.com/itzg/docker-minecraft-server, Apache-2.0, very active) runs each
server: `TYPE`/`VERSION`/loader env, `/data` = the server folder, Java chosen by the image tag. No own
image for now: the shared settings go in the manager's `deploy/games/compose.yml`. A thin
`FROM itzg/minecraft-server` image here only if needed later (e.g. to bundle ServerManagerAPI).

So this repo holds: test scripts per loader/modpack, docs, and the migration guide for existing
servers. Fallback if itzg ever doesn't fit: an own installer (`install.sh TYPE MC_VERSION
[LOADER_VERSION]` from the official sources, writing `.start.sh`), runtime `game-java` as today.

## Tested 2026-11-22 (Fabric 1.21.1, `itzg/minecraft-server:java21`, arm64)

Behind the real `server-manager/deploy/games/entrypoint.sh` with the `x-game` options (user 0 then
`GAME_UID` 1000, `read_only`, `/tmp` tmpfs, caps dropped, `no-new-privileges`), command
`/image/scripts/start`, `STOP_COMMAND=stop`:

- Starts as uid 1000 with no root step (`/image/scripts/start` only does usermod/chown/gosu as root),
  ready in 15s including the Fabric install. The image has bash and setpriv; user `minecraft`
  (uid 1000, home `/data`).
- Console lines from the manager's FIFO reach the server (`list` answered in `last.log`).
- `stop` from the FIFO: world saved, exit 0 in ~1s. `docker stop`: saved, exit 0 in 0.6s.
- `last.log` has all the output; the `Done (` healthcheck of `game-mc-fk` works as is.
- `OVERRIDE_SERVER_PROPERTIES=false`: `server.properties` is created from env once, then left alone
  (a changed `MOTD` on restart didn't touch it).
- Files are group writable (664/775), what the manager's ACLs need.
- With `FABRIC_LOADER_VERSION` left at `LATEST`, every start asks meta.fabricmc.net: offline, the
  start fails. With the loader and launcher pinned, it starts offline in 6s.
- Harmless: mc-image-helper logs that netty can't run its native lib from `/tmp` (tmpfs is noexec),
  then falls back.

## Rules for a Minecraft service

- Command `["/image/scripts/start"]`, the manager's entrypoint as for every game, `STOP_COMMAND: stop`.
- Pin everything: `VERSION` and the loader/build (`FABRIC_LOADER_VERSION` + `FABRIC_LAUNCHER_VERSION`,
  `FORGE_VERSION`, `NEOFORGE_VERSION`, `PAPER_BUILD`, check the exact names in itzg's docs). Else each
  start needs the network and can upgrade the server (and the world) on its own. Pin the image too
  (a tag + digest, or a dated tag) once it works.
- Image tag by Minecraft version: `java8` (<= 1.16), `java17` (1.17 to 1.20.4), `java21` (1.20.5 to
  1.21.x), `java25` (newest; `latest` = 25). Check Mojang's `javaVersion.majorVersion` when unsure.
- `EULA: "TRUE"` (the user accepts it per server), `MEMORY`.
- `OVERRIDE_SERVER_PROPERTIES: "false"`: env says what is installed (type, versions, mods, modpack),
  the files (file manager) say how it plays. The user hasn't fully decided this split yet: confirm.
- Probably `ENABLE_RCON: "false"`: RCON is on by default and its password lands in
  `/data/.rcon-cli.env`, visible in the file manager; the manager doesn't use RCON for containers.
  Check what it changes (itzg's healthcheck and stop fall back to other means).
- Folder: `/opt/games/mc/<name>/server:/data`, owned by uid 1000 (`sudo install -d -o 1000 -g 1000
  -m 770`), then `sudo web-manager-perms --fix`.
- Put the shared settings in an `x-minecraft` anchor next to `x-game` in `deploy/games/compose.yml`.

## Still to test

1. Paper, Forge, NeoForge (Forge/NeoForge run through installer-generated args files), vanilla.
2. Modpacks: Modrinth (`TYPE=MODRINTH`, `MODRINTH_MODPACK`) and CurseForge (`TYPE=AUTO_CURSEFORGE`,
   needs `CF_API_KEY`, get one from the user). Mods by Modrinth ID (`MODRINTH_PROJECTS`).
3. ServerManagerAPI (`~/projects/stuff/ServerManagerAPI`, Players page): install it through
   `MODS`/`PLUGINS` (URLs) or by hand, and check its socket (`SERVER_MANAGER_API_SOCKET`, see
   `game-mc-fk`) works from the container.
4. Migration of an existing server folder (jar, world, `.start.sh`, mods): what itzg does with it,
   and a step-by-step guide (stop the unit, set `runtime` to docker, ...).
5. amd64 (tested on arm64 only), and `ENABLE_RCON=false`.
6. Test each case with the commands below, then `docker stop`, then an offline restart.

How it was tested (throwaway volumes, nothing in a repo):

```sh
docker run -d --name game-mc-t -u 0:0 --read-only --tmpfs /tmp --cap-drop ALL \
  --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add SETUID --cap-add SETGID \
  --security-opt no-new-privileges:true \
  -e SERVICE=mc@t -e GAME_UID=1000 -e GAME_GID=1000 -e GAME_GROUPS=1000 -e STOP_COMMAND=stop \
  -e EULA=TRUE -e TYPE=FABRIC -e VERSION=1.21.1 -e MEMORY=1G -e OVERRIDE_SERVER_PROPERTIES=false \
  -v ~/projects/stuff/server-manager/deploy/games/entrypoint.sh:/usr/local/bin/game-entrypoint:ro \
  -v mc-data:/data -v mc-run:/run/web-manager/mc@t -v mc-log:/var/log/web-manager/mc@t \
  --entrypoint bash itzg/minecraft-server:java21 /usr/local/bin/game-entrypoint /image/scripts/start
docker exec game-mc-t bash -c 'echo list > /run/web-manager/mc@t/socket'   # console
docker exec game-mc-t tail /var/log/web-manager/mc@t/last.log
```

Create the data volume owned by 1000 first (`chown 1000:1000`, `chmod 770`). Add
`--network none` for the offline restart.

## Context (read first)

- `~/projects/stuff/server-manager`: `deploy/games/compose.yml` (`game-mc-fk`, `game-beammp-example`),
  `deploy/games/entrypoint.sh`, `deploy/games/Dockerfile` (`game-java:<N>`, today's runtime),
  `deploy/host/opt/games/mc/` (systemd runtime: `.admin/wrapper.sh` runs each folder's `.start.sh`).
- `~/projects/stuff/docker-beammp` and `docker-nitrox`: the conventions of the game images, README
  "With the server manager".
- Lessons from BeamMP: test the console with a FIFO held open read-write, check the stop command
  really makes the process exit, pass `-t` to `docker stop` (Docker Desktop killed after ~3s).

## Then, in the server manager

Already agreed with the user (2026-11-22; still explain the edits first, commit there only when told):
the `x-minecraft` anchor and an example service in `deploy/games/compose.yml`, a section in
`SETUP.md` ("8. Game servers on Docker") and a paragraph in `README.md` ("Game servers on Docker"),
as was done for BeamMP. `mc` is already in `GAMES` of `deploy/host/perms.sh`. Whether `game-java`
and the systemd files can go once every server moved is for later.

## Workflow

- Explain the planned changes and wait for approval before editing (global CLAUDE.md).
- Commit in steps (`feat:`, `fix:`, `chore:`), never push.
