# Proxmox VE データ分析基盤 — LXC 構築ガイド

Proxmox VE の**ノードシェルで bash ワンライナーを実行**して、役割ごとに **LXC コンテナ**を立てていくデータ分析基盤です。各サービスは [Proxmox VE Helper-Scripts（community-scripts）](https://github.com/community-scripts/ProxmoxVE) の**公式スクリプトをそのまま実行**して構築します。公式に存在しない **MinIO だけ**は本リポジトリの独自スクリプトを使います。

> **方針**: 公式スクリプトは**リポジトリに同梱せず**、公式の URL を直接実行します（再配布を避け、常に最新の公式版を使うため）。本リポジトリが提供するのは、構築の手順・推奨構成・AI への指示（AGENTS.md）と、**独自の MinIO スクリプト**です。

[![Use this template](https://img.shields.io/badge/GitHub-Use%20this%20template-2ea44f?logo=github)](https://github.com/blackcats-lab/proxmox-data-platform/generate)

「**Use this template**」から自分のリポジトリを作成し、本ページの手順どおりにノードシェルでワンライナーを実行すれば構築できます。

> **はじめての方へ**
> 1. （任意）GitHub の「Use this template」で自分のリポジトリを作成する（→ [テンプレートとして使う](#テンプレートとして使う)）
> 2. [docs/PREREQUISITES.md](docs/PREREQUISITES.md) で事前準備を確認する（Proxmox ホストとネットワークだけ。ローカルツールや API トークンは不要）
> 3. 本ページの「[デプロイ手順](#デプロイ手順)」のワンライナーを、Proxmox ノードシェルで上から順に実行する
> 4. 値を変えたいときは [docs/CONFIGURATION.md](docs/CONFIGURATION.md)、つまずいたら [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) を見る

## 目次

- [構築できるもの](#構築できるもの)
- [アーキテクチャ図](#アーキテクチャ図)
- [仕組み（公式は実行・MinIO は同梱）](#仕組み公式は実行minio-は同梱)
- [事前準備](#事前準備)
- [デプロイ手順](#デプロイ手順)
- [構築後の設定（サービス連携）](#構築後の設定サービス連携)
- [設定する値](#設定する値)
- [AI エージェントで構成を提案してもらう](#ai-エージェントで構成を提案してもらう)
- [うまくいかないとき](#うまくいかないとき)
- [ディレクトリ構成](#ディレクトリ構成)
- [テンプレートとして使う](#テンプレートとして使う)
- [動作確認環境](#動作確認環境)
- [クレジット / ライセンス](#クレジット--ライセンス)

---

## 構築できるもの

役割ごとに 8 つの LXC コンテナを構築します。7 つは community-scripts の公式スクリプト、MinIO のみ本リポジトリの独自スクリプトです。

| サービス（役割） | ソフトウェア | 既定リソース（vCPU/RAM/Disk） | 主ポート | 構築スクリプト（出典） |
|---|---|---|---|---|
| gateway | Traefik | 1 / 512MB / 2GB | 8080 | community-scripts |
| minio | MinIO | 2 / 2048MB / 8GB | 9000, 9001 | **本リポジトリ `ct/minio.sh`（独自）** |
| warehouse | PostgreSQL | 1 / 1024MB / 4GB | 5432 | community-scripts |
| airflow | Apache Airflow | 2 / 4096MB / 16GB | 8080 | community-scripts（ProxmoxVED） |
| jupyter | JupyterNotebook | 2 / 2048MB / 4GB | 8888 | community-scripts |
| bi | Metabase | 2 / 2048MB / 6GB | 3000 | community-scripts |
| monitor (1) | Prometheus | 1 / 2048MB / 4GB | 9090 | community-scripts |
| monitor (2) | Grafana | 1 / 512MB / 4GB | 3000 | community-scripts |

**デフォルト合計**は約 **10 vCPU / 14GB RAM / 48GB ディスク**。LXC はホストのカーネルを共有するため、VM 方式（合計約 72GB）よりはるかに軽量です。すべてを立てる必要はなく、必要なサービスだけ選んで実行できます。

## アーキテクチャ図

![Proxmox VE データ分析基盤 アーキテクチャ図](docs/architecture.svg)

クライアントからの入口を Traefik が受け、取り込み・分析・活用層（Airflow / Jupyter / Metabase）がデータ層（MinIO / PostgreSQL）を読み書きし、監視層（Prometheus / Grafana）が各 LXC を監視する構成です。図は draw.io で作成しており、編集用ソースは [docs/architecture.drawio](docs/architecture.drawio) です（[app.diagrams.net](https://app.diagrams.net/) で開いて編集できます。編集後は SVG に書き出して `docs/architecture.svg` を差し替えてください）。

## 仕組み（公式は実行・MinIO は同梱）

各サービスは Proxmox ノードシェルで `bash -c "$(curl ... )"` を実行すると、フレームワーク `build.func` を読み込んで **unprivileged な LXC** を作成し、その中にサービスを導入します。

- **公式の 7 サービス**（traefik / postgresql / airflow / jupyter / metabase / prometheus / grafana）は、[community-scripts](https://github.com/community-scripts/ProxmoxVE) の公式スクリプトを**そのまま実行**します。本リポジトリには**コピーを置いていません**（再配布を避け、常に最新の公式版・公式 install を使うため）。Airflow のみ開発版リポジトリ [ProxmoxVED](https://github.com/community-scripts/ProxmoxVED) が出典です。
- **MinIO** は公式に該当スクリプトが無いため、本リポジトリの独自**自己完結型**スクリプト（`ct/minio.sh`）を使います。`pct` で Debian 13 の LXC を作成し、`install/minio-install.sh` をコンテナ内で実行して MinIO サーバ／クライアントを導入し、systemd サービス化します。

> ⚠️ これらのスクリプトは `curl | bash` でネットワーク上のスクリプトを **root 権限で実行**します。公式の中身は [community-scripts のリポジトリ](https://github.com/community-scripts/ProxmoxVE)で、MinIO の中身は本リポジトリの `ct/` と `install/` で確認できます。信頼できる内容か確認のうえ実行してください。

## 事前準備

必要なのは次の 3 つだけです。詳細は [docs/PREREQUISITES.md](docs/PREREQUISITES.md)。

1. **Proxmox VE 9.x** が動作しているノード
2. **インターネット接続**（テンプレートやパッケージ、スクリプトの取得に必要）
3. **ノードシェル（root）** … Web UI の「ノード → Shell」または SSH

Terraform / Packer / Ansible といったローカルツールや、Proxmox API トークン、SSH 鍵の事前配布は**不要**です。

## デプロイ手順

Proxmox Web UI で対象ノードを選び **「Shell」**（または SSH で root ログイン）を開き、必要なサービスのワンライナーを実行します。

**推奨順序**: 基盤（postgresql → minio）→ 監視（prometheus → grafana）→ 取り込み・分析（airflow → jupyter → metabase）→ 入口（traefik）。

```bash
# 1) データウェアハウス（PostgreSQL）★公式
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/postgresql.sh)"

# 2) オブジェクトストレージ（MinIO）★本リポジトリの独自スクリプト
bash -c "$(curl -fsSL https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main/ct/minio.sh)"

# 3) 監視（Prometheus → Grafana）★公式
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/prometheus.sh)"
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/grafana.sh)"

# 4) オーケストレーション・分析・BI ★公式（Airflow のみ ProxmoxVED）
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVED/main/ct/apache-airflow.sh)"
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/jupyternotebook.sh)"
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/metabase.sh)"

# 5) 入口（Traefik）★公式
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/traefik.sh)"
```

- **公式スクリプト（7 本）** は実行すると whiptail のメニューが開きます。「**Default Settings**」で既定値、「**Advanced Settings**」で CTID・ストレージ・CPU/RAM/ディスク・ネットワークなどを個別指定できます。最新の対応状況や使い方は [community-scripts のサイト](https://community-scripts.github.io/ProxmoxVE/) を参照してください。
- **MinIO** は対話なしで動きます。設定は環境変数で上書きします（下記）。

### スペックを指定して作成する（deploy.sh・推奨）

作成時に CPU / メモリ / ディスクなどを**フラグで指定**できる統一ランチャー `deploy.sh` を用意しています。公式7本・MinIO の両方に対応し、URL の振り分けと環境変数の設定を肩代わりします。ノードシェルで一度ダウンロードして使います。

```bash
# 一度だけ取得
curl -fsSL https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main/deploy.sh -o deploy.sh
chmod +x deploy.sh

# サービス一覧 / ヘルプ
./deploy.sh list
./deploy.sh --help

# 例: PostgreSQL を 4 vCPU / 8GB / 100GB で作成（公式）
./deploy.sh postgresql --cpu 4 --ram 8192 --disk 100

# 例: MinIO を 2 vCPU / 4GB / 500GB・ZFS・固定 IP で作成（独自）
./deploy.sh minio --cpu 2 --ram 4096 --disk 500 --storage local-zfs --net 10.10.10.20/24 --gateway 10.10.10.1
```

指定できるフラグ:

- **共通（全サービス）**: `--cpu N` / `--ram MB` / `--disk GB`、公式は `--os` / `--os-version` も
- **MinIO 専用**: `--ctid` / `--hostname` / `--storage` / `--bridge` / `--net` / `--gateway`

> 公式7本は実行時に whiptail メニューが開きます。`deploy.sh` で渡したスペックを反映するには「**Default Settings**」を選んでください（「Advanced Settings」でさらに微調整も可能）。**MinIO は対話なし**で作成されます。完全に無人で公式7本も作成したい場合は、公式スクリプトをフォークしてメニューを除く必要があり、本リポジトリの「公式は同梱しない」方針とトレードオフになります。

### URL を直接叩いてスペック指定する（deploy.sh を使わない場合）

`deploy.sh` を使わず、ワンライナーの前に環境変数を直接置いても同じことができます。

```bash
# 例: PostgreSQL に RAM 4GB / ディスク 200GB を割り当てる（公式スクリプト）
var_ram=4096 var_disk=200 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/postgresql.sh)"

# 例: MinIO を ZFS ストレージに 500GB で作成し、CTID を固定（独自スクリプト）
STORAGE=local-zfs var_disk=500 CTID=120 bash -c "$(curl -fsSL https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main/ct/minio.sh)"
```

指定できる変数の一覧は [docs/CONFIGURATION.md](docs/CONFIGURATION.md) を参照してください。

## 構築後の設定（サービス連携）

各コンテナは独立して立ち上がるため、初回は以下の連携を設定します（IP は各スクリプトが最後に表示します）。

- **Grafana** → データソースに **Prometheus**（`http://<prometheus-ip>:9090`）を追加
- **Metabase** → データベース接続で **PostgreSQL**（`<postgresql-ip>:5432`）を指定
- **Airflow** → Connections に PostgreSQL や MinIO(S3 互換) を登録して DAG から利用
- **Jupyter** → `boto3` 等で MinIO(S3)、`psycopg` 等で PostgreSQL に接続して分析
- **Traefik** → 各サービスへのルーティング・TLS 終端を設定
- **MinIO** → コンソール（`:9001`）に初回ログインしてバケット作成・アクセスキー発行。ルート認証情報はスクリプト実行ログとコンテナ内 `/root/minio.creds` に出力されます

## 設定する値

ほとんどの調整は `var_cpu` / `var_ram` / `var_disk`（公式・MinIO 共通）と、MinIO 固有の `STORAGE` / `NET` / `CTID` などです。詳細は [docs/CONFIGURATION.md](docs/CONFIGURATION.md)。

## AI エージェントで構成を提案してもらう

リポジトリには AI コーディングエージェント（Claude Code / Codex 等）向けの指示書 [AGENTS.md](AGENTS.md) を同梱しています。自分のハードウェアスペックを伝えると、**どの LXC をどのリソースで立てるか**を提案し、そのままノードシェルに貼れるワンライナー列（公式 URL + MinIO は本リポジトリ URL）を出力させられます。Claude Code 用には [CLAUDE.md](CLAUDE.md) も置いています。

## うまくいかないとき

[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) によくあるエラーと対処をまとめています。

## ディレクトリ構成

```text
proxmox-data-platform/
├── README.md
├── LICENSE                 # 本リポジトリ独自コード（MinIO 等）の MIT ライセンス
├── deploy.sh               # 統一ランチャー（作成時にスペックをフラグ指定）
├── AGENTS.md               # AI エージェント向け指示（構成提案）
├── CLAUDE.md               # Claude Code 用（AGENTS.md を参照）
├── ct/
│   └── minio.sh            # ★独自（自己完結。pct で LXC 作成）
├── install/
│   └── minio-install.sh    # MinIO を LXC 内で導入（ct/minio.sh から呼ばれる）
└── docs/
    ├── PREREQUISITES.md    # 事前準備
    ├── CONFIGURATION.md    # 設定値・推奨スペック・上書き方法
    ├── TROUBLESHOOTING.md  # よくあるエラー
    ├── architecture.drawio # アーキテクチャ図（draw.io 編集用ソース）
    ├── architecture.svg    # アーキテクチャ図（README 表示用）
    └── architecture.png    # アーキテクチャ図（Notion など画像URL表示用）
```

> 公式 7 サービスのスクリプトは**同梱していません**。デプロイ手順のワンライナーで community-scripts の公式 URL を直接実行します。

## テンプレートとして使う

このリポジトリは GitHub テンプレートリポジトリとして公開しています。「Use this template」→「Create a new repository」で自分用のコピーを作成できます（CLI なら以下）。

```bash
gh repo create my-data-platform --template blackcats-lab/proxmox-data-platform --private --clone
cd my-data-platform
```

コピーしたら、**MinIO のワンライナー**、**`ct/minio.sh` 冒頭の `REPO_RAW`**、および **`deploy.sh` 冒頭の `REPO_RAW`** に含まれる `blackcats-lab/proxmox-data-platform` を、自分のリポジトリ名に置き換えてください（公式 7 本の URL は community-scripts のままで変更不要です）。

## 動作確認環境

- ホスト: Proxmox VE 9.x
- コンテナ OS: Debian 13（Jupyter のみ Ubuntu 24.04）
- スクリプトは Proxmox ノード上で実行する前提です。実際の構築は各自の環境で行ってください。

## クレジット / ライセンス

- 公式 7 サービス（traefik / postgresql / apache-airflow / jupyternotebook / metabase / prometheus / grafana）は [community-scripts/ProxmoxVE](https://github.com/community-scripts/ProxmoxVE)（Airflow は [ProxmoxVED](https://github.com/community-scripts/ProxmoxVED)）の公式スクリプトを**実行時に取得**して利用します。本リポジトリにはコピーを同梱しておらず、著作権は各プロジェクト（MIT License）に帰属します。
- `ct/minio.sh` と `install/minio-install.sh` は本リポジトリの独自作成で、[LICENSE](LICENSE)（MIT）の対象です。
- インストールされる各ソフトウェア（MinIO、Grafana、Traefik 等）は、それぞれのライセンスに従います。本リポジトリはそれらのバイナリ／ソースを同梱していません。
