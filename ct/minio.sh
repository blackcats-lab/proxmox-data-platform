#!/usr/bin/env bash
# MinIO LXC creator — run this on the Proxmox VE node shell (as root).
# Part of blackcats-lab/proxmox-data-platform (custom; modeled on community-scripts).
# License: MIT
#
# Unlike the other services in this repo, MinIO has no upstream community-scripts
# installer, so this script is fully self-contained: it creates an unprivileged
# Debian 13 LXC with `pct`, then runs install/minio-install.sh inside it.
#
# Usage (on the Proxmox node shell):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main/ct/minio.sh)"
#
# Override defaults by exporting variables before running, e.g.:
#   var_ram=4096 var_disk=200 STORAGE=local-zfs CTID=120 \
#     bash -c "$(curl -fsSL .../ct/minio.sh)"

set -euo pipefail

# ---------- settings (override via environment) ----------
REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/blackcats-lab/proxmox-data-platform/main}"
APP="MinIO"
var_cpu="${var_cpu:-2}"                          # vCPU cores
var_ram="${var_ram:-2048}"                        # MB
var_disk="${var_disk:-8}"                         # GB (rootfs)
CT_HOSTNAME="${CT_HOSTNAME:-minio}"               # container hostname
BRIDGE="${BRIDGE:-vmbr0}"                          # network bridge
STORAGE="${STORAGE:-local-lvm}"                   # rootfs storage pool
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"     # storage holding LXC templates
NET="${NET:-dhcp}"                                # "dhcp" or static CIDR e.g. 10.10.10.20/24
GATEWAY="${GATEWAY:-}"                             # required when NET is a static CIDR
CTID="${CTID:-$(pvesh get /cluster/nextid 2>/dev/null || echo 900)}"

# ---------- presentation ----------
YW=$'\033[33m'; GN=$'\033[1;92m'; RD=$'\033[01;31m'; BL=$'\033[36m'; CL=$'\033[m'
msg_info() { echo -e " ${YW}\u2699 ${1}...${CL}"; }
msg_ok()   { echo -e " ${GN}\u2714 ${1}${CL}"; }
msg_err()  { echo -e " ${RD}\u2716 ${1}${CL}"; }

command -v pct >/dev/null 2>&1 || { msg_err "This script must run on a Proxmox VE node (pct not found)."; exit 1; }

echo -e "${BL}== ${APP} LXC ==${CL}"
echo -e "  CTID=${CTID}  hostname=${CT_HOSTNAME}  cores=${var_cpu}  ram=${var_ram}MB  disk=${var_disk}GB"
echo -e "  rootfs=${STORAGE}  bridge=${BRIDGE}  net=${NET}  os=debian-13"

# ---------- ensure template ----------
msg_info "Checking LXC template"
pveam update >/dev/null 2>&1 || true
TEMPLATE="$(pveam available --section system | awk '/debian-13-standard/ {print $2}' | sort -V | tail -1)"
[[ -n "$TEMPLATE" ]] || { msg_err "No debian-13-standard template found via 'pveam available'."; exit 1; }
if ! pveam list "$TEMPLATE_STORAGE" 2>/dev/null | grep -q "$TEMPLATE"; then
  msg_info "Downloading template ${TEMPLATE}"
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE" >/dev/null
fi
TEMPLATE_REF="${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}"
msg_ok "Template ${TEMPLATE}"

# ---------- network ----------
if [[ "$NET" == "dhcp" ]]; then
  NETCONF="name=eth0,bridge=${BRIDGE},ip=dhcp"
else
  [[ -n "$GATEWAY" ]] || { msg_err "Static NET (${NET}) requires GATEWAY=<gateway-ip>."; exit 1; }
  NETCONF="name=eth0,bridge=${BRIDGE},ip=${NET},gw=${GATEWAY}"
fi

# ---------- create + start ----------
msg_info "Creating LXC ${CTID}"
pct create "$CTID" "$TEMPLATE_REF" \
  --hostname "$CT_HOSTNAME" \
  --cores "$var_cpu" \
  --memory "$var_ram" \
  --rootfs "${STORAGE}:${var_disk}" \
  --net0 "$NETCONF" \
  --unprivileged 1 \
  --features nesting=1 \
  --onboot 1 \
  --ostype debian >/dev/null
msg_ok "Created LXC ${CTID}"

msg_info "Starting container"
pct start "$CTID" >/dev/null
IP=""
for _ in $(seq 1 30); do
  IP="$(pct exec "$CTID" -- hostname -I 2>/dev/null | awk '{print $1}')" || true
  [[ -n "$IP" ]] && break
  sleep 2
done
msg_ok "Container started (IP: ${IP:-pending})"

# ---------- install MinIO inside the container ----------
msg_info "Installing ${APP} inside the container"
pct exec "$CTID" -- bash -c "$(curl -fsSL "${REPO_RAW}/install/minio-install.sh")"
msg_ok "${APP} installed"

# ---------- read back credentials + final info ----------
[[ -n "$IP" ]] || IP="$(pct exec "$CTID" -- hostname -I 2>/dev/null | awk '{print $1}')" || true
CREDS="$(pct exec "$CTID" -- cat /root/minio.creds 2>/dev/null || true)"
RU="$(printf '%s\n' "$CREDS" | awk -F= '/MINIO_ROOT_USER/{print $2}')"
RP="$(printf '%s\n' "$CREDS" | awk -F= '/MINIO_ROOT_PASSWORD/{print $2}')"

echo
echo -e "${GN}\u2714 ${APP} setup completed!${CL}"
echo -e "${YW}Access it using the following URLs:${CL}"
echo -e "  API     : ${BL}http://${IP:-<container-ip>}:9000${CL}"
echo -e "  Console : ${BL}http://${IP:-<container-ip>}:9001${CL}"
echo -e "${YW}Root credentials (also saved in the container at /root/minio.creds):${CL}"
echo -e "  User    : ${RU:-<see /root/minio.creds>}"
echo -e "  Password: ${RP:-<see /root/minio.creds>}"
