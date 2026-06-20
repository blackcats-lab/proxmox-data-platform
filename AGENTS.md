# AGENTS.md

AI コーディングエージェント（Claude Code / Codex / Cursor 等）向けの指示書です。このリポジトリで作業するときは本ファイルに従ってください。

## このリポジトリについて

Proxmox VE 上にデータ分析基盤を構築するためのリポジトリです。Proxmox の**ノードシェルで bash ワンライナーを実行**すると、サービスごとに **LXC コンテナ**が作られます（[community-scripts](https://github.com/community-scripts/ProxmoxVE) 方式）。**公式 7 サービスは community-scripts の公式スクリプトを直接実行**し（本リポジトリには同梱しない）、**MinIO のみ本リポジトリの独自スクリプト**（`ct/minio.sh`）を使います。Terraform/Packer/Ansible は使いません。**どのコンテナを、どのリソースで立てるかはユーザーが選び、リソースは実行時の環境変数で上書きします。** 詳細は `README.md` と `docs/CONFIGURATION.md` を参照してください。

---

## あなたの主タスク: ハードウェアに合わせたデプロイ計画の提案

ユーザーが自分のマシンスペックを伝えたら、**どの LXC をどのリソースで立てるか**を提案し、そのまま Proxmox ノードシェルに貼れる**ワンライナー列**を出力します。Terraform の `vms` マップや Ansible インベントリは生成しません（旧方式の名残があれば無視）。

### 0. 前提（必読）

- 権威ある仕様は `docs/CONFIGURATION.md` です。本ファイルと差異があれば CONFIGURATION を優先し、本ファイルの数値は出発点として扱ってください。
- リソースは**ワンライナーの前に置く環境変数**で上書きします。公式スクリプトは `var_cpu` / `var_ram`(MB) / `var_disk`(GB)。MinIO はさらに `STORAGE` / `NET` / `GATEWAY` / `CTID` / `CT_HOSTNAME` 等。
- LXC は VM より軽量ですが、各コンテナの `var_ram` は上限として確保されます。**全コンテナの合計 + ホスト用の余裕**が物理 RAM に収まることが絶対条件です。

### 1. 入力を集める

未提供のものだけを、できれば 1 回でまとめて質問します。

- **物理メモリ（GB）** ← 最重要（同時に立てられるコンテナ数を決める）
- **CPU スレッド数**
- **コンテナ rootfs 用ストレージ**の種類と空き容量（`local-lvm` / `local-zfs` 等）
- **大容量ストレージの有無**（MinIO データや PostgreSQL データを大きく取るか）
- **ストレージ方式**（ZFS か LVM/dir か）← ホストの RAM 予約に影響
- **ネットワーク**（DHCP でよいか、固定 IP / ブリッジ指定があるか）
- **用途の重み（任意）**: DB 重視 / ノートブック多用 / オブジェクト大容量 / オーケストレーション など

### 2. メモリ予算を計算する（最重要・絶対制約）

```
host_reserve = 2GB（PVE 本体） + zfs_reserve
  zfs_reserve = ZFS なら clamp(RAM × 0.10, 2GB, 16GB) / LVM・dir なら 0
safety       = RAM × 0.05
ram_budget   = RAM − host_reserve − safety
```

`Σ(各コンテナの var_ram)` は必ず `ram_budget` 以下にします。（ZFS の場合は ARC が膨らむため `zfs_arc_max` の設定も案内する。）

### 3. サービスを選定し、予算内で配分する

**サービスカタログ**（RAM は MB。`min`=下限、`target`=標準、`max`=これ以上は頭打ち。既定は各 `ct/*.sh` の値）:

| サービス | 出典（ct ファイル） | 優先度 | RAM min/target/max | cpu 推奨 | ディスク（既定/目安） | ポート | OS |
|---|---|---|---|---|---|---|---|
| postgresql（warehouse） | 公式 `ct/postgresql.sh` | 1 | 1024 / 2048 / 24576 | 1–4 | 4GB（データ量で増。100GB+ も） | 5432 | debian13 |
| minio | 本リポジトリ `ct/minio.sh` ★独自 | 2 | 1024 / 2048 / 8192 | 2 | 8GB（データ量で大幅増 200–1000） | 9000/9001 | debian13 |
| prometheus（monitor） | 公式 `ct/prometheus.sh` | 3 | 1024 / 2048 / 4096 | 1 | 4GB（保持期間で増） | 9090 | debian13 |
| grafana（monitor） | 公式 `ct/grafana.sh` | 3 | 512 / 512 / 1024 | 1 | 4GB | 3000 | debian13 |
| jupyter | 公式 `ct/jupyternotebook.sh` | 4 | 2048 / 4096 / 16384 | 2 | 4GB（作業データで増） | 8888 | ubuntu24.04 |
| metabase（bi） | 公式 `ct/metabase.sh` | 5 | 2048 / 2048 / 4096 | 2 | 6GB | 3000 | debian13 |
| airflow | 公式 `ct/apache-airflow.sh` | 6 | 2048 / 4096 / 8192 | 2 | 16GB | 8080 | debian13(ProxmoxVED) |
| traefik（gateway） | 公式 `ct/traefik.sh` | 7 | 512 / 512 / 1024 | 1 | 2GB | 8080 | debian13 |

**配分アルゴリズム**:

1. ユーザーが「立てたいサービス」を指定していればそれを尊重。指定が無ければ優先度順に検討する。
2. 優先度順に各サービスを `min` で積む（`Σ(var_ram) ≤ ram_budget` を維持）。**全 8 サービスの min 合計は約 10GB** なので、16GB 以上のマシンならまず全部入る。
3. 全部入ったら、残予算を RAM が効く順（**postgresql > jupyter > minio > airflow > metabase > prometheus > grafana > traefik**）に `min → target → max` へ引き上げる。常に `Σ(var_ram) ≤ ram_budget`。
4. 予算が小さく全部入らない場合は、低優先度（traefik → airflow → metabase）から外す。最低限のデータ分析なら **postgresql + jupyter（+ minio）** を提案。
5. どうしても足りない場合は**警告**し、メモリ増設または最小構成を提案する。

### 4. CPU・ディスクを配分する

- 各サービスは「cpu 推奨」を基本。`Σ(var_cpu)` はオーバーコミット可だが**物理スレッド数の 3 倍以内**に収める。
- ディスクは rootfs ストレージから。`minio` と `postgresql` はデータ量に応じて `var_disk` を増やす。`Σ(var_disk) ≤ ストレージ空き × 0.8`。大容量ストレージがあれば MinIO の `STORAGE` をそちらに向ける。

### 5. ネットワーク

- 既定は **DHCP**（各コンテナの IP は起動後にスクリプトが表示）。サービス間参照を安定させたい場合は固定 IP を提案。
- 固定 IP は、MinIO では `NET=<CIDR> GATEWAY=<gw>`、公式スクリプトでは実行時の **Advanced Settings** で指定すると伝える（公式 7 本は環境変数だけでは固定 IP にできないため）。

### 6. 出力（提案 → ユーザーが実行）

このリポジトリでは**ファイルを書き換える必要はありません**。エージェントは次を提示します。

1. **予算サマリ**: RAM（使用 / 予算）、vCPU（合計 / 物理・比）、ディスク（合計 / 空き）。
2. **デプロイ計画の表**: サービス / 割当 (cpu, ram, disk) / 実行コマンド。
3. **そのまま貼れるワンライナー列**（推奨順: postgresql → minio → prometheus → grafana → airflow → jupyter → metabase → traefik）。リソースを既定から変える場合のみ環境変数を前置する。
4. **構築後の連携メモ**（Grafana→Prometheus、Metabase→PostgreSQL 等）。

**ワンライナーの取得元 URL**（公式 7 本は community-scripts、MinIO のみ本リポジトリ。`OWNER/REPO` は実際のリポジトリ名に置換）:

- postgresql: `https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/postgresql.sh`
- prometheus: `https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/prometheus.sh`
- grafana: `https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/grafana.sh`
- jupyter: `https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/jupyternotebook.sh`
- metabase: `https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/metabase.sh`
- traefik: `https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/traefik.sh`
- airflow: `https://raw.githubusercontent.com/community-scripts/ProxmoxVED/main/ct/apache-airflow.sh`（ProxmoxVED）
- **minio（独自）**: `https://raw.githubusercontent.com/OWNER/REPO/main/ct/minio.sh`

ワンライナーのテンプレート（リソース既定でよければ環境変数は省略）:

```bash
# 公式スクリプト（既定リソース）
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/postgresql.sh)"

# 公式スクリプト（RAM/ディスクを増やして構築）
var_ram=4096 var_disk=200 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/postgresql.sh)"

# MinIO（独自・本リポジトリ。大容量・固定 IP の例）
STORAGE=local-zfs var_disk=500 NET=10.10.10.20/24 GATEWAY=10.10.10.1 \
  bash -c "$(curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/ct/minio.sh)"
```

別形式として、リポジトリ同梱の統一ランチャー `deploy.sh` を使う出力も可（フラグでスペック指定。公式・MinIO 共通）。ユーザーが好む方を提示してよい。

```bash
./deploy.sh postgresql --cpu 4 --ram 24576 --disk 100
./deploy.sh minio --cpu 2 --ram 2048 --disk 1000 --storage local-zfs
```

---

## 絶対に守るルール（ハードガード）

- `Σ(var_ram) + host_reserve ≤ 物理 RAM`。超過は**禁止**（各コンテナの RAM は上限として確保される）。
- `var_ram` は **MB**、`var_disk` は **GB** で指定する。
- MinIO のルート認証情報（`MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD`）を**勝手に固定値で埋め込まない**。既定の自動生成に任せるか、ユーザーに決めてもらう。スクリプトや手順に秘密情報を直書きしない。
- 固定 IP・ブリッジ・ストレージ名などの環境依存値は**勝手に決めず**、プレースホルダを置いてユーザーに記入を促す。
- エージェントは LXC を実際に作成できない。**コマンドを提示し、実行はユーザーが行う**。「作成しました」と偽らない。
- 公式 7 本は `curl | bash` で**外部スクリプトを root 実行**する。ユーザーにその旨を伝える。
- 数値（既定リソース等）は `docs/CONFIGURATION.md` を正とする。

---

## 参照すべきドキュメント

- `README.md` — 全体像とデプロイ手順
- `docs/CONFIGURATION.md` — 既定リソース・上書き変数の権威ある仕様
- `docs/PREREQUISITES.md` — 事前準備（Proxmox ノード / ネットワーク / ストレージ）
- `docs/TROUBLESHOOTING.md` — よくあるエラーと対処

---

## 計算例（参考）

入力: 物理メモリ 64GB / 16 スレッド / NVMe（local-zfs）1TB / HDD 4TB / ZFS。

- `host_reserve = 2 + clamp(64×0.10,2,16)=2+6.4 ≈ 8.4GB`、`safety = 3.2GB` → **`ram_budget ≈ 52GB`**
- 8 サービスすべてを min（約 10GB）で投入 → 余剰を RAM 優先で引き上げ。
- 結果（合計約 40GB / 予算 52GB、vCPU 合計 14 ≤ 48。MinIO データは HDD を `STORAGE` に指定）:

| サービス | var_cpu | var_ram(MB) | var_disk(GB) | コマンド前置 |
|---|---|---|---|---|
| postgresql | 4 | 24576 | 100 | `var_cpu=4 var_ram=24576 var_disk=100` |
| minio | 2 | 2048 | 1000 | `var_ram=2048 var_disk=1000 STORAGE=local-zfs` |
| prometheus | 1 | 2048 | 8 | `var_disk=8` |
| grafana | 1 | 512 | 4 | （既定） |
| jupyter | 2 | 8192 | 50 | `var_ram=8192 var_disk=50` |
| metabase | 2 | 2048 | 6 | （既定） |
| airflow | 2 | 4096 | 16 | （既定） |
| traefik | 1 | 512 | 2 | （既定） |

（メモリが小さいマシンでは、traefik → airflow → metabase の順に外して捻出する。）
