#!/usr/bin/env bash
set -euo pipefail

log() { echo "[DRUMS] $*"; }

run_step() {
  local msg="$1"
  shift
  log "START: $msg"
  if "$@"; then
    log "OK: $msg"
  else
    log "FAIL: $msg"
    exit 1
  fi
}

run_step_cmd() {
  local msg="$1"
  local cmd="$2"
  log "START: $msg"
  if bash -c "$cmd"; then
    log "OK: $msg"
  else
    log "FAIL: $msg"
    exit 1
  fi
}

if [[ "${EUID}" -ne 0 ]]; then
  log "Please run as root (sudo)."
  exit 1
fi

DRUMS_USER="${DRUMS_USER:-drums}"
AUTHORIZED_KEYS_FILE="${AUTHORIZED_KEYS_FILE:-}"
WIFI_SSID="${WIFI_SSID:-}"
WIFI_PSK="${WIFI_PSK:-}"
HOSTNAME_NEW="${HOSTNAME_NEW:-}"
STATIC_IP_ETH0="${STATIC_IP_ETH0:-}"
REPO_DIR="${REPO_DIR:-$(pwd)}"

BOOT_CONFIG="/boot/config.txt"
if [[ -f /boot/firmware/config.txt ]]; then
  BOOT_CONFIG="/boot/firmware/config.txt"
fi

run_step_cmd "APT update" "apt-get update"
run_step_cmd "APT upgrade" "DEBIAN_FRONTEND=noninteractive apt-get -y upgrade"
run_step_cmd "Install base packages" "DEBIAN_FRONTEND=noninteractive apt-get -y install curl python3-pip ufw fail2ban gnupg"
run_step_cmd "Install python packages" "python3 -m pip install --upgrade pip && python3 -m pip install schedule watchdog pymodbus==3.6.8"

if command -v raspi-config >/dev/null 2>&1; then
  run_step_cmd "Enable I2C" "raspi-config nonint do_i2c 0"
else
  log "SKIP: raspi-config not found, cannot enable I2C automatically"
fi

if [[ -n "${WIFI_SSID}" && -n "${WIFI_PSK}" && $(command -v raspi-config >/dev/null 2>&1; echo $?) -eq 0 ]]; then
  run_step_cmd "Configure WiFi" "raspi-config nonint do_wifi_ssid_passphrase \"${WIFI_SSID}\" \"${WIFI_PSK}\""
else
  log "SKIP: WiFi not configured (set WIFI_SSID/WIFI_PSK to enable)"
fi

if [[ -n "${HOSTNAME_NEW}" && $(command -v raspi-config >/dev/null 2>&1; echo $?) -eq 0 ]]; then
  run_step_cmd "Set hostname" "raspi-config nonint do_hostname \"${HOSTNAME_NEW}\""
else
  log "SKIP: Hostname not configured (set HOSTNAME_NEW to enable)"
fi

run_step_cmd "Disable 64-bit mode" "if grep -q '^arm_64bit=' \"$BOOT_CONFIG\"; then sed -i 's/^arm_64bit=.*/arm_64bit=0/' \"$BOOT_CONFIG\"; else echo 'arm_64bit=0' >> \"$BOOT_CONFIG\"; fi"

run_step_cmd "Create user folders" "install -d -m 755 /home/${DRUMS_USER}/{acs,zip,csv,archive,scripts} && chown -R ${DRUMS_USER}:${DRUMS_USER} /home/${DRUMS_USER}"

run_step_cmd "Copy python scripts" "install -m 755 \"${REPO_DIR}/modbus.py\" \"/home/${DRUMS_USER}/scripts/modbus.py\" && \
install -m 755 \"${REPO_DIR}/zip_csv.py\" \"/home/${DRUMS_USER}/scripts/zip_csv.py\" && \
install -m 755 \"${REPO_DIR}/encrypt_zip_file.py\" \"/home/${DRUMS_USER}/scripts/encrypt_zip_file.py\" && \
install -m 755 \"${REPO_DIR}/send_asc_scp.py\" \"/home/${DRUMS_USER}/scripts/send_asc_scp.py\" && \
install -m 755 \"${REPO_DIR}/pulse.py\" \"/home/${DRUMS_USER}/scripts/pulse.py\" && \
install -m 755 \"${REPO_DIR}/hmi.py\" \"/home/${DRUMS_USER}/scripts/hmi.py\" && \
install -m 755 \"${REPO_DIR}/photo_capture.py\" \"/home/${DRUMS_USER}/scripts/photo_capture.py\""

if [[ -n "${AUTHORIZED_KEYS_FILE}" && -s "${AUTHORIZED_KEYS_FILE}" ]]; then
  run_step_cmd "Install authorized_keys" "install -d -m 700 /home/${DRUMS_USER}/.ssh && \
cat \"${AUTHORIZED_KEYS_FILE}\" > /home/${DRUMS_USER}/.ssh/authorized_keys && \
chown -R ${DRUMS_USER}:${DRUMS_USER} /home/${DRUMS_USER}/.ssh && \
chmod 600 /home/${DRUMS_USER}/.ssh/authorized_keys"
  run_step_cmd "Harden SSH config" "cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak && \
sed -i 's/^#\\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config && \
sed -i 's/^#\\?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' /etc/ssh/sshd_config && \
sed -i 's/^#\\?UsePAM.*/UsePAM no/' /etc/ssh/sshd_config && \
sed -i 's/^#\\?PubkeyAuthentication.*/PubkeyAuthentication yes/' /etc/ssh/sshd_config"
  run_step_cmd "Restart SSH" "systemctl restart ssh"
