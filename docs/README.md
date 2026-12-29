# Linux NAS with automated, monitored backups

A small file server on Azure that copies itself to a separate backup server every day and reports to team chat.
It is a lab project built with two Ubuntu virtual machines.

```mermaid
flowchart LR
  PC[Windows laptop] -->|shared folder over Tailscale| MAIN[Main server]
  MAIN -->|rsync over SSH, every day at 02:00| BACKUP[Backup server<br>no internet access]
  MAIN -->|result card by webhook| CHAT[Team chat]
```

## What it does

- **Shares a folder** with Windows through Samba. The share is never open to the internet.
- **Backs up every day** to the second server with rsync, SSH and cron, and keeps the newest 14 backups.
- **Saves space.** Each backup looks like a full copy, but files that did not change are stored only once.
- **Verifies each backup.** It checks the connection and both disks, then compares the size of the two copies.
- **Sends a card to the chat**: green when a backup finishes, amber for a warning, red when it fails.
- **Checks itself every day** and warns if the last backup is too old, a disk is nearly full, or the backup server is out of reach.
- **Restores safely.** Restored files go into a separate folder, so nothing is overwritten.

## Files

| File | What it is |
| --- | --- |
| [`nas-backup`](nas-backup) | The backup, check and restore script |
| [`install.sh`](install.sh) | Sets up the main server |
| [`azure/`](azure) | Terraform code for the network, firewall, servers and disks |
| [`config/`](config) | Example settings, the cron schedule and the Samba share |
| [`docs/setup.md`](docs/setup.md) | Step-by-step setup |
| [`tests/run-tests.sh`](tests/run-tests.sh) | Tests that run on small temporary disks |

## Commands

```bash
sudo nas-backup run                               # back up now
sudo nas-backup check                             # look for problems
sudo nas-backup list                              # show the backups
sudo nas-backup restore latest docs/report.txt    # get a file back
sudo nas-backup test-alert                        # send a test card
journalctl -t nas-backup                          # read the log
```

## Design choices

- **The backup server has no public address and no internet access.** Only the main server can reach it, and only over SSH.
- **The script stops if a disk is not mounted.** Otherwise the backup would quietly fill the system disk.
- **A backup gets its final name only when it is complete**, so a half-finished copy is never mistaken for a good one.
- **The daily check is separate from the backup.** If the backup never starts, it cannot report its own failure. The check can.
- **The backup user has no password and no admin rights.** rsync still keeps the owner and permissions of every file.
- **The webhook address is a secret.** It lives in `/etc/nas-backup.conf`, which only root can read, and not in this repository.

## Limits

- Both servers are in one Azure region. A copy in another region would be the next step.
- The main server can delete old backups, so someone who takes over that server could delete them too.
- The backup server cannot download security updates while it has no internet access.
- If the main server is off, it cannot send a warning.

## Tests

`sudo bash tests/run-tests.sh` makes real backups on temporary disks. It covers restoring an old version,
a full disk, a missing disk, a lost connection, two backups at once, and the chat being down.
