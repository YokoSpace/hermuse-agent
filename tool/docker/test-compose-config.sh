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
export HERMUSE_RELAY_DB_VOLUME=hermuse-compose-test-relay-db
export HERMUSE_RELAY_ORIGIN=https://app.example.invalid
export HERMUSE_RELAY_ADMIN_TOKEN=compose-test-only
export HERMES_DASHBOARD_BASIC_AUTH_USERNAME=compose-test
export HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=compose-test-only
unset TS_AUTHKEY CLOUDFLARE_TUNNEL_TOKEN HERMUSE_RELAY_DASHBOARD_PORT \
  HERMUSE_RELAY_DASHBOARD_ORIGIN HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL \
  TS_SERVE_CONFIG

docker compose --env-file /dev/null -f compose.yaml config --format json > "$temporary/default.json"
if docker compose --env-file /dev/null -f compose.yaml -f compose.cloudflare.yaml \
  config --format json > "$temporary/cloudflare-missing-token.json" 2>&1; then
  echo 'Cloudflare Compose must require its Tunnel token' >&2
  exit 1
fi
grep -Fq 'Cloudflare Tunnel token を .env に設定してください' "$temporary/cloudflare-missing-token.json"
CLOUDFLARE_TUNNEL_TOKEN=compose-test-only \
  docker compose --env-file /dev/null -f compose.yaml -f compose.cloudflare.yaml \
  config --format json > "$temporary/cloudflare.json"
CLOUDFLARE_TUNNEL_TOKEN=compose-test-only \
  docker compose --profile cloudflare-disabled --env-file /dev/null \
  -f compose.yaml -f compose.cloudflare.yaml config --format json \
  > "$temporary/cloudflare-profile.json"
HERMUSE_RELAY_DASHBOARD_PORT=8788 \
HERMUSE_RELAY_DASHBOARD_ORIGIN=https://hermuse.example.invalid:8443 \
HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL=http://hermes:9119 \
TS_SERVE_CONFIG=/config/serve-dashboard.json \
  docker compose --env-file /dev/null -f compose.yaml config --format json \
  > "$temporary/dashboard.json"
CLOUDFLARE_TUNNEL_TOKEN=compose-test-only \
HERMUSE_RELAY_DASHBOARD_PORT=8788 \
HERMUSE_RELAY_DASHBOARD_ORIGIN=https://dashboard.example.invalid \
HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL=http://hermes:9119 \
  docker compose --env-file /dev/null -f compose.yaml -f compose.cloudflare.yaml \
  config --format json > "$temporary/cloudflare-dashboard.json"

python3 - "$temporary/default.json" "$temporary/cloudflare.json" \
  "$temporary/cloudflare-profile.json" "$temporary/dashboard.json" \
  "$temporary/cloudflare-dashboard.json" <<'PY'
import json
import sys

def load(path):
    with open(path, encoding="utf-8") as file:
        return json.load(file)


default = load(sys.argv[1])
cloudflare = load(sys.argv[2])
cloudflare_profile = load(sys.argv[3])
dashboard = load(sys.argv[4])
cloudflare_dashboard = load(sys.argv[5])


def networks(service):
    value = service.get("networks", {})
    return set(value if isinstance(value, list) else value.keys())


def targets(service):
    return {volume.get("target") for volume in service.get("volumes", [])}


services = default["services"]
assert {"hermes-init", "hermes", "relay-data-init", "relay", "tailscale"} <= services.keys()
assert "cloudflared" not in services
assert "profiles" not in services["tailscale"]
assert services["hermes-init"]["image"] == services["hermes"]["image"]
assert services["hermes"].get("build")
assert services["hermes"]["environment"]["HERMES_GATEWAY_BOOTSTRAP_STATE"] == "running"
assert networks(services["hermes"]) == {"backend"}
assert networks(services["relay"]) == {"edge", "backend"}
assert services["relay"]["environment"]["HERMUSE_RELAY_UPSTREAMS"] == "http://hermes:9119"
assert services["relay"]["environment"]["HERMUSE_RELAY_DASHBOARD_PORT"] == ""
assert services["relay"]["environment"]["HERMUSE_RELAY_DASHBOARD_ORIGIN"] == ""
assert services["relay"]["environment"]["HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL"] == ""
assert services["relay"]["environment"]["HERMUSE_RELAY_DB"] == (
    "/var/lib/hermuse-relay/hermuse_relay.db"
)
relay_data_init = services["relay-data-init"]
assert relay_data_init["user"] == "0:0"
assert relay_data_init["network_mode"] == "none"
assert any(v.get("type") == "volume" and v.get("target") == "/var/lib/hermuse-relay"
           for v in relay_data_init["volumes"])
assert any(v.get("type") == "volume" and v.get("target") == "/var/lib/hermuse-relay"
           for v in services["relay"]["volumes"])