else
  log "SKIP: authorized_keys not provided (set AUTHORIZED_KEYS_FILE to enable SSH hardening)"
fi

if [[ -f "${REPO_DIR}/drums_romel_pub.key" ]]; then
  run_step_cmd "Import GPG public key" "sudo -u ${DRUMS_USER} gpg --import \"${REPO_DIR}/drums_romel_pub.key\""
else
  log "SKIP: drums_romel_pub.key not found"
fi

if [[ -f "${REPO_DIR}/drums_romel_sec.key" ]]; then
  run_step_cmd "Import GPG private key (root)" "gpg --import \"${REPO_DIR}/drums_romel_sec.key\""
else
  log "SKIP: drums_romel_sec.key not found"
fi

run_step_cmd "Create cpu-governor service" "cat > /etc/systemd/system/cpu-governor.service <<'EOF'\n[Unit]\nDescription=Set scaling governor to performance\nAfter=multi-user.target\nBefore=zkbootrtc.service\n\n[Service]\nType=oneshot\nExecStart=/bin/sh -c 'echo performance > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor'\n\n[Install]\nWantedBy=multi-user.target\nEOF"

run_step_cmd "Create modbus service" "cat > /etc/systemd/system/modbus.service <<'EOF'\n[Unit]\nDescription=modbus\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/modbus.py\nRestart=always\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Create zip service" "cat > /etc/systemd/system/zip.service <<'EOF'\n[Unit]\nDescription=Encrypt Zip Files\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/zip_csv.py\nRestart=always\nRestartSec=5\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Create encryptzip service" "cat > /etc/systemd/system/encryptzip.service <<'EOF'\n[Unit]\nDescription=Encrypt Zip Files\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/encrypt_zip_file.py\nRestart=always\nRestartSec=5\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Create send_asc service" "cat > /etc/systemd/system/send_asc.service <<'EOF'\n[Unit]\nDescription=Send ASC Files Service\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/send_asc_scp.py\nRestart=always\nRestartSec=5\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Create pulse service" "cat > /etc/systemd/system/pulse.service <<'EOF'\n[Unit]\nDescription=Pulse\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/pulse.py\nRestart=always\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Create hmi service" "cat > /etc/systemd/system/hmi.service <<'EOF'\n[Unit]\nDescription=HMI\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/hmi.py\nRestart=always\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Create photo service" "cat > /etc/systemd/system/photo.service <<'EOF'\n[Unit]\nDescription=Perimeter_Breach01\n\n[Service]\nType=simple\nExecStart=/usr/bin/python3 /home/${DRUMS_USER}/scripts/photo_capture.py\nRestart=always\nRestartSec=5\n\n[Install]\nWantedBy=default.target\nEOF"

run_step_cmd "Reload systemd" "systemctl daemon-reload"
run_step_cmd "Enable services" "systemctl enable cpu-governor.service modbus.service zip.service encryptzip.service send_asc.service pulse.service hmi.service photo.service"
run_step_cmd "Start services" "systemctl start cpu-governor.service modbus.service zip.service encryptzip.service send_asc.service pulse.service hmi.service photo.service"

run_step_cmd "Install UFW rules" "ufw limit 22/tcp && ufw limit 43/tcp && ufw limit 443/tcp"
run_step_cmd "Enable UFW" "ufw --force enable"
run_step_cmd "UFW status" "ufw status"

run_step_cmd "Configure Fail2Ban" "cp /etc/fail2ban/jail.conf /etc/fail2ban/jail.local && \
sed -i 's/^#\\?bantime.*/bantime = 600/' /etc/fail2ban/jail.local && \
sed -i 's/^#\\?findtime.*/findtime = 600/' /etc/fail2ban/jail.local && \
sed -i 's/^#\\?maxretry.*/maxretry = 3/' /etc/fail2ban/jail.local"
run_step_cmd "Restart Fail2Ban" "systemctl restart fail2ban"
run_step_cmd "Fail2Ban status" "fail2ban-client status"
run_step_cmd "Fail2Ban sshd status" "fail2ban-client status sshd || true"

if [[ -n "${STATIC_IP_ETH0}" ]]; then
  if ! grep -q "DRUMS static IP" /etc/dhcpcd.conf; then
    run_step_cmd "Configure static IP" "cat >> /etc/dhcpcd.conf <<'EOF'\n# DRUMS static IP\ninterface eth0\nstatic ip_address=${STATIC_IP_ETH0}\nmetric 200\ninterface eth1\nmetric 100\nEOF"
  else
    log "SKIP: Static IP block already present in /etc/dhcpcd.conf"
  fi
  run_step_cmd "Restart dhcpcd" "systemctl restart dhcpcd"
else
  log "SKIP: Static IP not configured (set STATIC_IP_ETH0 to enable)"
fi

log "Setup complete. A reboot is recommended."
