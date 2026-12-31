#!/usr/bin/env bash
# Installs, configures and enables the AudioMuse-AI plugin in a Navidrome container.
# Run on the Docker host that runs Navidrome:
#   AUDIOMUSE_URL=http://<audiomuse-host>:8000 bash install-navidrome-plugin.sh
set -euo pipefail

CONTAINER=${NAVIDROME_CONTAINER:-navidrome}
URL=${AUDIOMUSE_URL:?set AUDIOMUSE_URL, e.g. http://10.11.12.3:8000}
VERSION=v12
SHA256=da8512c4f3b2d3a58fea611e3ab36c7ad53e7ddc7c9d9b16231101ae98809ed8

die() { echo "ERROR: $*" >&2; exit 1; }
nd() { docker exec -i "$CONTAINER" /app/navidrome plugin "$@"; }

env_of=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CONTAINER")
grep -qix 'ND_PLUGINS_ENABLED=true' <<<"$env_of" || die "set ND_PLUGINS_ENABLED=true on $CONTAINER first"
grep -q '^ND_AGENTS=.*audiomuseai' <<<"$env_of" || die "add audiomuseai to the front of ND_AGENTS on $CONTAINER first"

# Without this, a wrong URL only shows up later as empty Instant Mixes.
curl -fsSk -m 10 -o /dev/null "$URL/api/health" || die "cannot reach AudioMuse-AI at $URL"

token=${AUDIOMUSE_API_TOKEN:-}
if [[ -z ${AUDIOMUSE_API_TOKEN+set} ]]; then
    read -rsp "AudioMuse-AI API token (Enter if login is disabled): " token
    echo
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/audiomuseai.ndp" \
    "https://github.com/NeptuneHub/AudioMuse-AI-NV-plugin/releases/download/$VERSION/audiomuseai.ndp"
echo "$SHA256  $tmp/audiomuseai.ndp" | sha256sum -c --quiet || die "checksum mismatch"

docker exec "$CONTAINER" mkdir -p /data/plugins
docker cp "$tmp/audiomuseai.ndp" "$CONTAINER:/data/plugins/audiomuseai.ndp"

esc() { local s=${1//\\/\\\\}; printf '%s' "${s//\"/\\\"}"; }
nd rescan
# The token goes in on stdin, so it never appears in the host's process list.
printf '{"apiUrl":"%s","apiToken":"%s"}' "$(esc "$URL")" "$(esc "$token")" \
    | nd edit audiomuseai --config-file -
nd enable audiomuseai

# The running server only picks up changes made from the command line after a restart.
docker restart "$CONTAINER" >/dev/null
echo "Done. AudioMuse-AI plugin $VERSION is installed and enabled in $CONTAINER."
