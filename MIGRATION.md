# Moving a systemd Minecraft server to Docker

A server of `/opt/games/mc/<name>` run by its `mc@<name>` unit (`.admin/wrapper.sh` runs its
`.start.sh`) moves to a container of `itzg/minecraft-server` on the same folder. The world,
`server.properties`, the mods and the configs stay where they are; itzg adds its own files next to
them. Tested with `test/cases.sh migration-vanilla migration-custom migration-uid`: an old folder
(`server.jar`, `.start.sh`, its own `level-name`, `motd` and `server-port`) started by itzg kept
its world and all three settings.

`mc@fk` is the example below. Replace `fk` with the server's name.

## 1. What runs today

Read the server's `.start.sh` and folder:

- **The jar**: `server.jar` (vanilla), `paper-*.jar`, `fabric-server-*.jar`, `forge-*.jar` or
  Forge/NeoForge's `run.sh` with `libraries/.../unix_args.txt` (1.17 and later).
- **The versions**: Minecraft (the first lines of `logs/latest.log`: `Starting minecraft server
  version 1.21.1`), the loader (the jar's name, or `Loading Minecraft 1.21.1 with Fabric Loader
  0.16.2` in the log).
- **Java**: the path in `.start.sh`, `/usr/lib/jvm/java-21-...`. It must match the Minecraft
  version, see the tag table of the [README](README.md#rules-for-a-service).
- **The heap**: `-Xmx` (and `-Xms`) of `.start.sh`, other JVM flags.
- **The user**: `id mc-fk` (uid and its group), and `server-port` of `server.properties`.

Back the server up from the manager first (it must be stopped).

## 2. The service

Copy `game-mc-example` of `deploy/games/compose.yml` to `game-mc-fk` (the service and
`container_name`), then:

- `SERVICE: mc@fk`, the paths with `example`, `SERVER_MANAGER_API_SOCKET` with `mc@fk`.
- **The user stays**: `GAME_UID` the uid of `mc-fk`, `GAME_GID: "1025"` (game-manager),
  `GAME_GROUPS: "1025,<gid of mc-fk>"`, as the unit's `SupplementaryGroups`. No chown: the files
  are already its.
- **The image**: the tag of its Java version.
- **What to install**, one of:
  - The same `TYPE` with the installed versions, pinned (`VERSION`, the loader's version, see the
    README). itzg downloads its own jar (`minecraft_server.1.21.1.jar`,
    `fabric-server-mc.1.21.1-loader...jar`) next to the old one and runs it. Updating is then a
    change of the environment. The way to go for vanilla, Paper and Fabric. For Forge and
    NeoForge, itzg runs its own installer: give the exact Forge or NeoForge version (not tested
    on an old folder).
  - `TYPE: CUSTOM` with `CUSTOM_SERVER: /data/server.jar`: the old jar as is, nothing installed.
    For a single jar only (not Forge/NeoForge's `run.sh`).
- `MEMORY`: the `-Xmx` of `.start.sh`. Other flags in `JVM_OPTS`.
- `ports`: the `server-port` of `server.properties`, TCP.
- Keep `OVERRIDE_SERVER_PROPERTIES: "false"` (`x-minecraft-env`): `server.properties` stays as it
  is, except `enable-rcon=false` that itzg adds.

## 3. Switch

```sh
sudo systemctl stop mc@fk.service
docker compose -f deploy/games/compose.yml create game-mc-fk
```

Then switch the server to `docker` in the Admin page (it refuses while the server runs), and start
it from the manager. In the console or `last.log`: the same level (`Preparing level "..."`), the
same port, and the players and the world as before.

The unit's `toggle_ports.sh` is no longer used: Docker opens `ports:` while the container runs,
without ufw.

## 4. After

itzg's files are new in the folder: `.cache/`, `libraries/`, `versions/`, `.install-*.env`,
`.*-manifest.json` and its jar. `.start.sh` isn't used anymore. Once the server runs well with a
`TYPE` other than `CUSTOM`, the old jar can go.

The files the server writes are group writable (`umask 0002`), as with the unit. Run
`sudo web-manager-perms --fix` if the file manager can't change an old file.

## Going back

Stop the server, switch it back to `systemd` in the Admin page, start it. `.start.sh` and the old
jar are untouched (keep the jar until then), and itzg's files don't bother the unit. Not tested.
