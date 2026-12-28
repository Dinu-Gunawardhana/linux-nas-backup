#!/usr/bin/env bash
# Tests nas-backup on small temporary disks. Your real files, backups and chat are not touched.
# Run it with: sudo bash tests/run-tests.sh
set -euo pipefail

(( EUID == 0 )) || { echo "Run it like this: sudo bash tests/run-tests.sh" >&2; exit 1; }

NAS_BACKUP="$(cd "$(dirname "$0")/.." && pwd)/nas-backup"
WORK=$(mktemp -d)
DATA=$WORK/data
BACKUP=$WORK/backup
MESSAGES=$WORK/messages
export NAS_BACKUP_CONF=$WORK/test.conf
SERVER_PID=''

cleanup() {
  [[ -z $SERVER_PID ]] || kill "$SERVER_PID" 2>/dev/null || true
  umount "$DATA" "$BACKUP" 2>/dev/null || true
  rm -rf --one-file-system "$WORK"
}
trap cleanup EXIT

PASSED=0
FAILED=0
expect() {
  local title=$1
  shift
  if "$@"; then
    echo "PASS  $title"
    PASSED=$((PASSED + 1))
  else
    echo "FAIL  $title"
    FAILED=$((FAILED + 1))
  fi
}
nas() { bash "$NAS_BACKUP" "$@" >>"$WORK/output" 2>&1; }
nas_fails() { ! nas "$@"; }
newest() { bash "$NAS_BACKUP" list | tail -n 1; }
count() { bash "$NAS_BACKUP" list | wc -l; }
last_message_has() { tail -n 1 "$MESSAGES" | grep -Fq -- "$1"; }
inode() { stat -c %i "$1"; }

# A pretend ssh that runs the command on this machine, so one computer plays both servers.
mkdir "$WORK/bin"
cat >"$WORK/bin/ssh" <<'SSH'
#!/usr/bin/env bash
[[ ! -e $FAKE_SSH_DOWN ]] || exit 255
while [[ $1 == -* ]]; do shift 2; done
shift
exec bash -c "$*"
SSH
chmod +x "$WORK/bin/ssh"
export PATH=$WORK/bin:$PATH FAKE_SSH_DOWN=$WORK/ssh-is-down

# Two small disks, made from files.
mkdir "$DATA" "$BACKUP"
truncate -s 32M "$WORK/data.img" "$WORK/backup.img"
mkfs.ext4 -q "$WORK/data.img"
mkfs.ext4 -q "$WORK/backup.img"
mount -o loop "$WORK/data.img" "$DATA"
mount -o loop "$WORK/backup.img" "$BACKUP"

# A pretend chat server that writes each message to a file.
: >"$MESSAGES"
python3 - "$MESSAGES" "$WORK/port" <<'PY' &
import http.server, os, sys

class Chat(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        with open(sys.argv[1], "ab") as messages:
            messages.write(body + b"\n")
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", 0), Chat)
with open(sys.argv[2] + ".new", "w") as port:
    port.write(str(server.server_port))
os.rename(sys.argv[2] + ".new", sys.argv[2])
server.serve_forever()
PY
SERVER_PID=$!
for _ in {1..50}; do [[ -e $WORK/port ]] && break; sleep 0.1; done

cat >"$NAS_BACKUP_CONF" <<CONF
SOURCE_DIR=$DATA
BACKUP_HOST=nasbackup@backup.test
BACKUP_DIR=$BACKUP
KEEP_SNAPSHOTS=3
WEBHOOK_TYPE=discord
WEBHOOK_URL=http://127.0.0.1:$(cat "$WORK/port")/
CONF

expect "check warns when there is no backup yet" nas_fails check
expect "the warning reaches the chat" last_message_has "No backup has finished yet"

mkdir "$DATA/my docs"
echo "version 1" >"$DATA/my docs/report.txt"
echo "same" >"$DATA/unchanged.txt"
expect "first backup works" nas run
first=$(newest)
expect "the file is in the backup" cmp -s "$DATA/my docs/report.txt" "$BACKUP/$first/my docs/report.txt"
expect "success reaches the chat" last_message_has '"title":"✅ Backup finished"'
expect "the card says that the sizes match" last_message_has "✅ Sizes match"
expect "check passes after a backup" nas check

sleep 1.1
echo "version 2, edited" >"$DATA/my docs/report.txt"
rm "$DATA/unchanged.txt"
echo "same" >"$DATA/kept.txt"
expect "second backup works" nas run
second=$(newest)
expect "the old version is still in the first backup" grep -q "version 1" "$BACKUP/$first/my docs/report.txt"
expect "the deleted file is still in the first backup" test -e "$BACKUP/$first/unchanged.txt"

expect "restore works" nas restore "$first" "my docs/report.txt"
expect "the old version comes back" grep -q "version 1" "$DATA/restored/$first/my docs/report.txt"
expect "the current file is not overwritten" grep -q "version 2" "$DATA/my docs/report.txt"
expect "restore says when a file is not in the backup" nas_fails restore latest "no-such-file.txt"
expect "restore refuses a path outside the backup" nas_fails restore latest "../$first/unchanged.txt"

sleep 1.1
expect "third backup works" nas run
third=$(newest)
expect "unchanged files share the same space" \
  test "$(inode "$BACKUP/$second/kept.txt")" = "$(inode "$BACKUP/$third/kept.txt")"
expect "restored files are not backed up again" test ! -e "$BACKUP/$third/restored"

sleep 1.1
expect "fourth backup works" nas run
expect "only the newest 3 backups are kept" test "$(count)" = 3
expect "the oldest backup was deleted" test ! -e "$BACKUP/$first"

sleep 1.1
before=$(newest)
head -c 25M /dev/urandom >"$DATA/big.bin"
head -c 20M /dev/urandom >"$BACKUP/filler"
expect "a full backup disk makes the backup fail" nas_fails run
expect "the failure reaches the chat" last_message_has "Backup failed"
expect "a failed backup is not listed" test "$(newest)" = "$before"
rm "$DATA/big.bin" "$BACKUP/filler"
expect "the next backup works again" nas run

mv "$BACKUP/$(newest)" "$BACKUP/2020-01-01_020000"
rm -rf "$BACKUP"/202[1-9]-*
expect "check warns when the last backup is old" nas_fails check
expect "the old backup warning reaches the chat" last_message_has "hours old"

exec 8<"$DATA"
flock 8
expect "two backups cannot run together" nas_fails run
exec 8<&-

umount "$BACKUP"
expect "a missing backup disk makes the backup fail" nas_fails run
expect "the missing disk reaches the chat" last_message_has "backup disk is not mounted"
expect "nothing is written to the system disk" test -z "$(ls -A "$BACKUP")"
mount -o loop "$WORK/backup.img" "$BACKUP"

touch "$FAKE_SSH_DOWN"
expect "a backup server that is down makes the backup fail" nas_fails run
expect "the lost connection reaches the chat" last_message_has "cannot connect to the backup server"
expect "check notices the lost connection" nas_fails check
rm "$FAKE_SSH_DOWN"

sed -i 's/^WEBHOOK_TYPE=.*/WEBHOOK_TYPE=slack/' "$NAS_BACKUP_CONF"
expect "Slack and Google Chat messages work" nas test-alert
expect "they use the text field" last_message_has '{"text":'

kill "$SERVER_PID"
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=''
expect "a backup still works when the chat is down" nas run

echo
echo "$PASSED passed, $FAILED failed"
if (( FAILED > 0 )); then
  cat "$WORK/output"
  exit 1
fi
