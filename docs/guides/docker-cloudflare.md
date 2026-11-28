# Docker Compose と Cloudflare Tunnel で導入する

セルフホスト環境での推奨導入方法です。Compose が pinned revision の
Hermes Agent と Hermuse Web/Relay をソースからビルドし、remotely managed
Cloudflare Tunnel は Relay だけを公開します。Hermes は内部ネットワークに
とどまり、ホストポートは公開しません。

## 必要条件

- Linux サーバー、Docker Engine、Docker Compose v2 plugin、BuildKit、および
  pinned source/build dependencies を取得できる outbound HTTPS 接続。
- Cloudflare account、利用可能な domain、remotely managed Tunnel。
- Linux `amd64` または `arm64` の実行環境。Hermes upstream と Relay の
  cross-compile workflow は両方に対応しますが、この Compose build は
  `amd64` のみ検証しています。Flutter SDK は Linux `amd64` 版を使うため、
  `arm64` host では source build に Buildx と amd64 emulation (QEMU) が必要です。
- 初回 build と Hermes data volume に十分な disk space。初回は Flutter SDK と
  Hermes build dependencies を取得します。

標準 Compose は host port を公開せず、Docker socket も mount しません。
Tunnel は Cloudflare への outbound 接続を、Hermes は選択した model provider
への outbound 接続を必要とします。

## 設定と起動

1. サーバーでこの repository を clone し、秘密情報用の環境ファイルを作成します。

   ```sh
   cp .env.example .env
   chmod 600 .env
   ```

2. `.env` の `HERMUSE_RELAY_ORIGIN` を公開予定の HTTPS origin と完全一致させます
   (path と末尾の slash は付けません)。`HERMUSE_RELAY_ADMIN_TOKEN` と Hermes
   dashboard の username/password には、それぞれ十分に強く異なる値を設定し、
   remotely managed Tunnel token を `CLOUDFLARE_TUNNEL_TOKEN` に設定します。
   `.env` を commit したり、secret を command history に残したりしないでください。

