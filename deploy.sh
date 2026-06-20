#!/usr/bin/env bash
# deploy.sh — uniform launcher for the data-platform LXC services.
# Run on the Proxmox VE node shell (as root).
#
# Lets you specify resources AT CREATION TIME with flags, for both the official
# community-scripts services (fetched at run time, not bundled) and the custom
# MinIO script in this repository.
#
# Usage:
#   ./deploy.sh <service> [--cpu N] [--ram MB] [--disk GB] [options]
#   ./deploy.sh list
#   ./deploy.sh --help
#
# Services:
#   traefik postgresql airflow jupyter metabase prometheus grafana minio
#
# Common flags (all services):
#   --cpu N          vCPU cores            (sets var_cpu)
#   --ram MB         memory in MB          (sets var_ram)
#   --disk GB        rootfs size in GB     (sets var_disk)
#   --os NAME        debian | ubuntu       (sets var_os; official scripts only)
#   --os-version V   e.g. 13 / 24.04       (sets var_version; official only)
#
# MinIO-only flags:
#   --ctid ID        container ID
#   --hostname NAME  container hostname
#   --storage POOL   rootfs storage (e.g. local-lvm, local-zfs)
#   --bridge BR      network bridge (e.g. vmbr0)
#   --net VALUE      "dhcp" or static CIDR (e.g. 10.10.10.20/24)
#   --gateway IP     gateway (required with a static --net)
#
# Notes:
# - The official 7 are NOT bundled; they are fetched from community-scripts at
#   run time. They show a whiptail menu: choose "Default Settings" to apply the
#   specs you passed here, or "Advanced Settings" to fine-tune further.
# - MinIO runs unattended (no menu); all flags above take effect directly.

set -euo pipefail

# Base of THIS repository (change on fork, or override via env).
REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main}"
CS="https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct"
CSD="https://raw.githubusercontent.com/community-scripts/ProxmoxVED/main/ct"

declare -A URL=(
  [traefik]="$CS/traefik.sh"
  [postgresql]="$CS/postgresql.sh"
  [jupyter]="$CS/jupyternotebook.sh"
  [metabase]="$CS/metabase.sh"
  [prometheus]="$CS/prometheus.sh"
  [grafana]="$CS/grafana.sh"
  [airflow]="$CSD/apache-airflow.sh"
  [minio]="$REPO_RAW/ct/minio.sh"
)

# Recommended deploy order (used by `list`).
ORDER=(postgresql minio prometheus grafana airflow jupyter metabase traefik)

usage() {
  cat <<'USAGE'
deploy.sh — create a data-platform service as an LXC, with custom specs.

Usage:
  ./deploy.sh <service> [--cpu N] [--ram MB] [--disk GB] [options]
  ./deploy.sh list
  ./deploy.sh --help

Services: traefik postgresql airflow jupyter metabase prometheus grafana minio

Common flags (all services):
  --cpu N          vCPU cores
  --ram MB         memory in MB
  --disk GB        rootfs size in GB
  --os NAME        debian | ubuntu        (official scripts only)
  --os-version V   e.g. 13 / 24.04        (official scripts only)

MinIO-only flags:
  --ctid ID --hostname NAME --storage POOL --bridge BR --net dhcp|CIDR --gateway IP

Examples:
  ./deploy.sh postgresql --cpu 4 --ram 8192 --disk 100
  ./deploy.sh minio --cpu 2 --ram 4096 --disk 500 --storage local-zfs \
      --net 10.10.10.20/24 --gateway 10.10.10.1

Note: official 7 are fetched from community-scripts at run time (not bundled)
and show a menu — pick "Default Settings" to apply the specs you passed.
MinIO runs unattended.
USAGE
}

[[ $# -ge 1 ]] || { usage; exit 1; }

case "$1" in
  -h|--help) usage; exit 0 ;;
  list)
    echo "Available services (recommended order):"
    for s in "${ORDER[@]}"; do
      if [[ "$s" == "minio" ]]; then echo "  - $s   (this repository, custom)"; else echo "  - $s"; fi
    done
    exit 0 ;;
esac

SERVICE="$1"; shift
[[ -n "${URL[$SERVICE]:-}" ]] || { echo "Unknown service: $SERVICE"; echo "Run './deploy.sh list' to see services."; exit 1; }

# --- parse flags ---
CPU=""; RAM=""; DISK=""; OS=""; OSVER=""
M_CTID=""; M_HOST=""; M_STORAGE=""; M_BRIDGE=""; M_NET=""; M_GW=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cpu) CPU="${2:?--cpu needs a value}"; shift 2 ;;
    --ram) RAM="${2:?--ram needs a value}"; shift 2 ;;
    --disk) DISK="${2:?--disk needs a value}"; shift 2 ;;
    --os) OS="${2:?--os needs a value}"; shift 2 ;;
    --os-version) OSVER="${2:?--os-version needs a value}"; shift 2 ;;
    --ctid) M_CTID="${2:?--ctid needs a value}"; shift 2 ;;
    --hostname) M_HOST="${2:?--hostname needs a value}"; shift 2 ;;
    --storage) M_STORAGE="${2:?--storage needs a value}"; shift 2 ;;
    --bridge) M_BRIDGE="${2:?--bridge needs a value}"; shift 2 ;;
    --net) M_NET="${2:?--net needs a value}"; shift 2 ;;
    --gateway) M_GW="${2:?--gateway needs a value}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1"; echo "Run './deploy.sh --help'."; exit 1 ;;
  esac
done

# --- export common var_* (consumed by official scripts AND minio.sh) ---
[[ -n "$CPU" ]]   && export var_cpu="$CPU"
[[ -n "$RAM" ]]   && export var_ram="$RAM"
[[ -n "$DISK" ]]  && export var_disk="$DISK"
[[ -n "$OS" ]]    && export var_os="$OS"
[[ -n "$OSVER" ]] && export var_version="$OSVER"

# --- MinIO-specific env / warnings ---
if [[ "$SERVICE" == "minio" ]]; then
  [[ -n "$M_CTID" ]]    && export CTID="$M_CTID"
  [[ -n "$M_HOST" ]]    && export CT_HOSTNAME="$M_HOST"
  [[ -n "$M_STORAGE" ]] && export STORAGE="$M_STORAGE"
  [[ -n "$M_BRIDGE" ]]  && export BRIDGE="$M_BRIDGE"
  [[ -n "$M_NET" ]]     && export NET="$M_NET"
  [[ -n "$M_GW" ]]      && export GATEWAY="$M_GW"
else
  if [[ -n "$M_CTID$M_HOST$M_STORAGE$M_BRIDGE$M_NET$M_GW" ]]; then
    echo "Note: --ctid/--hostname/--storage/--bridge/--net/--gateway apply to 'minio' only."
    echo "      For official scripts, set CTID/storage/network in the whiptail Advanced Settings."
  fi
fi

echo "Deploying '${SERVICE}' from:"
echo "  ${URL[$SERVICE]}"
if [[ -n "$CPU$RAM$DISK$OS$OSVER" ]]; then
  echo "Specs: cpu=${CPU:-default} ram=${RAM:-default}MB disk=${DISK:-default}GB os=${OS:-default}${OSVER:+ version=$OSVER}"
fi
if [[ "$SERVICE" != "minio" ]]; then
  echo '→ A community-scripts menu will appear. Choose "Default Settings" to apply these specs (or "Advanced Settings" to adjust further).'
fi
echo

exec bash -c "$(curl -fsSL "${URL[$SERVICE]}")"
