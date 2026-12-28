#!/usr/bin/env bash
# Sets up the main server: the shared folder, the backup script and its schedule.
# It is safe to run again: your settings, schedule and SSH key are kept.
set -euo pipefail

if (( EUID != 0 )) || [[ -z ${SUDO_USER:-} ]]; then
  echo "Run it like this: sudo bash install.sh" >&2
  exit 1
fi
cd "$(dirname "$0")"
mountpoint -q /srv/nas || { echo "The data disk is not mounted at /srv/nas yet." >&2; exit 1; }

apt-get update -qq
apt-get install -y -qq cron curl jq rsync samba

# The shared folder. Everyone in the "nas" group can use it.
groupadd --force nas
usermod -aG nas "$SUDO_USER"
chown root:nas /srv/nas
chmod 2770 /srv/nas
if ! grep -q '^\[nas\]' /etc/samba/smb.conf; then
  cat config/samba-share.conf >>/etc/samba/smb.conf
  systemctl restart smbd
fi

install -m 755 nas-backup /usr/local/sbin/nas-backup

# Only root may read the settings, because they hold the webhook address.
if [[ ! -e /etc/nas-backup.conf ]]; then
  install -m 600 config/nas-backup.conf.example /etc/nas-backup.conf
fi
if [[ ! -e /etc/cron.d/nas-backup ]]; then
  install -m 644 config/nas-backup.cron /etc/cron.d/nas-backup
fi

# The key that lets this server log in to the backup server.
if [[ ! -e /root/.ssh/nas_backup ]]; then
  install -d -m 700 /root/.ssh
  ssh-keygen -q -t ed25519 -N '' -C nas-backup -f /root/.ssh/nas_backup
fi

echo
echo "Installed. Copy this whole line. You need it on the backup server:"
echo
echo "restrict $(cat /root/.ssh/nas_backup.pub)"
