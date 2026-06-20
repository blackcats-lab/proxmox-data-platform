#!/usr/bin/env bash
# MinIO install script — runs INSIDE the LXC (as root).
# Part of blackcats-lab/proxmox-data-platform (custom; modeled on community-scripts).
# License: MIT
#
# Installs the MinIO server + client, creates a service user and data directory,
# generates root credentials, writes /etc/default/minio, and registers a systemd
# service. Credentials are saved to /root/minio.creds and echoed at the end so the
# host-side creator (ct/minio.sh) can display them.
#
# Optional environment overrides:
#   MINIO_ROOT_USER      pre-set the root user (default: admin_<random>)
#   MINIO_ROOT_PASSWORD  pre-set the root password (default: 24-char random)
#   MINIO_DATA_DIR       data directory (default: /mnt/data)

set -eu
export DEBIAN_FRONTEND=noninteractive

YW=$'\033[33m'; GN=$'\033[1;92m'; RD=$'\033[01;31m'; CL=$'\033[m'
msg_info() { echo -e " ${YW}\u2699 ${1}...${CL}"; }
msg_ok()   { echo -e " ${GN}\u2714 ${1}${CL}"; }
msg_err()  { echo -e " ${RD}\u2716 ${1}${CL}"; }

# --- base packages ---
msg_info "Updating base system"
apt-get update -qq
apt-get install -y -qq curl ca-certificates >/dev/null
msg_ok "Base system ready"

# --- architecture ---
case "$(dpkg --print-architecture)" in
  amd64) ARCH=amd64 ;;
  arm64) ARCH=arm64 ;;
  *) msg_err "Unsupported architecture: $(dpkg --print-architecture)"; exit 1 ;;
esac

# --- binaries ---
msg_info "Downloading MinIO server and client (${ARCH})"
curl -fsSL "https://dl.min.io/server/minio/release/linux-${ARCH}/minio" -o /usr/local/bin/minio
curl -fsSL "https://dl.min.io/client/mc/release/linux-${ARCH}/mc" -o /usr/local/bin/mc
chmod +x /usr/local/bin/minio /usr/local/bin/mc
MINIO_VER="$(/usr/local/bin/minio --version 2>/dev/null | head -1 || true)"
msg_ok "Installed ${MINIO_VER:-MinIO}"

# --- service user + data dir ---
msg_info "Creating service user and data directory"
groupadd -r minio-user 2>/dev/null || true
id -u minio-user >/dev/null 2>&1 || useradd -r -g minio-user -s /sbin/nologin minio-user
DATA_DIR="${MINIO_DATA_DIR:-/mnt/data}"
mkdir -p "$DATA_DIR"
chown -R minio-user:minio-user "$DATA_DIR"
msg_ok "Data directory ${DATA_DIR} ready"

# --- credentials + config ---
msg_info "Generating credentials and configuration"
ROOT_USER="${MINIO_ROOT_USER:-admin_$(tr -dc 'a-z0-9' </dev/urandom | head -c 6)}" || true
ROOT_PASS="${MINIO_ROOT_PASSWORD:-$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)}" || true
cat >/etc/default/minio <<CONF
# MinIO server configuration (read by minio.service)
MINIO_ROOT_USER=${ROOT_USER}
MINIO_ROOT_PASSWORD=${ROOT_PASS}
MINIO_VOLUMES="${DATA_DIR}"
MINIO_OPTS="--console-address :9001"
CONF
chmod 600 /etc/default/minio
msg_ok "Configuration written to /etc/default/minio"

# --- systemd service ---
msg_info "Creating systemd service"
cat >/etc/systemd/system/minio.service <<'UNIT'
[Unit]
Description=MinIO
Documentation=https://min.io/docs/minio/linux/index.html
Wants=network-online.target
After=network-online.target
AssertFileIsExecutable=/usr/local/bin/minio

[Service]
Type=notify
WorkingDirectory=/usr/local
User=minio-user
Group=minio-user
ProtectProc=invisible
EnvironmentFile=/etc/default/minio
ExecStartPre=/bin/bash -c "if [ -z \"${MINIO_VOLUMES}\" ]; then echo \"MINIO_VOLUMES not set in /etc/default/minio\"; exit 1; fi"
ExecStart=/usr/local/bin/minio server $MINIO_OPTS $MINIO_VOLUMES
Restart=always
LimitNOFILE=65536
TasksMax=infinity
TimeoutStopSec=infinity
SendSIGKILL=no

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable -q --now minio
msg_ok "MinIO service started"

# --- persist + emit credentials ---
cat >/root/minio.creds <<CREDS
MINIO_ROOT_USER=${ROOT_USER}
MINIO_ROOT_PASSWORD=${ROOT_PASS}
CREDS
chmod 600 /root/minio.creds

echo "MINIO_ROOT_USER=${ROOT_USER}"
echo "MINIO_ROOT_PASSWORD=${ROOT_PASS}"
