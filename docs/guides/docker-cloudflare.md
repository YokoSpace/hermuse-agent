# Docker Compose と Tailscale Serve / Cloudflare Tunnel で導入する

セルフホスト環境での推奨導入方法です。標準では Tailscale Serve を使い、必要に応じて
Cloudflare Tunnel に切り替えられます。どちらの場合も公開するのは Relay だけで、
Hermes は内部ネットワークにとどまり、ホスト側のポートは公開しません。

## 必要条件

- Linux サーバー、Docker Engine、Docker Compose v2 プラグイン、BuildKit、および
  固定したソースコードやビルド用依存物を取得する外向き HTTPS 接続。
- Tailscale を使う場合は、アカウントと tailnet の管理権限。Cloudflare を使う場合は、
  Cloudflare アカウント、利用可能なドメイン、リモート管理型 Tunnel。
- Linux `amd64` または `arm64` の実行環境。Hermes upstream と Relay の
  クロスコンパイル workflow は両方に対応しますが、この Compose 構成で
  検証したのは `amd64` のみです。Flutter SDK は Linux `amd64` 版を使うため、
  `arm64` 環境では Buildx と amd64 エミュレーション (QEMU) が必要です。
- 初回ビルドと Hermes のデータ volume に十分な空き容量。初回は Flutter SDK と
  Hermes のビルド用依存物を取得します。

標準 Compose はホスト側のポートを公開せず、Docker socket も mount しません。
選んだ接続方式と、Hermes が利用するモデル提供元への外向き接続が必要です。

## 設定と起動

1. サーバーでこのリポジトリを clone し、秘密情報用の環境ファイルを作成します。

   ```sh
   cp .env.example .env
   chmod 600 .env
   ```

2. 標準の Tailscale Serve を使う場合、`.env.example` の `HERMUSE_RELAY_ORIGIN` は仮値です。
   初回認証後、Tailscale Serve が示す実際の HTTPS 名に置き換えます。Tailscale の管理画面で DNS の
   MagicDNS と HTTPS certificates を有効にしてください。証明書に使う端末名と tailnet
   DNS 名が公開の Certificate Transparency log に記録される点に注意してください。
   Serve に接続できる利用者は tailnet の ACL/Grants で制限します。

   `HERMUSE_RELAY_ADMIN_TOKEN` と Hermes dashboard のユーザー名/パスワードには、
   それぞれ十分に強く異なる値を設定します。`TS_AUTHKEY` は任意です。秘密情報を commit したり、
   コマンド履歴に残したりしないでください。

3. Cloudflare Tunnel を選ぶ場合は、`.env` の `HERMUSE_RELAY_ORIGIN` を公開する HTTPS URL にし、
   `CLOUDFLARE_TUNNEL_TOKEN` にトークンを設定します。Tunnel の作成方法は後述の
   「Cloudflare Tunnel を選ぶ」を参照してください。標準の Tailscale 構成ではこのトークンは不要です。

4. ビルドして起動します。

   ```sh
   # Tailscale (標準)
   docker compose up -d --build
   docker compose ps
   docker compose logs -f hermes relay tailscale
   ```

   Cloudflare を選んだ場合は、代わりに `docker compose -f compose.yaml -f compose.cloudflare.yaml`
   を各 command の前に付け、`tailscale` を `cloudflared` に置き換えます。

   Hermes は `HERMES_REVISION` で指定した固定 revision のソースと upstream Dockerfile
   からビルドします。Web/Relay はリポジトリ内の checksum-pinned Flutter SDK
   からビルドします。初回ビルドには数分かかる場合があります。`hermes-init`
   が plugin を準備してから Hermes dashboard が起動します。

   Tailscale の初回認証、実際の HTTPS 名の確認と Origin の設定は次節を参照してください。

## Tailscale Serve で公開する (標準)