3. Cloudflare dashboard で remotely managed Tunnel を作成します。
   [トンネル作成ガイド](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/get-started/create-remote-tunnel/)
   の **Networking → Tunnels** から作成し、発行された token を `.env` に設定します。
   Compose はローカル Tunnel 設定ファイルを mount しません。
   `TUNNEL_TOKEN` 環境変数と token の更新は
   [公式リファレンス](https://developers.cloudflare.com/tunnel/reference/tunnel-tokens/)
   を参照してください。

4. build して起動します。

   ```sh
   docker compose up -d --build
   docker compose ps
   docker compose logs -f hermes relay cloudflared
   ```

   Hermes は `HERMES_REVISION` で指定した pinned source と upstream Dockerfile
   から build します。Web/Relay は repository 内の checksum-pinned Flutter SDK
   から build します。初回 build には数分かかる場合があります。`hermes-init`
   が plugin を準備してから Hermes dashboard が起動します。

## Tunnel からアプリを公開する

Cloudflare dashboard で **Networking → Tunnels** を開き、対象 Tunnel の
**Routes → Add route → Published application** を選びます。Public hostname は
`HERMUSE_RELAY_ORIGIN` の hostname、service URL は次の値にします。

```text
http://relay:8787
```

`cloudflared` と Relay は `edge` Compose network を共有するため、この service
name で接続できます。Hermes は Relay とだけ `backend` network を共有します。
Compose に `ports:` mapping はありません。Hermes 用 Tunnel route を追加したり、
port 9119 を host に公開したりしないでください。

Cloudflare proxy は WebSocket をサポートします。account 側で default を変更した
場合は **Network → WebSockets** が有効か確認してください。Hermuse の chat は
同じ public hostname を使います。
[Cloudflare WebSocket documentation](https://developers.cloudflare.com/network/websockets/)
を参照してください。

Cloudflare Access を使う場合は、公開する app hostname に **Self-hosted** Access
application を作成し、アクセスを許可する user 用の Allow policy を設定します。
route を公開する前に作成してください。route の **Additional application settings**
で **Protect with Access** を有効にし、account team name と Access application の
AUD を設定します。これにより `cloudflared` が Access JWT を検証します。保護する
のは app hostname だけです。backend は内部のままにして Hermes 用 hostname/route を
作成しないでください。Access は Relay の厳密な `HERMUSE_RELAY_ORIGIN` 検証や
Hermes dashboard authentication の代替ではありません。

Access を検証するには、許可済み Access session がない request が拒否されることを
確認し、許可 identity でサインインした後に app login と WebSocket 接続を確認します。
Cloudflare の remotely managed Tunnel では、保存した route の
`originRequest.access.required: true`、`teamName`、application の `audTag` も確認します。
[Self-hosted application の公開手順](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/)
と[identity-gated Tunnel のガイド](https://developers.cloudflare.com/reference-architecture/design-guides/identity-gated-edge/)
を参照してください。

## 初回ログインとモデルプロバイダー

Tunnel が Healthy になったら public app hostname を開き、Hermes instance として
`http://hermes:9119` を登録します。browser はこの URL を Relay に送り、Relay が
Docker DNS name を解決します。prompt が表示されたら `.env` の Hermes dashboard
username/password でサインインします。

Hermes dashboard は backend network 内で `0.0.0.0` に bind するため、pinned Hermes
image の Basic Auth を有効にしています。初回起動後、Hermes の provider selector で
model provider を設定します。

```sh
docker compose exec -it hermes hermes model
```

Hermes の prompt で provider と model を選びます。provider 設定と credentials は
永続化された Hermes home (`/opt/data`) に保存されます。API key を `.env.example` や
repository に記載せず、Hermes がサポートする provider 設定を使用してください。
local smoke は外部 model provider を呼び出しません。

## プラグイン、profiles、agent computer

Hermes は profiles、provider/plugin configuration と Hermuse data を `/opt/data`
以下に保存します。named volume の既定名は `hermuse-hermes-data` (`HERMES_DATA_VOLUME`)
です。pinned upstream image は再起動時に保存済み profile state から gateway service
を調整します。dashboard と gateway は Hermes container 内で supervise されます。
upstream entrypoint を置き換えたり Compose `init: true` を指定したりしないでください。

新規 volume では `hermes-init` が `hermes-plugin/hermuse` を
`/opt/data/plugins/hermuse` へ copy し、plugin を有効化して jobs を登録します。
copy は staging directory で準備してから配置し、中断時には pending marker を使って
次回起動で処理を完了します。volume 内に有効な Hermuse plugin がすでにあれば、既存の
plugin code、enable/disable の選択、jobs、user data を変更しません。競合する既存
plugin path は上書きせず、起動を停止します。

plugin code を明示的に更新する場合は Hermes を停止して updater を実行します。

```sh
docker compose stop hermes
docker compose run --rm --no-deps hermes-init \
  sh /opt/hermuse-bootstrap/bootstrap-hermes-plugin.sh --update
docker compose up -d
```

updater は以前の plugin code を `/opt/data/backups/plugins/` に保存してから plugin
directory だけを置き換えます。`/opt/data/hermuse`、provider credentials、profile files、
enabled jobs は変更しません。新しい code を読み込むには Hermes を再起動します。
job specification を更新したい場合のみ `hermes hermuse enable` を明示的に実行します。
plugin の公式 command は paused jobs を保持します。

### agent computer の利用制限

標準 Compose は Docker socket を mount せず、computer 機能も有効にしません。
`compose.agent-computer.yaml` は明示 opt-in で Hermes に socket を渡しますが、**socket
mount だけではこの Compose 構成で computer の HTTP/CDP 接続は成立しません**。

理由は、現行 `DockerComputerRuntime.ensure_running` が computer container の CDP/screen
port を host の `127.0.0.1` に publish し、`_wait_for_cdp`、`_cdp`、`_screen_url` も
Hermes process の `127.0.0.1` に接続するためです。Hermes は Compose bridge network 内
なので、その loopback は Docker host の loopback ではありません。socket mount により
Docker API に接続できても、この HTTP 経路は補われません。

また、検証時は `ghcr.io/yokospace/hermuse-computer:0.5.0` の pull が `unauthorized` で
失敗しました。plugin bootstrap は pull 失敗時にローカル build へ fallback する実装ですが、
この環境では fallback build と computer の browser/screen 動作を検証していません。
そのため、この Compose 導入で agent computer を使う構成は現在サポート対象外です。
socket mount は host Docker daemon に強い権限を与えるため、機能を使えると見込んで
override を有効にしないでください。コンテナ内で使うには、内部 network 上で CDP と
screen endpoint を安全に解決する runtime 対応が別途必要です。Hermes を直接 host 上で
実行する既存手順については[agent computer ガイド](agent-computer.md)を参照してください。

## バックアップ、更新、停止、復旧

一貫性のある backup のため、保存前に service を停止します。この方法では profiles、
auth/configuration、plugin、Hermuse data を含む Hermes home 全体を archive します。
credentials を含むため、`backups/` を安全な場所として管理してください。この directory
と `.env` は Git と Docker build context から除外されています。

```sh
mkdir -p backups
docker compose stop
docker compose run --rm --no-deps --entrypoint /bin/sh hermes \
  -c 'tar -czf - -C /opt/data .' \
  > "backups/hermes-data-$(date -u +%Y%m%dT%H%M%SZ).tar.gz"
docker compose up -d
```

`cloudflared` は安定版 `2026.11.2` と検証済み image digest に固定されています。更新時は
Cloudflare の安定版 release と digest を確認し、`compose.yaml` の tag/digest を一緒に
変更してから実行します。

```sh
docker compose pull cloudflared
docker compose build --pull
docker compose up -d
```

Hermes source revision は `HERMES_REVISION` で固定しています。意図して更新する場合のみ
変更してください。`docker compose down` は named volume を削除しません。
`docker compose down -v` は Hermes data を削除するため、意図した場合以外は使わないでください。

現在の volume を上書きせず復旧するには、新しい空 volume に archive を展開してから
Compose が使う volume 名を切り替えます。

```sh
docker volume create hermuse-hermes-data-restore
docker compose run --rm --no-deps \
  --volume hermuse-hermes-data-restore:/restore \
  --volume "$PWD/backups:/backups:ro" \
  --entrypoint /bin/sh hermes -c \
  'tar -xzf /backups/hermes-data-<timestamp>.tar.gz -C /restore'
HERMES_DATA_VOLUME=hermuse-hermes-data-restore docker compose up -d
```

復旧した instance を確認するまで旧 volume は保持してください。この固定 single-upstream
deployment では Relay registry は Compose 起動時に登録されるため、Relay DB 用の別 volume
は不要です。Relay session cookie は memory 上にあるため、Relay restart 後は Hermes に
再ログインしてください。

## トラブルシューティング

- **Tunnel は Healthy だが app が利用できない:** Published application service が
  `http://relay:8787` であること、Tunnel と Relay が同じ Compose project/network にあることを確認します。
- **Relay が request を拒否する:** `HERMUSE_RELAY_ORIGIN` は public HTTPS origin と完全一致させます。
  hostname と非標準 port を含め、Relay の Origin/admin-token check を緩めないでください。
- **Hermes authentication に失敗する:** dashboard username/password を確認し、
  `docker compose logs hermes relay` を確認します。upstream URL は `http://hermes:9119` です。
- **WebSocket が失敗する:** Cloudflare WebSockets setting と Access policy を確認し、
  `Origin` が `HERMUSE_RELAY_ORIGIN` と同じ public hostname であることを確認します。
- **plugin bootstrap が stale lock を報告する:** stack を停止して `hermes-init` が動いていないことを確認し、
  Hermes volume 内の `/opt/data/.hermuse-compose-bootstrap-lock` だけを削除して再試行します。

従来の手動 server 手順は[Hermes を使ったサーバー設定ガイド](server.md)を参照してください。