assert services["relay"]["depends_on"]["relay-data-init"]["condition"] == (
    "service_completed_successfully"
)
assert default["volumes"]["relay-db"]["name"] == "hermuse-compose-test-relay-db"
assert any(v.get("type") == "volume" and v.get("target") == "/opt/data"
           for v in services["hermes"]["volumes"])
assert all(not service.get("ports") for service in services.values())
assert not any("/var/run/docker.sock" in targets(service)
               for service in services.values())
assert services["tailscale"]["environment"].get("TS_AUTHKEY", "") == ""
assert services["tailscale"]["environment"]["TS_AUTH_ONCE"] == "true"
assert services["tailscale"]["environment"]["TS_USERSPACE"] == "true"
assert services["tailscale"]["environment"]["TS_SERVE_CONFIG"] == "/config/serve.json"
assert services["tailscale"]["network_mode"] == "service:relay"
assert not networks(services["tailscale"])
assert any(v.get("type") == "volume" and v.get("target") == "/var/lib/tailscale"
           for v in services["tailscale"]["volumes"])
assert any(v.get("type") == "bind" and v.get("target") == "/config"
           and v.get("read_only") for v in services["tailscale"]["volumes"])
assert services["tailscale"]["image"] == (
    "tailscale/tailscale:v1.104.7@sha256:"
    "72c1e19e0aedca96b8533bbb0b4368564410ff20b17e53b804eb6c1f04a31be4"
)
assert all("CLOUDFLARE_TUNNEL_TOKEN" not in service.get("environment", {})
           for service in services.values())

cloudflare_services = cloudflare["services"]
assert {"hermes-init", "hermes", "relay-data-init", "relay", "cloudflared"} <= cloudflare_services.keys()
assert "tailscale" not in cloudflare_services
assert networks(cloudflare_services["cloudflared"]) == {"edge"}
assert cloudflare_services["cloudflared"]["environment"]["TUNNEL_TOKEN"] == "compose-test-only"
assert all(not service.get("ports") for service in cloudflare_services.values())
assert not any("/var/run/docker.sock" in targets(service)
               for service in cloudflare_services.values())
assert cloudflare_services["cloudflared"]["image"] == (
    "cloudflare/cloudflared:2026.11.2@sha256:"
    "55c7e3e8d89d5e8d20b75a82f3602cbf98e06db406e73e282073cfdc5a9a3af6"
)

cloudflare_profile_services = cloudflare_profile["services"]
assert cloudflare_profile_services["tailscale"]["profiles"] == ["cloudflare-disabled"]
assert cloudflare_profile_services["tailscale"]["environment"].get("TS_AUTHKEY", "") == ""

dashboard_services = dashboard["services"]
assert dashboard_services["relay"]["environment"]["HERMUSE_RELAY_DASHBOARD_PORT"] == "8788"
assert dashboard_services["relay"]["environment"]["HERMUSE_RELAY_DASHBOARD_ORIGIN"] == (
    "https://hermuse.example.invalid:8443"
)
assert dashboard_services["relay"]["environment"]["HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL"] == "http://hermes:9119"
assert dashboard_services["tailscale"]["environment"]["TS_SERVE_CONFIG"] == (
    "/config/serve-dashboard.json"
)
assert all(not service.get("ports") for service in dashboard_services.values())
cloudflare_dashboard_services = cloudflare_dashboard["services"]
assert "tailscale" not in cloudflare_dashboard_services
assert "cloudflared" in cloudflare_dashboard_services
assert cloudflare_dashboard_services["relay"]["environment"][
    "HERMUSE_RELAY_DASHBOARD_PORT"
] == "8788"
assert all(not service.get("ports") for service in cloudflare_dashboard_services.values())

with open("tool/docker/tailscale/serve.json", encoding="utf-8") as file:
    serve = json.load(file)
assert serve["TCP"]["443"]["HTTPS"] is True
assert serve["Web"]["${TS_CERT_DOMAIN}:443"]["Handlers"]["/"]["Proxy"] == (
    "http://127.0.0.1:8787"
)
assert "AllowFunnel" not in serve
with open("tool/docker/tailscale/serve-dashboard.json", encoding="utf-8") as file:
    dashboard_serve = json.load(file)
assert dashboard_serve["TCP"]["443"]["HTTPS"] is True
assert dashboard_serve["TCP"]["8443"]["HTTPS"] is True
assert dashboard_serve["Web"]["${TS_CERT_DOMAIN}:8443"]["Handlers"]["/"]["Proxy"] == (
    "http://127.0.0.1:8788"
)
assert "AllowFunnel" not in dashboard_serve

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

echo 'Compose tunnel modes, network boundaries, Serve config, and credential ignore rules: PASS'
