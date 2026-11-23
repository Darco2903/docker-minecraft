#!/bin/bash
# PREP of the migration cases: a server folder like the systemd ones (server.jar, .start.sh, its
# own server.properties), with a world created by running the jar once. Run in /data of the image.
set -euo pipefail
version=${1:-1.21.1}

meta=$(curl -fsSL https://piston-meta.mojang.com/mc/game/version_manifest_v2.json |
    jq -r --arg v "$version" '.versions[] | select(.id == $v) | .url')
curl -fsSL -o server.jar "$(curl -fsSL "$meta" | jq -r .downloads.server.url)"
# The java path of the hosts' .start.sh: itzg doesn't use the script
printf '#!/bin/bash\nexec /usr/lib/jvm/java-21-openjdk-amd64/bin/java -Xms1G -Xmx1G -jar server.jar nogui\n' > .start.sh
chmod 755 .start.sh
echo eula=true > eula.txt
printf 'level-name=fkworld\nmotd=Old systemd server\nserver-port=25580\n' > server.properties
# Once, until the world is created, then stop
{ until grep -q 'Done (' logs/latest.log 2>/dev/null; do sleep 1; done; echo stop; } | java -Xmx1G -jar server.jar nogui
