#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
COMPOSE_PROJECT_NAME="hermuse-smoke-$(date +%s)-$$"
export COMPOSE_PROJECT_NAME
export HERMES_DATA_VOLUME="${COMPOSE_PROJECT_NAME}-data"
export TAILSCALE_STATE_VOLUME="${COMPOSE_PROJECT_NAME}-tailscale-state"
export HERMUSE_RELAY_DB_VOLUME="${COMPOSE_PROJECT_NAME}-relay-db"
export HERMES_REVISION=130b8f2c5dbca93a81aa396dd2ba44420d78f6f0
export HERMES_IMAGE="${COMPOSE_PROJECT_NAME}-hermes:local"
export HERMUSE_WEB_IMAGE="${COMPOSE_PROJECT_NAME}-web:local"
export HERMUSE_RELAY_ORIGIN=https://app.example.invalid
export HERMUSE_RELAY_DASHBOARD_PORT=8788
export HERMUSE_RELAY_DASHBOARD_ORIGIN=http://relay:8788
export HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL=http://hermes:9119
export HERMUSE_RELAY_ADMIN_TOKEN=smoke-only-admin-token
export HERMES_DASHBOARD_BASIC_AUTH_USERNAME=smoke-user
export HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=smoke-only-password
unset TS_AUTHKEY CLOUDFLARE_TUNNEL_TOKEN

compose() {
  docker compose -f compose.yaml "$@"
}

cleanup() {
  compose down --remove-orphans >/dev/null 2>&1 || true
  docker volume rm "$HERMES_DATA_VOLUME" >/dev/null 2>&1 || true
  docker volume rm "$TAILSCALE_STATE_VOLUME" >/dev/null 2>&1 || true
  docker volume rm "$HERMUSE_RELAY_DB_VOLUME" >/dev/null 2>&1 || true
}
trap cleanup EXIT HUP INT TERM

compose config --quiet
echo 'compose config: PASS'
if docker image inspect "$HERMES_IMAGE" >/dev/null 2>&1; then
  echo "expected unused Hermes image tag before first up: $HERMES_IMAGE" >&2
  exit 1
fi
echo 'Hermes image tag is absent before first up'
compose up -d --build --scale tailscale=0
echo 'Tailscale disabled for offline API smoke'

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

wait_for_gateway_running() {
  stage=$1
  gateway_status=
  gateway_state=
  attempt=0
  while [ "$attempt" -lt 60 ]; do
    gateway_status=$(compose exec -T hermes /command/s6-svstat -o up \
      /run/service/gateway-default 2>/dev/null || true)
    gateway_state=$(compose exec -T hermes python3 -c \
      "import json; print(json.load(open('/opt/data/gateway_state.json')).get('gateway_state', ''))" \
      2>/dev/null || true)
    if [ "$gateway_status" = true ] && [ "$gateway_state" = running ]; then
      return 0
    fi
    attempt=$((attempt + 1))
    sleep 1
  done
  compose logs --no-color hermes
  echo "Hermes gateway scheduler did not reach running after $stage (s6=$gateway_status, state=$gateway_state)" >&2
  return 1
}

wait_for_gateway_running 'first boot'
echo 'first-boot Hermes gateway scheduler: running'
relay_uid=$(compose exec -T relay id -u)
[ "$relay_uid" = 65532 ]
compose exec -T relay sh -c 'test -w /var/lib/hermuse-relay'
relay_db_mode=$(compose exec -T relay stat -c %a /var/lib/hermuse-relay)
[ "$relay_db_mode" = 700 ]
echo 'Relay registry volume writable by its runtime user: PASS'

api_output=$(compose exec -T -e HERMUSE_RELAY_ORIGIN="$HERMUSE_RELAY_ORIGIN" \
  -e HERMUSE_RELAY_DASHBOARD_ORIGIN="$HERMUSE_RELAY_DASHBOARD_ORIGIN" \
  -e HERMUSE_RELAY_ADMIN_TOKEN="$HERMUSE_RELAY_ADMIN_TOKEN" \
  hermes python3 - < tool/docker/smoke-api.py)
printf '%s\n' "$api_output"
upstream_id=$(printf '%s\n' "$api_output" | sed -n 's/^upstream_id=//p')
[ -n "$upstream_id" ]
compose up -d --force-recreate relay >/dev/null
api_output=$(compose exec -T -e HERMUSE_RELAY_ORIGIN="$HERMUSE_RELAY_ORIGIN" \
  -e HERMUSE_RELAY_DASHBOARD_ORIGIN="$HERMUSE_RELAY_DASHBOARD_ORIGIN" \
  -e HERMUSE_RELAY_ADMIN_TOKEN="$HERMUSE_RELAY_ADMIN_TOKEN" \
  -e EXPECTED_UPSTREAM_ID="$upstream_id" \
  hermes python3 - < tool/docker/smoke-api.py)
printf '%s\n' "$api_output"
echo 'Relay registry ID survives container recreation with auth and WebSocket: PASS'
compose logs --no-color hermes-init | grep -Fq 'Installed and enabled Hermuse plugin and jobs'
compose exec -T hermes sh -c 'test -f /opt/data/plugins/hermuse/plugin.yaml && test -f /opt/data/.hermuse-compose-bootstrap-v1'

compose exec -T hermes python3 -c \
  "from pathlib import Path; p=Path('/opt/data/hermuse/.compose-smoke'); p.parent.mkdir(parents=True, exist_ok=True); p.write_text('volume-persisted')"
plugin_manifest_before=$(compose exec -T hermes sha256sum /opt/data/plugins/hermuse/plugin.yaml | awk '{print $1}')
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
wait_for_gateway_running 'restart'
compose exec -T hermes python3 -c \
  "from pathlib import Path; assert Path('/opt/data/hermuse/.compose-smoke').read_text() == 'volume-persisted'"
plugin_manifest_after=$(compose exec -T hermes sha256sum /opt/data/plugins/hermuse/plugin.yaml | awk '{print $1}')
[ "$plugin_manifest_before" = "$plugin_manifest_after" ]
echo 'named volume persistence and non-destructive plugin restart: PASS'

compose stop hermes >/dev/null
compose run --rm --no-deps --entrypoint python3 hermes-init \
  -c "import json; from pathlib import Path; Path('/opt/data/gateway_state.json').write_text(json.dumps({'gateway_state':'stopped'}))" \
  >/dev/null
compose run --rm --no-deps hermes-init >/dev/null
compose up -d hermes >/dev/null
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
    echo "Hermes did not recover while preserving a stopped gateway (last status: $health)" >&2
    exit 1
  fi
  sleep 2
done
gateway_status=$(compose exec -T hermes /command/s6-svstat -o up /run/service/gateway-default)
[ "$gateway_status" = false ]
compose exec -T hermes python3 -c \
  "import json; assert json.load(open('/opt/data/gateway_state.json'))['gateway_state'] == 'stopped'"
plugin_manifest_after=$(compose exec -T hermes sha256sum /opt/data/plugins/hermuse/plugin.yaml | awk '{print $1}')
[ "$plugin_manifest_before" = "$plugin_manifest_after" ]
echo 'existing stopped gateway state is preserved on restart: PASS'

ports=$(compose config --format json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(sum(len(s.get("ports", [])) for s in d["services"].values()))')
[ "$ports" = 0 ]
echo 'host-published ports: none'
