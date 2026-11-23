# docker-minecraft: brief for the session that continues it

Brief written 2026-11-22 (after docker-beammp), status updated 2026-11-23 (below).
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
  start needs the network and can upgrade the server (and the world) on its own. Pin the image too:
  an itzg release tag, `2026.11.0-java21`, not `java21`.
- Image tag by Minecraft version: `java8` (<= 1.16), `java17` (1.17 to 1.20.4), `java21` (1.20.5 to
  1.21.x), `java25` (newest; `latest` = 25). Check Mojang's `javaVersion.majorVersion` when unsure.
- `EULA: "TRUE"` (the user accepts it per server), `MEMORY`.
- `OVERRIDE_SERVER_PROPERTIES: "false"`: env says what is installed (type, versions, mods, modpack),
  the files (file manager) say how it plays. Confirmed by the user 2026-11-23.
- `ENABLE_RCON: "false"`: RCON is on by default and its password lands in `/data/.rcon-cli.env`,
  visible in the file manager; the manager doesn't use RCON for containers. Tested: nothing breaks.
- Folder: `/opt/games/mc/<name>/server:/data`, owned by uid 1000 (`sudo install -d -o 1000 -g 1000
  -m 770`), then `sudo web-manager-perms --fix`.
- Put the shared settings in an `x-minecraft` anchor next to `x-game` in `deploy/games/compose.yml`.

## Status (2026-11-23)

Built: `test/` (`cases.sh` runs every case with `case.sh`, `clean.sh` removes them), `README.md`
(the rules, the pins, what needs the network at start, ServerManagerAPI, the results),
`MIGRATION.md`. Read the README first: it supersedes the rules above where they differ.

Tested with itzg `2026.11.0` (arm64, amd64 emulated), all with `ENABLE_RCON=false`: vanilla, Fabric,
Paper, Forge, NeoForge, a Modrinth pack, ServerManagerAPI (Fabric 1.20.1, `-java17`, socket from
inside the container), migration of an old folder (`TYPE=VANILLA`, `TYPE=CUSTOM`, as uid 1001),
online then offline. Found:

- `-java17` is Ubuntu 20.04: its setpriv refused `--inh-caps=-all`, fixed in the manager's
  entrypoint (server-manager `ff83dc3`, the caps listed by name).
- Need the network at every start even pinned: a Modrinth pack, `MODRINTH_PROJECTS`, Paper's
  `PAPER_BUILD` with itzg 2026.11.0 (not their main branch). The README has the offline way.
- ServerManagerAPI opens its socket ~1 s after `Done (`.
- An empty named volume gets the image's `/data` (owner 1000) on mount: `case.sh` mounts `nocopy`.

Still open:

1. CurseForge: the key in `.env` is refused (403). It looks like an upload token (UUID); itzg needs
   an API key from console.curseforge.com (`$2a$10$...`). Then `CF_SLUG=<pack> test/cases.sh curseforge`.
2. ServerManagerAPI from the manager on the Linux host (Docker Desktop can't share Unix sockets).
3. Migration of a Forge/NeoForge folder, and going back to systemd.
4. Paper with `PAPER_BUILD` offline again with the next itzg release; amd64 on a real host.

## Context (read first)

- `~/projects/stuff/server-manager`: `deploy/games/compose.yml` (`game-mc-fk`, `game-beammp-example`),
  `deploy/games/entrypoint.sh`, `deploy/games/Dockerfile` (`game-java:<N>`, today's runtime),
  `deploy/host/opt/games/mc/` (systemd runtime: `.admin/wrapper.sh` runs each folder's `.start.sh`).
- `~/projects/stuff/docker-beammp` and `docker-nitrox`: the conventions of the game images, README
  "With the server manager".
- Lessons from BeamMP: test the console with a FIFO held open read-write, check the stop command
  really makes the process exit, pass `-t` to `docker stop` (Docker Desktop killed after ~3s).

## Then, in the server manager (done 2026-11-23, see its git log)

Already agreed with the user (2026-11-22; still explain the edits first, commit there only when told):
the `x-minecraft` anchor and an example service in `deploy/games/compose.yml`, a section in
`SETUP.md` ("8. Game servers on Docker") and a paragraph in `README.md` ("Game servers on Docker"),
as was done for BeamMP. `mc` is already in `GAMES` of `deploy/host/perms.sh`. Whether `game-java`
and the systemd files can go once every server moved is for later.

## Workflow

- Explain the planned changes and wait for approval before editing (global CLAUDE.md).
- Commit in steps (`feat:`, `fix:`, `chore:`), never push.
