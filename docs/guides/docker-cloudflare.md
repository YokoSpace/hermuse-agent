# Run Hermuse with Docker Compose and Cloudflare Tunnel

This is the recommended self-hosted installation. Compose builds the pinned
Hermes Agent image and the Hermuse Web/Relay image from source. A remotely
managed Cloudflare Tunnel publishes only the Relay; Hermes has no host port or
public Tunnel route.

## Requirements

- A Linux server with Docker Engine, the Docker Compose v2 plugin, BuildKit, and
  outbound HTTPS access to fetch the pinned sources and build dependencies.
- A Cloudflare account with an active domain and a remotely managed Tunnel.
- Linux `amd64` or `arm64` targets. Hermes and the Relay cross-compile workflow
  support both; this Compose build was smoke-tested on `amd64` only. The Flutter
  SDK checksum pins a Linux `amd64` builder, so an `arm64` host needs Buildx with
  amd64 emulation (QEMU) for the source-build stage.
- Disk space for the first build and the Hermes data volume. The first source
  build downloads the Flutter SDK and Hermes build dependencies.

The standard Compose file does not publish host ports and does not mount the
Docker socket. The Tunnel needs outbound connectivity to Cloudflare; Hermes
needs outbound connectivity to the model provider you configure.

## Configure and start

1. Clone this repository on the server, then create a private environment file:

   ```sh
   cp .env.example .env
   chmod 600 .env
   ```

2. Edit `.env`. Set `HERMUSE_RELAY_ORIGIN` to the exact HTTPS origin you will
   publish (no path or trailing slash), choose strong unique values for
   `HERMUSE_RELAY_ADMIN_TOKEN` and the Hermes dashboard username/password, and
   provide the remotely managed Tunnel token as `CLOUDFLARE_TUNNEL_TOKEN`.
   Do not commit `.env` or place secrets in command history.

