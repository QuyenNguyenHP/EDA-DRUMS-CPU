# DRUMS Raspberry Pi Setup (1-Click)

This repository includes `setup_raspi.sh`, a single-run bash script that automates the manual steps from `DRUMS_CPU_CONFIGURATION_TUTORIAL_MANUALY.pdf`. Each step prints a terminal notification so you can track progress.

## What it configures
- OS update/upgrade and required packages
- Python packages: `schedule`, `watchdog`, `pymodbus==3.6.8`
- I2C enable
- Optional WiFi + hostname
- Disable 64-bit mode (`arm_64bit=0`)
- Create folders under `/home/drums`
- Copy scripts and install systemd services
- SSH hardening (only if authorized keys are provided)
- GPG key import (if key files are present)
- UFW rules and enable
- Fail2Ban install and configuration
- Optional static IP config

## Prerequisites
- Raspberry Pi OS (Debian 11 Bullseye recommended)
- This repo copied to the Raspberry Pi
- Run as `root` or with `sudo`

## Quick start
1) Copy repo to the Raspberry Pi
2) Run the script:
```bash
cd /path/to/DRUMS_EDA_CPU
chmod +x setup_raspi.sh
sudo ./setup_raspi.sh
```

## Optional configuration (environment variables)
You can pass values inline before running the script:

```bash
sudo DRUMS_USER=drums \
  AUTHORIZED_KEYS_FILE=/home/drums/authorized_keys \
  WIFI_SSID="YourWifi" \
  WIFI_PSK="YourPassword" \
  HOSTNAME_NEW="drums-cpu" \
  STATIC_IP_ETH0="192.168.100.10/24" \
  REPO_DIR="/home/drums/DRUMS_EDA_CPU" \
  ./setup_raspi.sh
```

### Notes
- **SSH hardening** is skipped unless `AUTHORIZED_KEYS_FILE` is set and non-empty. This prevents locking yourself out.
- **Static IP**: the script appends a block to `/etc/dhcpcd.conf` when `STATIC_IP_ETH0` is provided.
- **64-bit disable**: changing `arm_64bit=0` requires a reboot to take effect.
- **HMI service**: the PDF references `hmi_to_dgs.py`; this repo uses `hmi.py`. If you have a different script, update the service file after running.

## After running
- Reboot the Raspberry Pi:
```bash
sudo reboot
```
- Check service status:
```bash
systemctl status cpu-governor.service modbus.service zip.service encryptzip.service send_asc.service pulse.service hmi.service photo.service
```
