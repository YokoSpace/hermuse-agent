#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT HUP INT TERM

export COMPOSE_PROJECT_NAME=hermuse-compose-test
export HERMES_REVISION=130b8f2c5dbca93a81aa396dd2ba44420d78f6f0
export HERMES_IMAGE=hermuse-hermes-agent:compose-test
export HERMUSE_WEB_IMAGE=hermuse-web:compose-test
export HERMES_DATA_VOLUME=hermuse-compose-test-data
export HERMUSE_RELAY_ORIGIN=https://app.example.invalid
export HERMUSE_RELAY_ADMIN_TOKEN=compose-test-only
export CLOUDFLARE_TUNNEL_TOKEN=compose-test-only
export HERMES_DASHBOARD_BASIC_AUTH_USERNAME=compose-test
export HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=compose-test-only

docker compose --env-file /dev/null -f compose.yaml config --format json > "$temporary/default.json"
docker compose --env-file /dev/null -f compose.yaml -f compose.agent-computer.yaml \
  config --format json > "$temporary/computer.json"

python3 - "$temporary/default.json" "$temporary/computer.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    default = json.load(file)
with open(sys.argv[2], encoding="utf-8") as file:
    computer = json.load(file)


def networks(service):
    value = service.get("networks", {})
    return set(value if isinstance(value, list) else value.keys())


def targets(service):
    return {volume.get("target") for volume in service.get("volumes", [])}


services = default["services"]
assert {"hermes-init", "hermes", "relay", "cloudflared"} <= services.keys()
assert services["hermes-init"]["image"] == services["hermes"]["image"]
assert services["hermes"].get("build")
assert networks(services["hermes"]) == {"backend"}
assert networks(services["relay"]) == {"edge", "backend"}
assert networks(services["cloudflared"]) == {"edge"}
assert services["relay"]["environment"]["HERMUSE_RELAY_UPSTREAMS"] == "http://hermes:9119"
assert any(v.get("type") == "volume" and v.get("target") == "/opt/data"
           for v in services["hermes"]["volumes"])
assert all(not service.get("ports") for service in services.values())
assert not any("/var/run/docker.sock" in targets(service)
               for service in services.values())
assert services["cloudflared"]["image"] == (
    "cloudflare/cloudflared:2026.11.2@sha256:"
    "55c7e3e8d89d5e8d20b75a82f3602cbf98e06db406e73e282073cfdc5a9a3af6"
)

computer_services = computer["services"]
assert "/var/run/docker.sock" in targets(computer_services["hermes"])
assert "/var/run/docker.sock" not in targets(computer_services["relay"])

with open(".dockerignore", encoding="utf-8") as file:
    dockerignore = {line.strip() for line in file}
assert {".env", ".env.*", "!.env.example", "backups/"} <= dockerignore
PY

git check-ignore -q .env
git check-ignore -q backups/hermes-data-test.tar.gz
if git check-ignore -q .env.example; then
  echo '.env.example must remain trackable' >&2
  exit 1
fi

echo 'Compose topology and credential ignore rules: PASS'