3. Create the remotely managed Tunnel in the Cloudflare dashboard. Cloudflare's
   [Create a tunnel (dashboard)](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/get-started/create-remote-tunnel/)
   guide starts at **Networking → Tunnels** and supplies the token used by the
   `cloudflared` service. Keep the tunnel remotely managed; Compose does not
   mount a local tunnel configuration file. Cloudflare documents the
   `TUNNEL_TOKEN` environment variable and token rotation in its
   [tunnel-token reference](https://developers.cloudflare.com/tunnel/reference/tunnel-tokens/).

4. Build and start the stack:

   ```sh
   docker compose up -d --build
   docker compose ps
   docker compose logs -f hermes relay cloudflared
   ```

   Compose builds Hermes from the pinned revision in `HERMES_REVISION` using
   the upstream Dockerfile, then builds Web and Relay using the repository's
   checksum-pinned Flutter SDK. The first run can take several minutes. The
   `hermes-init` one-shot service prepares the plugin before the Hermes
   dashboard starts.

## Publish the app through the Tunnel

In the Cloudflare dashboard, open **Networking → Tunnels**, select the Tunnel,
then **Routes → Add route → Published application**. Set the public hostname to
the hostname in `HERMUSE_RELAY_ORIGIN`, and set the service URL to:

```text
http://relay:8787
```

This service name is reachable because `cloudflared` and Relay share the
`edge` Compose network. Hermes is attached only to the separate `backend`
network shared with Relay. There are no `ports:` mappings in the Compose stack;
do not add a Tunnel route for Hermes or publish port 9119 on the host.

Cloudflare supports proxied WebSocket connections. Check that WebSockets are
enabled under **Network → WebSockets** if the account has changed the default;
the Hermuse chat connection uses the same public hostname. See Cloudflare's
[WebSockets documentation](https://developers.cloudflare.com/network/websockets/).

To protect the public app with Cloudflare Access, create a **Self-hosted**
Access application for the app hostname and add an Allow policy for the users
who should reach it **before** publishing the route. In the route's **Additional
application settings**, enable **Protect with Access** and set the account team
name and the Access application's AUD. This asks `cloudflared` to validate the
Access JWT before forwarding it. Keep the hostname routed to Relay; Hermes
remains internal and gets no separate Access or Tunnel route. Access is an
additional gate, not a replacement for Relay's exact
`HERMUSE_RELAY_ORIGIN` check or Hermes dashboard authentication.

Validate an Access setup by confirming a request without an allowed Access
session is denied, then signing in with an allowed identity and checking the
app login and WebSocket connection. For a remotely managed Tunnel, Cloudflare's
reference guide also recommends checking the saved route for
`originRequest.access.required: true`, the expected `teamName`, and the
application's `audTag`. See
[Publish a self-hosted application](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/)
and the [identity-gated Tunnel profile](https://developers.cloudflare.com/reference-architecture/design-guides/identity-gated-edge/).

## First login and model provider

Open the public app hostname after the Tunnel reports Healthy. Add the Hermes
instance with the internal URL `http://hermes:9119`; the browser sends that URL
to Relay for resolution, and Relay connects to the Docker DNS name. Sign in to
the Hermes dashboard with the username/password from `.env` when prompted.

The pinned Hermes dashboard is enabled with Basic Auth because it binds to
`0.0.0.0` inside the backend network. Configure the model provider after first
boot with Hermes' provider selector:

```sh
docker compose exec -it hermes hermes model
```

Choose a provider and model in the Hermes prompts. Hermes stores provider
configuration and credentials under its persistent home (`/opt/data`); use
Hermes' supported provider setup rather than putting an API key in this
repository's `.env.example`. Starting the containers and running the local
smoke checks does not call an external model provider.

## Plugin, profiles, and agent computer

Hermes stores profiles, provider configuration, plugin configuration, and
Hermuse data under `/opt/data`, backed by the named volume
`HERMES_DATA_VOLUME` (default `hermuse-hermes-data`). The pinned upstream image
reconciles profile gateway services from persisted profile state when it
restarts. Its dashboard and gateways are supervised inside the Hermes
container; do not replace the upstream entrypoint or set Compose `init: true`.

On a new volume, `hermes-init` copies `hermes-plugin/hermuse` into
`/opt/data/plugins/hermuse`, enables the plugin, and registers its jobs. The
copy is staged and renamed into place; a pending marker lets an interrupted
first boot finish on the next start. If a valid Hermuse plugin already exists
in the volume, the initializer leaves its code, enable/disable choice, jobs,
and user data untouched. A conflicting non-Hermuse plugin path stops startup
instead of overwriting it.

To update the plugin intentionally, stop Hermes and run the explicit updater:

```sh
docker compose stop hermes
docker compose run --rm --no-deps hermes-init \
  sh /opt/hermuse-bootstrap/bootstrap-hermes-plugin.sh --update
docker compose up -d
```

The updater saves the previous plugin code under
`/opt/data/backups/plugins/`, replaces only the plugin directory, and does not
modify `/opt/data/hermuse`, provider credentials, profile files, or enabled
jobs. Restart Hermes to load the updated code. Run `hermes hermuse enable`
explicitly only if you want to refresh the job specifications; the plugin's
documented command preserves paused jobs.

Agent computer is optional. It is not needed for dashboard, gateway, chat, or
the other Hermuse surfaces. The standard stack does not give any container the
Docker socket. On a Linux Docker Engine host, opt in only if you accept the
host-level privilege by adding the override:

```sh
docker compose -f compose.yaml -f compose.agent-computer.yaml up -d
```

This mounts the host socket into **Hermes only**. The computer setup is a
separate action in the app; do not enable it before the override is running.
The Relay never receives Docker socket access. Other Docker hosts may need a
different `DOCKER_SOCKET_PATH`.

## Back up, update, stop, and recover

Stop the services before taking a consistent backup. This archives the entire
Hermes home, including profiles, auth/configuration, the plugin, and Hermuse
data; keep the archive outside the named volume:

```sh
mkdir -p backups
docker compose stop
docker compose run --rm --no-deps --entrypoint /bin/sh hermes \
  -c 'tar -czf - -C /opt/data .' \
  > "backups/hermes-data-$(date -u +%Y%m%dT%H%M%SZ).tar.gz"
docker compose up -d
```

Update `cloudflared` and rebuild source images with:

```sh
docker compose pull cloudflared
docker compose build --pull
docker compose up -d
```

The Hermes source revision is fixed by
`HERMES_REVISION`; only change it deliberately. The named volume is not removed
by `docker compose down`; **do not use `docker compose down -v`** unless you
intend to delete Hermes data.

To recover without overwriting the current volume, restore the archive to a new
empty volume, then point Compose at it:

```sh
docker volume create hermuse-hermes-data-restore
docker compose run --rm --no-deps \
  --volume hermuse-hermes-data-restore:/restore \
  --volume "$PWD/backups:/backups:ro" \
  --entrypoint /bin/sh hermes -c \
  'tar -xzf /backups/hermes-data-<timestamp>.tar.gz -C /restore'
HERMES_DATA_VOLUME=hermuse-hermes-data-restore docker compose up -d
```

Keep the old volume until the restored instance is verified. The Relay's
upstream registry is seeded from Compose on startup, so a separate Relay DB
volume is unnecessary for this fixed single-upstream deployment. Relay session
cookies are in memory; a Relay restart requires signing into Hermes again.

## Troubleshooting

- **Tunnel is healthy but app is unavailable:** confirm the Published
  application service is `http://relay:8787`, and the Tunnel and Relay are on
  the same Compose project/network.
- **Relay rejects requests:** `HERMUSE_RELAY_ORIGIN` must exactly match the
  public HTTPS origin, including hostname and port if nonstandard. Do not relax
  the Relay Origin or admin-token checks.
- **Hermes authentication fails:** verify the dashboard username/password
  variables and check `docker compose logs hermes relay`. The upstream URL is
  `http://hermes:9119`, not a host-published address.
- **A WebSocket fails:** check Cloudflare's WebSockets setting and Access
  policy, then verify `Origin` is the same public hostname as
  `HERMUSE_RELAY_ORIGIN`.
- **Plugin bootstrap reports a stale lock:** stop the stack, confirm no
  `hermes-init` container is running, then remove only
  `/opt/data/.hermuse-compose-bootstrap-lock` from the Hermes volume and retry.

For the legacy/manual server path, see [Set up Hermuse with Hermes on a server](server.md).
