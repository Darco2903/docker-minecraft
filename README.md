# Minecraft servers on Docker

Minecraft servers of any version and loader (vanilla, Paper, Fabric, Forge, NeoForge) and modpacks
(Modrinth, CurseForge), run by the server manager in Docker with
[`itzg/minecraft-server`](https://github.com/itzg/docker-minecraft-server) (Apache-2.0).

There is no image of this repo: itzg's installs the server from its environment (`TYPE`, `VERSION`,
the loader and its version), `/data` is the server folder and the tag picks Java. This repo has:

- the rules for a Minecraft service in the manager's `deploy/games/compose.yml` (below),
- the tests of itzg behind the manager's entrypoint, per loader and modpack (`test/`),
- the guide to move a systemd server to Docker ([MIGRATION.md](MIGRATION.md)).

## With the server manager

Each server is a service of `deploy/games/compose.yml` in the server manager, on the `x-minecraft`
anchor: the manager's entrypoint (`x-game`) with itzg's `/image/scripts/start` as the command, and
the `Done (` healthcheck. `game-mc-example` there is the model:

```yaml
  game-mc-example:
    <<: *minecraft
    image: itzg/minecraft-server:2026.11.0-java21
    container_name: game-mc-example
    environment:
      <<: *minecraft-env
      SERVICE: mc@example
      SERVER_MANAGER_API_SOCKET: /run/web-manager/mc@example/api.sock
      GAME_UID: "1000" # minecraft in the image
      GAME_GID: "1025" # game-manager
      GAME_GROUPS: "1025,1000"
      EULA: "TRUE" # https://aka.ms/MinecraftEULA, accepted for this server
      TYPE: FABRIC
      VERSION: "1.21.1"
      FABRIC_LOADER_VERSION: "0.20.1"
      FABRIC_LAUNCHER_VERSION: "1.1.2"
      MEMORY: 2G
    # server-port of server.properties, one per server
    ports:
      - "25565:25565/tcp"
    volumes:
      - *entrypoint
      # The folder of the file manager: the whole server
      - /opt/games/mc/example/server:/data
      - /run/web-manager/mc@example:/run/web-manager/mc@example
      - /var/log/web-manager/mc@example:/var/log/web-manager/mc@example
```

Then create the folder and the container:

```sh
sudo install -d -o 1000 -g 1000 -m 770 /opt/games/mc/example/server
sudo web-manager-perms --fix
docker compose -f deploy/games/compose.yml create game-mc-example
```

and add the server in the Admin page with the `docker` runtime. The first start installs the
server (here 15 s for vanilla, 40 s for Forge and NeoForge), the next ones only check it.

## Rules for a service

- **Command** `["/image/scripts/start"]` behind the manager's entrypoint, `STOP_COMMAND: stop`, as
  in `x-minecraft`. itzg's start only changes user when it runs as root: the manager's entrypoint
  already switched to `GAME_UID`.
