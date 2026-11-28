#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
COMPOSE_PROJECT_NAME="hermuse-smoke-$(date +%s)-$$"
export COMPOSE_PROJECT_NAME
export HERMES_DATA_VOLUME="${COMPOSE_PROJECT_NAME}-data"
export HERMES_REVISION=130b8f2c5dbca93a81aa396dd2ba44420d78f6f0
export HERMES_IMAGE="${COMPOSE_PROJECT_NAME}-hermes:local"
export HERMUSE_WEB_IMAGE="${COMPOSE_PROJECT_NAME}-web:local"
export HERMUSE_RELAY_ORIGIN=https://app.example.invalid
export HERMUSE_RELAY_ADMIN_TOKEN=smoke-only-admin-token
export CLOUDFLARE_TUNNEL_TOKEN=smoke-only-not-used
export HERMES_DASHBOARD_BASIC_AUTH_USERNAME=smoke-user
export HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=smoke-only-password

compose() {
  docker compose -f compose.yaml "$@"
}

cleanup() {
  compose down --remove-orphans >/dev/null 2>&1 || true
  docker volume rm "$HERMES_DATA_VOLUME" >/dev/null 2>&1 || true
}
trap cleanup EXIT HUP INT TERM

compose config --quiet
echo 'compose config: PASS'
docker compose -f compose.yaml -f compose.agent-computer.yaml config --format json |
  python3 -c 'import json,sys; s=json.load(sys.stdin)["services"]; sockets=lambda n:[v for v in s[n].get("volumes",[]) if v.get("target")=="/var/run/docker.sock"]; assert len(sockets("hermes")) == 1 and not sockets("relay")'
echo 'agent-computer override: Docker socket mounted only to Hermes'
if docker image inspect "$HERMES_IMAGE" >/dev/null 2>&1; then
  echo "expected unused Hermes image tag before first up: $HERMES_IMAGE" >&2
  exit 1
fi
echo 'Hermes image tag is absent before first up'
compose up -d --build --scale cloudflared=0

container=$(compose ps -q hermes)
attempt=0
while [ "$attempt" -lt 180 ]; do
  health=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$container")
  if [ "$health" = healthy ]; then
    break
  fi
  attempt=$((attempt + 1))
  if [ "$attempt" -eq 180 ]; then
    compose logs --no-color hermes relay hermes-init
    echo "Hermes did not become healthy (last status: $health)" >&2
    exit 1
  fi
  sleep 2
done

compose exec -T -e HERMUSE_RELAY_ORIGIN="$HERMUSE_RELAY_ORIGIN" \
  -e HERMUSE_RELAY_ADMIN_TOKEN="$HERMUSE_RELAY_ADMIN_TOKEN" \
  hermes python3 - < tool/docker/smoke-api.py
compose logs --no-color hermes-init | rg -q 'Installed and enabled Hermuse plugin and jobs'
compose exec -T hermes sh -c 'test -f /opt/data/plugins/hermuse/plugin.yaml && test -f /opt/data/.hermuse-compose-bootstrap-v1'

compose exec -T hermes python3 -c \
  "from pathlib import Path; p=Path('/opt/data/hermuse/.compose-smoke'); p.parent.mkdir(parents=True, exist_ok=True); p.write_text('volume-persisted')"
plugin_manifest_before=$(compose exec -T hermes sha256sum /opt/data/plugins/hermuse/plugin.yaml | awk '{print $1}')
compose run --rm --no-deps hermes-init >/dev/null
compose restart hermes >/dev/null

container=$(compose ps -q hermes)
attempt=0
while [ "$attempt" -lt 90 ]; do
  health=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$container")
  if [ "$health" = healthy ]; then
    break
  fi
  attempt=$((attempt + 1))
  if [ "$attempt" -eq 90 ]; then
    compose logs --no-color hermes
    echo "Hermes did not recover after restart (last status: $health)" >&2
    exit 1
  fi
  sleep 2
done
compose exec -T hermes python3 -c \
  "from pathlib import Path; assert Path('/opt/data/hermuse/.compose-smoke').read_text() == 'volume-persisted'"
plugin_manifest_after=$(compose exec -T hermes sha256sum /opt/data/plugins/hermuse/plugin.yaml | awk '{print $1}')
[ "$plugin_manifest_before" = "$plugin_manifest_after" ]
echo 'named volume persistence and non-destructive plugin restart: PASS'

ports=$(compose config --format json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(sum(len(s.get("ports", [])) for s in d["services"].values()))')
[ "$ports" = 0 ]
echo 'host-published ports: none'
