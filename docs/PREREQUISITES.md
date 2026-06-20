# 事前準備

このリポジトリのスクリプトを実行する前に必要なものをまとめます。VM 方式と違い、**ローカル PC へのツール導入（Terraform/Packer/Ansible）や Proxmox API トークン、SSH 鍵の事前配布は不要**です。

## 1. Proxmox VE ノード

- **Proxmox VE 9.x**（Debian 13 ベース）。`pveversion` で確認できます。
- LXC を作成できる権限（**root**、または PVEVMAdmin 相当）。
- 十分な空きリソース（CPU / メモリ / ディスク）。サイジングは [CONFIGURATION.md](CONFIGURATION.md) を参照。

## 2. インターネット接続

- ノードから外部へ **HTTPS** で出られること。LXC テンプレート（`pveam`）や各サービスのバイナリ・パッケージの取得に使います。
- プロキシ環境では、Proxmox ホストと各 LXC の両方でプロキシ設定が必要になる場合があります。

## 3. ストレージ

- **LXC テンプレート置き場**: `pveam` がテンプレートを保存する dir 系ストレージ（既定 `local`）。
- **コンテナ rootfs 用ストレージ**: 既定 `local-lvm`。ZFS 環境なら `local-zfs` などを `STORAGE` で指定。
- **MinIO のデータ量**に応じた空き容量。大きめにするなら `var_disk` で指定します。

## 4. ネットワーク

- **ブリッジ**（既定 `vmbr0`）。
- **DHCP** が使えると最も簡単です（既定）。固定 IP にする場合は CIDR とゲートウェイを用意してください（MinIO は `NET` / `GATEWAY`、公式スクリプトは実行時の **Advanced Settings** で指定）。
- 各サービスのポート（README の表）にクライアントからアクセスできること。

## 5. 実行環境（ノードシェル）

次のどちらかで Proxmox ノードのシェルを開きます。

- Web UI:「データセンター → 対象ノード → **Shell**」
- もしくは **SSH** で root ログイン

## （任意）テンプレートとして使う場合

- GitHub アカウントと、`gh` CLI または Web の「Use this template」。
- 自分のリポジトリにコピーしたら、**MinIO のワンライナー**と `ct/minio.sh` 冒頭の `REPO_RAW` に含まれる `blackcats-lab/proxmox-data-platform` を自分のものに置換（公式 7 本の URL は community-scripts のままで変更不要）。

これだけ揃えば、README の「[デプロイ手順](../README.md#デプロイ手順)」に進めます。