- **Pin everything**, else each start asks the network for the newest version, fails offline, and
  can upgrade the server (and its world) on its own:

  | `TYPE`     | Pin                                                    |
  | ---------- | ------------------------------------------------------ |
  | `VANILLA`  | `VERSION`                                              |
  | `PAPER`    | `VERSION`, `PAPER_BUILD`, then `PAPER_CUSTOM_JAR` (below) |
  | `FABRIC`   | `VERSION`, `FABRIC_LOADER_VERSION`, `FABRIC_LAUNCHER_VERSION` |
  | `FORGE`    | `VERSION`, `FORGE_VERSION`                             |
  | `NEOFORGE` | `VERSION`, `NEOFORGE_VERSION`                          |
  | `CUSTOM`   | the jar, `CUSTOM_SERVER=/data/<jar>`                   |

  Modpacks and `MODRINTH_PROJECTS` ask the network at every start even pinned, see
  [Mods, plugins and modpacks](#mods-plugins-and-modpacks).
- **Image**: a release tag of itzg, `<release>-java<N>` (`2026.11.0-java21`), not `java21` which
  follows their main branch. Java by Minecraft version (`javaVersion.majorVersion` in Mojang's
  version JSON when unsure):

  | Minecraft      | Tag        |
  | -------------- | ---------- |
  | up to 1.16.5   | `-java8`   |
  | 1.17 to 1.20.4 | `-java17`  |
  | 1.20.5 to 1.21.x | `-java21` |
  | 26.x (newest)  | `-java25`  |

  `-java17` is still Ubuntu 20.04: its `setpriv` refuses `--inh-caps=-all`, which the manager's
  entrypoint no longer uses (server-manager `ff83dc3`).
- **`EULA: "TRUE"`** in each service: you accept it per server.
- **`MEMORY`**: the heap (`-Xms` and `-Xmx`). Extra JVM flags in `JVM_OPTS`.
- **`OVERRIDE_SERVER_PROPERTIES: "false"`** (in `x-minecraft-env`): `server.properties` is created
  from the environment once (`MOTD`, `DIFFICULTY`...), then left to the file manager. The
  environment says what is installed (type, versions, mods, modpack), the files how it plays.
  itzg still writes `enable-rcon` into it.
- **`ENABLE_RCON: "false"`** (in `x-minecraft-env`): else RCON listens and its password lands in
  `/data/.rcon-cli.env`, visible in the file manager. The manager doesn't use it: the console is
  the FIFO, the healthcheck reads `last.log`, the stop is `stop` on the console.
- **User**: uid 1000 (`minecraft` in the image) for a new server, `GAME_GID` game-manager (1025).
  A moved server keeps its own user, see [MIGRATION.md](MIGRATION.md).
- **Folder** `/opt/games/mc/<name>/server:/data`, owned by `GAME_UID`, then
  `sudo web-manager-perms --fix`.

## Mods, plugins and modpacks

| Install                                        | Network at each start                       |
| ---------------------------------------------- | ------------------------------------------- |
| A pinned `TYPE` (table above)                  | No                                          |
| `TYPE=PAPER` with `PAPER_BUILD`, itzg 2026.11.0 | Yes: fill.papermc.io                       |
| `TYPE=PAPER` with `PAPER_CUSTOM_JAR`           | No                                          |
| Mods or plugins put in `mods/` or `plugins/`   | No                                          |
| `MODRINTH_PROJECTS` (even `slug:version-id`)   | Yes: api.modrinth.com, else the start fails |
| `TYPE=MODRINTH` (even with `MODRINTH_VERSION`) | Yes                                         |
| `TYPE=AUTO_CURSEFORGE` (even with `CF_FILE_ID`) | Yes: api.curseforge.com                    |

So a server that must start without the network installs once, then drops the network part:

- **Paper**: after the first start, `PAPER_CUSTOM_JAR: /data/paper-<version>-<build>.jar`, the jar
  it downloaded, in place of `PAPER_BUILD`. itzg's main branch (mc-image-helper 1.78.3) no longer
  asks with `PAPER_BUILD`: check again with the next release.

- **`MODRINTH_PROJECTS`**: remove the variable after the first start. The mods stay in `mods/`,
  itzg only manages them while it is set.
- **Modrinth modpack**: after the first start, switch to the `TYPE` it installed with those
  versions. For Fabric, `.fabric-manifest.json` has them (`"origin": {"game": "1.21.1", "loader":
  "0.16.2", "installer": "1.1.2"}`): `TYPE=FABRIC`, `VERSION`, `FABRIC_LOADER_VERSION`,
  `FABRIC_LAUNCHER_VERSION`. The mods and configs of the pack stay. Tested with a Fabric pack only.
- **CurseForge modpack**: the same, from `TYPE=AUTO_CURSEFORGE` with `CF_SLUG` and `CF_FILE_ID`
  (the file id is in the log: `Processing modpack ... @ <project>:<file>`). Tested with a Fabric
  pack only. It needs `CF_API_KEY`, an API key from console.curseforge.com (`$2a$10$...`, not an
  upload token, refused with 403). In compose, `$` starts a variable: single quotes around it in
  the `.env` compose reads, or `CF_API_KEY_FILE` (not tested). itzg leaves out known client mods;
  a mod that still breaks the server (a client mod whose library was left out) goes in
  `CF_EXCLUDE_MODS` (slugs or ids, comma separated).

Updating then means putting the modpack variables back for one start.

Mods by hand go in `mods/` (Fabric, Forge, NeoForge) or `plugins/` (Paper) with the file manager,
`.jar` files needing `SERVER_ADMIN`.

## ServerManagerAPI

The mod or plugin of the Players page (`ServerManagerAPI` repo). Its jars are for 1.20.1, so
`-java17`:

- Fabric: `ServerManagerAPI-fabric-1.20.1-<v>.jar` in `mods/`, with Fabric API (in `mods/`, or
  `MODRINTH_PROJECTS: fabric-api:<version id>` for one start).
- Forge: `ServerManagerAPI-forge-1.20.1-<v>.jar` in `mods/`. Paper: the bukkit jar in `plugins/`.
  Only the Fabric jar was tested in a container.
- `SERVER_MANAGER_API_SOCKET: /run/web-manager/mc@<name>/api.sock` in the service, the path the
  manager reads. The socket is created mode 660 with the group `GAME_GID`, game-manager, about a
  second after `Done (`: the container is healthy just before the Players page answers.

Tested from inside the container (`/v1/ping`, then `/v1/status` with the token), not yet from the
manager on a Linux host.

## Tests

`test/cases.sh` runs each case with `test/case.sh`: a throwaway container and volumes named
`mctest-<case>`, behind the manager's `entrypoint.sh` with the options of `x-game`. Each phase
waits for `Done (` in `last.log`, sends `list` through the console FIFO and checks the answer,
then `docker stop -t 120` and checks the world was saved and the exit code 0. Then an offline
restart with `--network none`.

```sh
test/cases.sh                  # all, in parallel
test/cases.sh paper api        # some
test/clean.sh                  # remove the containers and volumes
```

It needs Docker and the `server-manager` and `ServerManagerAPI` repos next to this one (else
`ENTRYPOINT` and `SMAPI_OUT`, see `test/case.sh`).

Tested 2026-11-23 with itzg `2026.11.0`, on arm64 (Docker Desktop) and amd64 (emulated), all with
`ENABLE_RCON=false`. Every case: ready, `list` answered, saved and exit 0 on `docker stop`.

| Case                | Server                                                  | Offline restart             |
| ------------------- | ------------------------------------------------------- | --------------------------- |
| `vanilla`           | 1.21.1                                                  | ✅                          |
| `fabric`            | 1.21.1, loader 0.20.1, launcher 1.1.2                   | ✅                          |
| `paper`             | 1.21.1, build 133                                       | ✅ with `PAPER_CUSTOM_JAR`   |
| `forge`             | 1.21.1, Forge 52.1.20                                   | ✅                          |
| `neoforge`          | 1.21.1, NeoForge 21.1.267                               | ✅                          |
| `modrinth`          | the `adrenaserver` pack, version pinned                 | ✅ once switched to `FABRIC` |
| `api`               | Fabric 1.20.1 (`-java17`), Fabric API, ServerManagerAPI | ✅ without `MODRINTH_PROJECTS` |
| `migration-vanilla` | an old folder, `TYPE=VANILLA`                           | ✅                          |
| `migration-custom`  | an old folder, `TYPE=CUSTOM` with its own jar           | ✅                          |
| `migration-uid`     | an old folder, run as uid 1001                          | ✅                          |
| `amd64`             | 1.21.1 on `linux/amd64`                                 | ✅                          |
| `curseforge`        | a Fabric pack, file pinned (`-java25`)                  | ✅ once switched to `FABRIC` |

`docker stop` takes 1 to 4 s: the entrypoint sends `stop`, the server saves and exits.

Harmless in the logs:

- `/tmp/libnetty_...so exists but cannot be executed`: `/tmp` is a `noexec` tmpfs, mc-image-helper
  falls back to Java.
- `rm: cannot remove '/root/.rcon-cli.env'` with a `GAME_UID` other than 1000: that user has no
  home in the image.
- Offline: `Failed to request yggdrasil public key`, `Could not determine local host name`.

## License

This repo's files are under the MIT license (`LICENSE`). The servers run in
`itzg/minecraft-server`, Apache-2.0, which downloads Minecraft and the loaders from their official
sources: nothing of them is in this repo.
