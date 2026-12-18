#!/system/bin/sh
# Device-side integration test for antiMark Guard.
# Runs as root; fixtures and state live only under /data/local/tmp.
# It never reads or writes real app data or real identifier properties.

CLI="${1:-/data/local/tmp/antimark_module/bin/antimark}"
MODULE_DIR="${CLI%/bin/antimark}"
T="/data/local/tmp/antimark_selftest.$$"
STATE="$T/state"
DATA="$T/data"
export ANTIMARK_STATE_DIR="$STATE"
export ANTIMARK_TEST_DATA_ROOT="$DATA"
unset ANTIMARK_TEST_FORCE_RUNNING
umask 077

PASS=0
FAIL=0
echo "== antimark device selftest =="
echo "temp=$T"

ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
check() {
  desc="$1"
  shift
  if "$@"; then ok "$desc"; else bad "$desc"; fi
}
cleanup() { rm -rf "$T"; }
trap cleanup EXIT INT TERM HUP

write_config() {
  dry="$1"
  maxkb="${2:-65536}"
  maxentries="${3:-1000}"
  cat > "$STATE/config.conf" <<EOF
ENABLED=1
DRY_RUN=$dry
WATCH=0
WATCH_INTERVAL=2
AFTER_EXIT_DELAY=0
MAX_BACKUP_KB=$maxkb
MAX_BACKUP_ENTRIES=$maxentries
LOG_MAX_KB=512
SYSTEM_EXTRA_ENABLE=0
IDENTITY_ENABLE=0
IDENTITY_PROPS="ro.serialno ro.boot.serialno"
IDENTITY_ROTATE_ON_CLEAN=0
EOF
  chmod 600 "$STATE/config.conf"
}

snapshot() {
  # One checksum line per regular file; paths are stable for this test run.
  find "$1" -type f 2>/dev/null | sort | while IFS= read -r f; do
    sha256sum "$f"
  done > "$2"
}

run_cli() { /system/bin/sh "$CLI" "$@"; }

rm -rf "$T"
mkdir -p "$STATE/rules" "$STATE/backups" "$STATE/logs" "$STATE/run" "$T/outside"
APP0="$DATA/0/com.example.antimarktest"
APP9="$DATA/999/com.example.antimarktest"
mkdir -p "$APP0/shared_prefs" "$APP0/databases" "$APP0/files/markers/sub" "$APP0/files/keep_dir" "$APP9/files/markers"

printf 'outside-secret\n' > "$T/outside/secret.txt"
printf 'keep-pref\n' > "$APP0/shared_prefs/keep.xml"
printf 'marker-pref\n' > "$APP0/shared_prefs/vendor_device.xml"
printf 'keep-db\n' > "$APP0/databases/keep.db"
printf 'keep-data\n' > "$APP0/files/keep.dat"
printf 'not-allowed\n' > "$APP0/files/not_allowed.txt"
printf 'keep-dir\n' > "$APP0/files/keep_dir/safe.txt"
printf 'marker-a\n' > "$APP0/files/data_a.bin"
printf 'marker-b\n' > "$APP0/files/data_b.bin"
printf 'marker-dir-root\n' > "$APP0/files/markers/note.txt"
printf 'marker-dir-deep\n' > "$APP0/files/markers/sub/deep.txt"
printf 'marker-user999\n' > "$APP9/files/markers/user999.txt"
ln -s "$T/outside/secret.txt" "$APP0/files/escape_link"
ln -s "$T/outside" "$APP0/files/externaldir"
ln -s "$T/outside/secret.txt" "$APP0/files/markers/outside_link"
chmod 640 "$APP0/files/data_a.bin"
chmod 600 "$APP0/files/data_b.bin"
chmod 644 "$APP0/files/markers/note.txt"
chown -R 2000:2000 "$APP0" "$APP9" 2>/dev/null

snapshot "$APP0" "$T/snap.before.0"
snapshot "$APP9" "$T/snap.before.9"
sha256sum "$T/outside/secret.txt" > "$T/outside.before.sha"
stat -c '%u:%g:%a' "$APP0/files/data_a.bin" > "$T/meta.before.a"
stat -c '%u:%g:%a' "$APP0/files/data_b.bin" > "$T/meta.before.b"
stat -c '%u:%g:%a' "$APP0/files/markers/note.txt" > "$T/meta.before.note"