Compose は `tailscale/tailscale:v1.104.7` を固定 digest で使い、Tailscale を userspace
networking で動かします。Tailscale サービスは Relay とネットワーク名前空間を共有するため、
Serve の HTTPS 接続は `http://127.0.0.1:8787` の Relay に転送されます。Tailscale は
Hermes に接続せず、Docker socket、TUN device、追加のホスト側ポートも使いません。

`tool/docker/tailscale/serve.json` は公式 `TS_SERVE_CONFIG` 形式で、
`${TS_CERT_DOMAIN}:443` を HTTPS Serve として設定します。Tailscale が割り当てた
`https://hermuse.<tailnet名>.ts.net` と `.env` の `HERMUSE_RELAY_ORIGIN` を完全一致させてください
(path と末尾の slash は付けません)。Serve は tailnet 内だけに公開されます。Funnel は構成していません。
Tailnet の ACL/Grants で、接続を許可する人や端末を必要最小限に制限してください。

事前に Tailscale 管理画面の DNS で MagicDNS と HTTPS 証明書を有効にします。
Tailscale Serve は両方が必要です。HTTPS 証明書は公開 Certificate Transparency log に
端末名と tailnet DNS 名を記録します。詳しくは
[Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) と
[HTTPS certificates](https://tailscale.com/docs/how-to/set-up-https-certificates) を参照してください。

初回は `.env` の `TS_AUTHKEY` を空欄にして起動し、`docker compose logs -f tailscale` に
表示されるログインURLを開いて tailnet への端末追加を承認します。認証キーを使う場合は、
tailnet の認証キーを設定し、一時端末でないキーを選んでください。認証後、Serve が割り当てた実際の
HTTPS 名を次のコマンドで確認します。名前は `hermuse-1` になる場合もあります。

```sh
docker compose exec tailscale tailscale serve status
```

出力された HTTPS 名を使い、`.env` の `HERMUSE_RELAY_ORIGIN` を `https://<実際のHTTPS名>` に
変更します (path と末尾の slash は付けません)。Relay と Tailscale は network namespace を共有するため、
両方を再作成して Origin の変更を反映します。

```sh
docker compose up -d --force-recreate relay tailscale
```

状態は `tailscale-state` 名前付き volume の `/var/lib/tailscale` に保存されます。
`TS_AUTH_ONCE=true` により、端末の認証期限が有効な間は再起動時に再ログインを求めません。
端末の認証期限が切れた場合は、tailnet で再認証してください。
[Docker configuration parameters](https://tailscale.com/docs/features/containers/docker/docker-params)
と[userspace networking](https://tailscale.com/docs/concepts/userspace-networking) を参照してください。

### Tailscale 経由で Hermes Dashboard を開く (任意)

標準では専用 listener は起動せず、Dashboard 用 HTTPS ポートも設定されません。
有効にする場合は `.env` の次の値を設定します。`<実際のHTTPS名>` は先ほどの
`tailscale serve status` で確認した名前です。

```dotenv
HERMUSE_RELAY_DASHBOARD_PORT=8788
HERMUSE_RELAY_DASHBOARD_ORIGIN=https://<実際のHTTPS名>:8443
HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL=http://hermes:9119
TS_SERVE_CONFIG=/config/serve-dashboard.json
```

Relay と Tailscale を再作成します。通常のアプリ入口は引き続き HTTPS 443 から
`relay:8787`、Dashboard 専用入口は HTTPS 8443 から Relay 内部の `8788` へ転送されます。
ホスト側のポート公開はありません。

```sh
docker compose up -d --force-recreate relay tailscale
```

起動後、Hermuse Agent の Settings で該当 instance の Dashboard URL に
`HERMUSE_RELAY_DASHBOARD_ORIGIN` と同じ origin を保存し、Dashboard を開いてください。

`HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL` は、Relay に登録済みの upstream と完全一致させます。
このDashboard originは指定した1つのupstreamに固定されます。Settings URLに含まれるinstance IDは
一致確認にだけ使われ、選択cookieやqueryによるupstream切替はできません。静的ファイル・REST・
WebSocket・redirectはroot pathのまま中継し、Hermes認証も引き続き必要です。
別instanceは、そのinstance用upstream URLと別originを持つ独立Relay/listenerへ設定してください。
通常のHermuse multi-instance接続はこの制約を受けません。ポート8443もServeのHTTPSです。公式 CLI は
`tailscale serve --https=8443 <target>` 形式をサポートします。

無効にするには `.env` の `HERMUSE_RELAY_DASHBOARD_PORT` と
`HERMUSE_RELAY_DASHBOARD_ORIGIN`、`HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL` を空にし、`TS_SERVE_CONFIG` を既定の
`/config/serve.json` に戻します。Serve の追加 endpoint も削除します。

```sh
docker compose exec tailscale tailscale serve --https=8443 off
docker compose up -d --force-recreate relay tailscale
```

追加の HTTPS endpoint は tailnet 内だけで利用できます。HTTPS 証明書の有効化と
tailnet ACL/Grants の許可範囲は通常の Serve endpoint と同じです。

## Cloudflare Tunnel を選ぶ

Cloudflare に切り替えるときは、先に標準構成を停止します。`.env` の
`HERMUSE_RELAY_ORIGIN` を Cloudflare の HTTPS ホスト名に変え、リモート管理型 Tunnel の
トークンを `CLOUDFLARE_TUNNEL_TOKEN` に設定して、Cloudflare 用 Compose file を追加します。
この構成では Tailscale service が起動せず、`TS_AUTHKEY` も不要です。

```sh
docker compose down
docker compose -f compose.yaml -f compose.cloudflare.yaml up -d --build
docker compose -f compose.yaml -f compose.cloudflare.yaml ps
```

Cloudflare の管理画面で **Networking → Tunnels** を開き、対象 Tunnel の
**Routes → Add route → Published application** を選びます。公開ホスト名は
`HERMUSE_RELAY_ORIGIN` のホスト名、service URL は次の値にします。

```text
http://relay:8787
```

### Cloudflare Tunnel 経由で Hermes Dashboard を開く (任意)

`.env` に Dashboard の内部 listener port `8788` と、Cloudflare 側で公開する別 hostname
の HTTPS origin を設定します。通常のアプリ origin は変更しません。

```dotenv
HERMUSE_RELAY_DASHBOARD_PORT=8788
HERMUSE_RELAY_DASHBOARD_ORIGIN=https://dashboard.example.com
HERMUSE_RELAY_DASHBOARD_UPSTREAM_URL=http://hermes:9119
```

Cloudflare の同じ Tunnel で **Networking → Tunnels → Routes → Add route → Published application**
を選び、追加 hostname `dashboard.example.com` を service URL `http://relay:8788` に割り当てます。
この hostname にも必要な Access application/policy を設定してください。`relay:8788` は Docker
内部だけで、ホストポートは公開しません。

Hermuse Agent の Settings で該当 instance の Dashboard URL に上記 origin を保存し、Dashboard を開きます。
利用を終えたら Cloudflare の追加 route を削除し、`.env` の両 Dashboard 変数を空にして Relay を再作成します。

```sh
docker compose -f compose.yaml -f compose.cloudflare.yaml up -d --force-recreate relay
```

`cloudflared` と Relay は `edge` ネットワークを共有します。Hermes は Relay とだけ `backend`
ネットワークを共有します。Cloudflare 用 Compose ファイルでは Tailscale サービスが無効になるため、
両方の公開方式を同時に起動しないでください。Hermes 用 route を追加したり、9119番を
ホスト側に公開したりしないでください。

Cloudflare のプロキシは WebSocket をサポートします。Cloudflare 側で既定の設定を変更した
場合は **Network → WebSockets** が有効か確認してください。
チャット接続にも同じ公開ホスト名を使います。
[Cloudflare WebSocket documentation](https://developers.cloudflare.com/network/websockets/) を参照してください。

Cloudflare Access を使う場合は、公開するアプリのホスト名に **Self-hosted** Access
application を作成し、許可する利用者用の Allow policy を設定します。route を公開する前に作成し、
route の **Additional application settings** で **Protect with Access** を有効にして、
チーム名と Access application の AUD を設定します。これにより `cloudflared` が Access JWT を検証します。
保護するのはアプリの hostname だけです。backend は内部のままにして、Hermes 用 hostname/route は
作成しないでください。Access は Relay の厳密な `HERMUSE_RELAY_ORIGIN` 検証や Hermes dashboard 認証の代替ではありません。

Access を検証するには、許可済み session がない request が拒否されることを確認し、許可 identity で
サインインした後にアプリのログインと WebSocket 接続を確認します。保存した route の
`originRequest.access.required: true`、`teamName`、application の `audTag` も確認してください。
[Self-hosted application の公開手順](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/)
と[identity-gated Tunnel のガイド](https://developers.cloudflare.com/reference-architecture/design-guides/identity-gated-edge/)
を参照してください。

Tailscale に戻すときは Cloudflare 構成を停止し、`.env` の `HERMUSE_RELAY_ORIGIN` を
Tailscale Serve のホスト名に戻してから標準 Compose を起動します。

```sh
docker compose -f compose.yaml -f compose.cloudflare.yaml down
docker compose up -d --build
```

## 初回ログインとモデル提供元

Tailscale Serve または Cloudflare Tunnel が利用可能になったら公開アプリのホスト名を開き、
Hermes インスタンスとして `http://hermes:9119` を登録します。ブラウザーはこの URL を Relay に送り、
Relay が Docker 内の名前を解決します。入力を求められたら `.env` の Hermes dashboard
ユーザー名/パスワードでサインインします。

Hermes dashboard は backend network 内で `0.0.0.0` に bind するため、固定した Hermes
image の Basic Auth を有効にしています。Hermuse Agent の Settings を開き、接続中の
instance と profile を選んで「Providers and models」から設定します。未設定一覧にある
Provider の認証情報を保存すると Hermes 側に送信されます。値は Hermuse のローカル DB に
保存せず、伏字値の読み戻しや表示もしません。

session token を利用できる接続では、対応する device-code OAuth を「Connect」から開始できます。
Basic Auth 接続では OAuth start API が要求する session token を利用できないため、Dashboard から設定してください。
それ以外の未対応方式も Dashboard に案内します。API key 欄へ入力せず、Dashboard の導線を使ってください。
認証情報を保存・更新・削除した後は
モデル候補を更新し、利用可能なモデルを選んで「Set as default」を実行します。
設定と認証情報は永続化された Hermes home (`/opt/data`) に保存されます。
ローカル smoke 検証では外部モデル提供元に接続しません。

## プラグイン、プロファイル、agent computer

Hermes はプロファイル、provider/plugin 設定と Hermuse data を `/opt/data`
以下に保存します。名前付き volume の既定名は `hermuse-hermes-data` (`HERMES_DATA_VOLUME`)
です。固定した upstream image は再起動時に保存済み profile state から gateway service
を調整します。dashboard と gateway は Hermes container 内で supervise されます。
新規 volume では pinned Hermes の `HERMES_GATEWAY_BOOTSTRAP_STATE=running` 契約により
gateway scheduler を初回起動します。既存の `gateway_state.json` があれば変更しないため、
利用者が停止した gateway は停止状態のままです。
upstream entrypoint を置き換えたり Compose `init: true` を指定したりしないでください。

Relay DB は `HERMUSE_RELAY_DB_VOLUME` の named volume に保存されます。初期化サービスが
directory を Relay の非 root UID `65532` に割り当て、mode `700` にしてから Relay を起動します。

新規 volume では `hermes-init` が `hermes-plugin/hermuse` を
`/opt/data/plugins/hermuse` へ配置し、plugin を有効化して jobs を登録します。
配置は staging directory で準備してから行い、中断時には pending marker を使って
次回起動で処理を完了します。volume 内に有効な Hermuse plugin がすでにあれば、既存の
plugin code、有効/無効の選択、jobs、ユーザーデータを変更しません。競合する既存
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
有効な jobs は変更しません。新しい code を読み込むには Hermes を再起動します。
job specification を更新したい場合のみ `hermes hermuse enable` を明示的に実行します。
plugin の公式 command は paused jobs を保持します。

### agent computer の利用制限

このCompose構成ではagent computerは未対応（ホストloopbackへの接続方式の対応が必要）。

## バックアップ、更新、停止、復旧

以下の command は標準の Tailscale 構成向けです。Cloudflare 構成では、各 `docker compose`
command の前に `-f compose.yaml -f compose.cloudflare.yaml` を付けてください。

一貫性のあるバックアップのため、保存前にサービスを停止します。Hermes home には profile、
認証情報、設定、plugin、Hermuse data が含まれ、Relay データベースには接続先の登録 ID が保存されます。
両方を同じ時点のバックアップとして保管してください。秘密情報を含むため、`umask 077` と
ディレクトリ権限 `700` で保護します。`backups/` と `.env` は Git と Docker のビルド対象から
除外されています。

```sh
set -eu
umask 077
mkdir -p backups
chmod 700 backups
backup_timestamp=$(date -u +%Y%m%dT%H%M%SZ)
docker compose stop
docker compose run --rm --no-deps --entrypoint /bin/sh hermes \
  -c 'tar -czf - -C /opt/data .' \
  > "backups/hermes-data-${backup_timestamp}.tar.gz"
docker compose run --rm --no-deps --entrypoint /bin/sh relay-data-init \
  -c 'tar -czf - -C /var/lib/hermuse-relay .' \
  > "backups/relay-db-${backup_timestamp}.tar.gz"
docker compose up -d
```

## ソースと image の更新

更新は **リポジトリ更新 → イメージのビルド/取得 → 必要な場合だけ plugin 更新** の順に行います。
現在の設定をバックアップし、まずリポジトリを更新します。`HERMES_REVISION` を変更するのは、
Hermes の新しい revision へ意図して移行するときだけです。

```sh
git pull --ff-only
docker compose build --pull
docker compose pull tailscale
```

Cloudflare 構成を使っている場合は、代わりに次の command で image を更新します。

```sh
docker compose -f compose.yaml -f compose.cloudflare.yaml build --pull
docker compose -f compose.yaml -f compose.cloudflare.yaml pull cloudflared
```

Tailscale は `tailscale/tailscale:v1.104.7`、Cloudflare は
`cloudflare/cloudflared:2026.11.2` と、それぞれ検証済み digest に固定しています。更新時は
[Tailscale changelog](https://tailscale.com/changelog) または Cloudflare の安定版 release と
image digest を確認し、現在使っている Compose file の tag/digest を一緒に変更します。

リポジトリ更新で plugin source が変わり、既存の plugin を更新する必要がある場合だけ、
イメージのビルド後に次の updater を実行します。updater は現在の plugin code を退避し、
provider credentials、profile、Hermuse data や有効化状態を変更しません。

```sh
docker compose stop hermes
docker compose run --rm --no-deps hermes-init \
  sh /opt/hermuse-bootstrap/bootstrap-hermes-plugin.sh --update
docker compose up -d
```

plugin を更新しない場合は、ビルドと image 取得後に `docker compose up -d` を実行します。
Cloudflare 構成では updater、停止、起動にも `-f compose.yaml -f compose.cloudflare.yaml` を付けます。
新しい code を読み込むため、plugin 更新後に Hermes を再起動します。
`docker compose down` は named volume を削除しません。`docker compose down -v` は Hermes、
Relay registry、Tailscale の保存データを削除するため、意図した場合以外は使わないでください。

データを残して Compose を停止/再開するには、現在使っている構成 file を指定して次を実行します。

```sh
docker compose down
docker compose up -d
```

既存の volume には上書きせず、復旧のたびに日時付きの新しい volume 名を生成します。
既に存在する名前は使用せず、新しい volume にのみ archive を展開してください。

```sh
set -eu
restore_suffix=$(date -u +%Y%m%dT%H%M%SZ)-$$
hermes_restore_volume="hermuse-hermes-data-restore-${restore_suffix}"
relay_restore_volume="hermuse-relay-db-restore-${restore_suffix}"

for restore_volume in "$hermes_restore_volume" "$relay_restore_volume"; do
  if docker volume inspect "$restore_volume" >/dev/null 2>&1; then
    printf '復元先 volume が既に存在します: %s\n' "$restore_volume" >&2
    exit 1
  fi
done

docker volume create "$hermes_restore_volume"
docker volume create "$relay_restore_volume"
printf 'HERMES_DATA_VOLUME=%s\nHERMUSE_RELAY_DB_VOLUME=%s\n' \
  "$hermes_restore_volume" "$relay_restore_volume"
```

出力された2行を `.env` の同名設定に記載して保存してください。次の確認 command は設定された
volume 名だけを表示します。生成した名前と一致することを確かめてから、archive を展開します。

```sh
docker compose config --format json | python3 -c \
  'import json,sys; c=json.load(sys.stdin); print("hermes-data:", c["volumes"]["hermes-data"]["name"]); print("relay-db:", c["volumes"]["relay-db"]["name"])'
```

```sh
set -eu
docker compose run --rm --no-deps \
  --volume "$PWD/backups:/backups:ro" \
  --entrypoint /bin/sh hermes -c \
  'tar -xzf /backups/hermes-data-<timestamp>.tar.gz -C /opt/data'
docker compose run --rm --no-deps --volume "$PWD/backups:/backups:ro" \
  --entrypoint /bin/sh relay-data-init -c \
  'tar -xzf /backups/relay-db-<timestamp>.tar.gz -C /var/lib/hermuse-relay && chown -R 65532:65532 /var/lib/hermuse-relay && chmod 700 /var/lib/hermuse-relay'

docker compose up -d --force-recreate
```

復旧した instance を確認するまで旧 volume は保持してください。Relay registry の復元により
登録 ID が維持されます。Relay session cookie は memory 上にあるため、Relay restart 後は
Hermes に再ログインしてください。

## トラブルシューティング

- **Cloudflare Tunnel は接続中だがアプリが利用できない:** Published application の service URL が
  `http://relay:8787` であること、Tunnel と Relay が同じ Compose project/network にあることを確認します。
- **Tailscale Serve で接続できない:** tailnet の MagicDNS と HTTPS certificates、端末の承認、
  ACL/Grants、`HERMUSE_RELAY_ORIGIN` と Serve hostname の一致を確認します。
- **Relay がリクエストを拒否する:** `HERMUSE_RELAY_ORIGIN` は公開 HTTPS origin と完全一致させます。
  hostname と非標準 port を含め、Relay の Origin/admin-token check を緩めないでください。
- **Hermes の認証に失敗する:** dashboard のユーザー名/パスワードを確認し、
  `docker compose logs hermes relay` を確認します。upstream URL は `http://hermes:9119` です。
- **WebSocket が失敗する:** Cloudflare 構成では WebSockets 設定と Access policy を確認します。
  どちらの方式でも `Origin` が `HERMUSE_RELAY_ORIGIN` と同じ公開ホスト名であることを確認します。
- **plugin bootstrap が stale lock を報告する:** stack を停止して `hermes-init` が動いていないことを確認し、
  Hermes volume 内の `/opt/data/.hermuse-compose-bootstrap-lock` だけを削除して再試行します。

従来の手動 server 手順は[Hermes を使ったサーバー設定ガイド](server.md)を参照してください。
