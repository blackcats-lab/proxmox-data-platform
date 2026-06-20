# うまくいかないとき

LXC 構築スクリプト固有のつまずきと対処をまとめます。

## 「must run on a Proxmox VE node」/ `pct: command not found` で止まる

スクリプトは **Proxmox ノード上**で実行する必要があります。自分の PC やコンテナ内ではなく、Web UI の「ノード → Shell」または SSH（root）で実行してください。

## テンプレートが見つからない / ダウンロードに失敗する

- `pveam update` 後、`pveam available --section system | grep debian-13` で候補を確認。
- ノードから HTTPS で外部に出られるか（プロキシ / DNS）を確認。
- `TEMPLATE_STORAGE` が dir 系ストレージ（既定 `local`）を指しているか確認。

## ストレージ関連でコンテナ作成に失敗する

- `STORAGE` が実在し、コンテナ rootfs を置けるタイプか（`local-lvm` / `local-zfs` 等）。`pvesm status` で確認。
- 空き容量が足りない場合は `var_disk` を見直すか、別ストレージを指定。

## コンテナは起動したが IP が出ない / サービスに繋がらない

- DHCP サーバの有無を確認。固定 IP の場合は `NET` / `GATEWAY`（MinIO）または Advanced Settings（公式）の値を確認。
- `pct exec <CTID> -- hostname -I` で IP を確認。
- ファイアウォール（データセンター / ノード / コンテナ）で対象ポートが閉じていないか確認。

## MinIO のログイン情報が分からない

- 実行ログの末尾に User / Password を表示します。コンテナ内 `/root/minio.creds` にも保存されています。

  ```bash
  pct exec <CTID> -- cat /root/minio.creds
  ```

- 事前に決めたい場合は `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` を環境変数で渡してから実行します。

## MinIO サービスが起動しない

- `pct exec <CTID> -- systemctl status minio` と `pct exec <CTID> -- journalctl -u minio` を確認。
- `/etc/default/minio` の `MINIO_VOLUMES` が空でないか、データディレクトリの所有者が `minio-user` か確認。

## 公式スクリプトの whiptail メニューが文字化け／操作しづらい

- SSH クライアントの端末サイズ・文字コード（UTF-8）を確認。Web UI の Shell でも実行できます。

## Airflow だけ挙動が違う

- Airflow は community-scripts の**開発版リポジトリ（ProxmoxVED）**のスクリプトです。安定版より変更が入りやすい点に留意してください。

## フォークした自分のリポジトリで MinIO が install を取得できない

- `ct/minio.sh` は `REPO_RAW`（既定は本リポジトリ）から `install/minio-install.sh` を取得します。フォーク時は `REPO_RAW` を自分のリポジトリの raw URL に変更してください。

## もっと詳しく

- 公式スクリプトの挙動やオプションは [community-scripts のサイト](https://community-scripts.github.io/ProxmoxVE/) を参照してください。