printf '%s\n' 'com.example.antimarktest' > "$STATE/packages.conf"
cat > "$STATE/rules/com.example.antimarktest.rules" <<EOF
# comment line
shared_prefs/vendor_device.xml
files/markers
files/data_*.bin
files/escape_link
files/externaldir/secret.txt
../outside/secret.txt
$T/outside/secret.txt
files/*/../bad
files/no_such_*.dat
EOF
chmod 600 "$STATE/packages.conf" "$STATE/rules/com.example.antimarktest.rules"

echo '-- 1. default-style dry run --'
write_config 1
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/dry.out"
check "dry-run exits 0" test "$rc" -eq 0
check "dry-run reports nothing changed" grep -q 'nothing was changed' "$T/dry.out"
check "dry-run found the expected 5 top-level candidates" grep -q 'dry-run found 5 match' "$T/dry.out"
check "dry-run keeps marker file" test -f "$APP0/files/data_a.bin"
check "dry-run keeps user999 marker" test -f "$APP9/files/markers/user999.txt"
check "dry-run keeps keep.xml" test -f "$APP0/shared_prefs/keep.xml"
snapshot "$APP0" "$T/snap.afterdry.0"
snapshot "$APP9" "$T/snap.afterdry.9"
check "dry-run leaves checksums unchanged (user 0)" cmp -s "$T/snap.before.0" "$T/snap.afterdry.0"
check "dry-run leaves checksums unchanged (user 999)" cmp -s "$T/snap.before.9" "$T/snap.afterdry.9"
check "dry-run creates no backup" test "$(ls -A "$STATE/backups" 2>/dev/null | wc -l)" -eq 0
check "log records skipped direct symlink" grep -q 'skipped symlink' "$STATE/logs/antimark.log"
check "log records skipped symlink escape" grep -q 'path outside app data' "$STATE/logs/antimark.log"
check "log records skipped invalid rule" grep -q 'skipped invalid rule' "$STATE/logs/antimark.log"

echo '-- 2. running-package refusal --'
out=$(ANTIMARK_TEST_FORCE_RUNNING=com.example.antimarktest run_cli run 2>&1)
rc=$?
check "running-package run is refused with rc 2" test "$rc" -eq 2
check "refused run keeps marker a" test -f "$APP0/files/data_a.bin"
check "refused run creates no extra backup" test "$(ls -A "$STATE/backups" 2>/dev/null | wc -l)" -eq 0

echo '-- 3. real backup + cleanup --'
write_config 0
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/real.out"
check "real run exits 0" test "$rc" -eq 0
check "real run removes shared_prefs marker" test ! -e "$APP0/shared_prefs/vendor_device.xml"
check "real run removes glob match a" test ! -e "$APP0/files/data_a.bin"
check "real run removes glob match b" test ! -e "$APP0/files/data_b.bin"
check "real run removes markers directory" test ! -e "$APP0/files/markers"
check "real run removes user999 markers directory" test ! -e "$APP9/files/markers"
check "real run keeps shared_prefs keep.xml" test -f "$APP0/shared_prefs/keep.xml"
check "real run keeps databases/keep.db" test -f "$APP0/databases/keep.db"
check "real run keeps files/keep.dat" test -f "$APP0/files/keep.dat"
check "real run keeps not-allowed file" test -f "$APP0/files/not_allowed.txt"
check "real run keeps keep_dir/safe.txt" test -f "$APP0/files/keep_dir/safe.txt"
check "real run does not follow direct escape_link" test -L "$APP0/files/escape_link"
check "real run does not delete outside file" test -f "$T/outside/secret.txt"
check "real run keeps checksum of outside file" sha256sum -c "$T/outside.before.sha"
check "real run creates exactly one backup" test "$(find "$STATE/backups" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | wc -l)" -eq 1
backup_id=$(sed -n 's/.* backup=\([^ ]*\).*/\1/p' "$STATE/last_action.txt" | tail -n 1)
check "last_action has backup id" test -n "$backup_id"
check "last_action backup is not none" test "$backup_id" != none
check "last_action counts 5 deleted and 0 failed" grep -q 'candidates=5 backup=.* deleted=5 failed=0 dry_run=0' "$STATE/last_action.txt"
check "backup manifest has 5 entries" test "$(wc -l < "$STATE/backups/$backup_id/manifest.tsv")" -eq 5
check "no staging directory left" test "$(find "$STATE/backups" -name '.staging.*' | wc -l)" -eq 0
run_cli backups > "$T/backups.out" 2>&1
check "backups command lists backup available" grep -q 'available' "$T/backups.out"

