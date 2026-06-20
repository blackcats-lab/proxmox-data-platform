# 設定値・スペック・上書き方法

各サービスのリソースや配置は、ワンライナーの前に**環境変数**を置くことで上書きできます。**仕様の単一情報源はこのファイル**です（AGENTS.md もここを参照します）。

## 上書きの基本

```bash
var_ram=4096 var_disk=200 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/postgresql.sh)"
```

## 公式スクリプト（traefik / postgresql / airflow / jupyter / metabase / prometheus / grafana）

> これらは本リポジトリに同梱しておらず、[community-scripts](https://github.com/community-scripts/ProxmoxVE) の公式 URL を直接実行します（README のデプロイ手順を参照）。Airflow のみ ProxmoxVED が出典です。


community-scripts の `build.func` が解釈する主な変数です（ワンライナーの前に置く）。

| 変数 | 意味 | 例 |
|---|---|---|
| `var_cpu` | vCPU コア数 | `var_cpu=4` |
| `var_ram` | メモリ（MB） | `var_ram=4096` |
| `var_disk` | ルートディスク（GB） | `var_disk=50` |
| `var_os` | OS | `var_os=debian` / `ubuntu` |
| `var_version` | OS バージョン | `13` / `24.04` |
| `var_unprivileged` | 非特権コンテナ | `1`（既定） |

> CTID・ストレージ・ブリッジ・固定 IP などは、実行時の **Advanced Settings**（whiptail メニュー）で指定するのが簡単です。

### 既定リソースと推奨の目安

| サービス | 既定 (vCPU/RAM/Disk) | 推奨の目安 |
|---|---|---|
| Traefik | 1 / 512MB / 2GB | 既定で十分 |
| PostgreSQL | 1 / 1024MB / 4GB | データ量・同時接続に応じて増。warehouse 用途なら 2–4C / 4–24GB / 100GB+ |
| Apache Airflow | 2 / 4096MB / 16GB | DAG 規模に応じて増 |
| Jupyter | 2 / 2048MB / 4GB | 解析データを載せるなら RAM 多め（8–16GB） |
| Metabase | 2 / 2048MB / 6GB | 既定で可。アプリ DB は外部 PostgreSQL を推奨 |
| Prometheus | 1 / 2048MB / 4GB | 保存期間に応じて Disk 増 |
| Grafana | 1 / 512MB / 4GB | 既定で十分 |

## MinIO（独自スクリプト `ct/minio.sh`）

すべて**非対話**（whiptail なし）で、環境変数で上書きします。

| 変数 | 既定 | 意味 |
|---|---|---|
| `var_cpu` | `2` | vCPU |
| `var_ram` | `2048` | メモリ（MB） |
| `var_disk` | `8` | rootfs（GB）。データ量に応じ増（例 200–1000） |
| `CT_HOSTNAME` | `minio` | ホスト名 |
| `CTID` | 自動（nextid） | コンテナ ID |
| `STORAGE` | `local-lvm` | rootfs ストレージ |
| `TEMPLATE_STORAGE` | `local` | テンプレート置き場 |
| `BRIDGE` | `vmbr0` | ネットワークブリッジ |
| `NET` | `dhcp` | `dhcp` か CIDR（例 `10.10.10.20/24`） |
| `GATEWAY` | （空） | `NET` が固定 IP のとき必須 |
| `REPO_RAW` | 本リポジトリ raw URL | install スクリプトの取得元（フォーク時に変更） |
| `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` | 自動生成 | 事前指定も可（install スクリプトが参照） |
| `MINIO_DATA_DIR` | `/mnt/data` | データ保存先 |

例:

```bash
STORAGE=local-zfs var_disk=500 NET=10.10.10.20/24 GATEWAY=10.10.10.1 \
  bash -c "$(curl -fsSL https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main/ct/minio.sh)"
```

## メモリの考え方（重要）

- LXC は VM よりオーバーヘッドが小さく、ホストとカーネルを共有します。それでも各コンテナの `var_ram` は上限として確保されるため、**全コンテナの合計 + ホスト用の余裕**が物理 RAM に収まるようにします。
- 目安: ホストに最低 2–4GB を残す（ZFS 利用時は ARC 分をさらに見込む）。
- 全 8 サービスの既定合計は約 **14GB**。64GB マシンなら余裕、16GB でも主要サービスは構築可能です。

## ネットワーク / IP

- **DHCP** なら各コンテナの IP は起動後に割り当てられ、スクリプト末尾に表示されます。
- **固定 IP** 運用では、サービス間参照（Grafana→Prometheus、Metabase→PostgreSQL 等）に固定 IP を使うと安定します。