echo '-- 4. restore refusal and full restore --'
out=$(ANTIMARK_TEST_FORCE_RUNNING=com.example.antimarktest run_cli restore latest 2>&1)
rc=$?
check "restore is refused while package is running (rc 2)" test "$rc" -eq 2
check "refused restore leaves marker absent" test ! -e "$APP0/files/data_a.bin"
out=$(run_cli restore latest 2>&1)
rc=$?
check "restore exits 0" test "$rc" -eq 0
snapshot "$APP0" "$T/snap.afterrestore.0"
snapshot "$APP9" "$T/snap.afterrestore.9"
check "restore gives back identical user-0 files" cmp -s "$T/snap.before.0" "$T/snap.afterrestore.0"
check "restore gives back identical user-999 files" cmp -s "$T/snap.before.9" "$T/snap.afterrestore.9"
check "restore keeps symlink inside restored directory" test -L "$APP0/files/markers/outside_link"
check "restored symlink points to original target" test "$(readlink "$APP0/files/markers/outside_link")" = "$T/outside/secret.txt"
check "restored data_a ownership/mode preserved" test "$(stat -c '%u:%g:%a' "$APP0/files/data_a.bin")" = "$(cat "$T/meta.before.a")"
check "restored data_b ownership/mode preserved" test "$(stat -c '%u:%g:%a' "$APP0/files/data_b.bin")" = "$(cat "$T/meta.before.b")"
check "restored marker note ownership/mode preserved" test "$(stat -c '%u:%g:%a' "$APP0/files/markers/note.txt")" = "$(cat "$T/meta.before.note")"
run_cli backups > "$T/backups.restored.out" 2>&1
check "backup is marked restored" grep -q 'restored(' "$T/backups.restored.out"
check "outside file still intact after restore" sha256sum -c "$T/outside.before.sha"

echo '-- 5. backup budget abort leaves files untouched --'
write_config 0 0 1000
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/budget.out"
check "over-budget run exits 1" test "$rc" -eq 1
check "over-budget run says ABORTED" grep -q 'ABORTED before any change' "$T/budget.out"
check "over-budget run keeps data_a" test -f "$APP0/files/data_a.bin"
check "over-budget run keeps data_b" test -f "$APP0/files/data_b.bin"
check "over-budget run does not add backup" test "$(find "$STATE/backups" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | wc -l)" -eq 1
write_config 0 65536 1000

echo '-- 6. unbound module is a no-op --'
cp "$STATE/packages.conf" "$T/packages.saved"
: > "$STATE/packages.conf"
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/nopkg.out"
check "no-package run exits 0" test "$rc" -eq 0
check "no-package run reports nothing to clean" grep -q 'nothing to clean' "$T/nopkg.out"
check "no-package run leaves data_a in place" test -f "$APP0/files/data_a.bin"
cp "$T/packages.saved" "$STATE/packages.conf"

echo '-- 7. status is readable and secret-free --'
out=$(run_cli status 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/status.out"
check "status exits 0" test "$rc" -eq 0
check "status shows configured package" grep -q 'com.example.antimarktest' "$T/status.out"
check "status shows watcher not running under test" grep -q 'watcher=not_running' "$T/status.out"

echo '-- 8. WATCH=0 means Action-only and no background watcher --'
check "config.example.conf defaults to WATCH=0" grep -q '^WATCH=0$' "$MODULE_DIR/config.example.conf"
out=$(run_cli service 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/service_disabled.out"
check "service with WATCH=0 exits 0 immediately" test "$rc" -eq 0
check "service with WATCH=0 reports disabled" grep -q 'disabled in config (WATCH=0); service not started' "$T/service_disabled.out"
check "service with WATCH=0 leaves no watcher lock" test ! -e "$STATE/run/watcher.lock"

echo "== RESULT pass=$PASS fail=$FAIL =="
[ "$FAIL" -eq 0 ]
