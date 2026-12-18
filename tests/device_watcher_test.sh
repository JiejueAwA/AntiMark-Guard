#!/system/bin/sh
# Device-side watcher test. Uses only synthetic data under /data/local/tmp.
# A test-only "running" file lets the test toggle a package's running state.

CLI="${1:-/data/local/tmp/antimark_module/bin/antimark}"
T="/data/local/tmp/antimark_watcher_test.$$"
STATE="$T/state"
DATA="$T/data"
RUNNING="$T/running"
export ANTIMARK_STATE_DIR="$STATE"
export ANTIMARK_TEST_DATA_ROOT="$DATA"
export ANTIMARK_TEST_RUNNING_FILE="$RUNNING"
unset ANTIMARK_TEST_FORCE_RUNNING
umask 077

PASS=0
FAIL=0
wpid=""
echo "== antimark watcher test =="
echo "temp=$T"
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
check() { desc="$1"; shift; if "$@"; then ok "$desc"; else bad "$desc"; fi; }
cleanup() {
  [ -n "$wpid" ] && kill "$wpid" 2>/dev/null
  if [ "${ANTIMARK_KEEP_TMP:-0}" = 1 ]; then
    echo "kept temp: $T"
  else
    rm -rf "$T"
  fi
}
trap cleanup EXIT INT TERM HUP

run_cli() { /system/bin/sh "$CLI" "$@"; }

pkg=com.example.watchtest
APP="$DATA/0/$pkg"
rm -rf "$T"
mkdir -p "$STATE/rules" "$STATE/backups" "$STATE/logs" "$STATE/run" "$APP/files"
printf 'wipe-me\n' > "$APP/files/mark.dat"
printf 'keep-me\n' > "$APP/files/keep.dat"
chown -R 2000:2000 "$APP" 2>/dev/null
printf '%s\n' "$pkg" > "$STATE/packages.conf"
printf '%s\n' 'files/mark.dat' > "$STATE/rules/$pkg.rules"
printf '%s\n' "$pkg" > "$RUNNING"
cat > "$STATE/config.conf" <<EOF
ENABLED=1
DRY_RUN=0
WATCH=1
WATCH_INTERVAL=2
AFTER_EXIT_DELAY=1
MAX_BACKUP_KB=65536
MAX_BACKUP_ENTRIES=1000
LOG_MAX_KB=512
SYSTEM_EXTRA_ENABLE=0
IDENTITY_ENABLE=0
IDENTITY_PROPS="ro.serialno ro.boot.serialno"
IDENTITY_ROTATE_ON_CLEAN=0
EOF
chmod 600 "$STATE/config.conf" "$STATE/packages.conf" "$STATE/rules/$pkg.rules"

/system/bin/sh "$CLI" service > "$T/watcher.out" 2>&1 &
wpid=$!

i=0
while [ "$i" -lt 15 ]; do
  [ -f "$STATE/run/watch/$pkg.state" ] && [ "$(cat "$STATE/run/watch/$pkg.state" 2>/dev/null)" = 1 ] && break
  sleep 1
  i=$((i + 1))
done
check "watcher is alive after start" kill -0 "$wpid"
check "watcher records package as running" test "$(cat "$STATE/run/watch/$pkg.state" 2>/dev/null)" = 1
check "watcher startup is logged" grep -q 'watcher: started' "$STATE/logs/antimark.log"
check "watcher holds lock" test -f "$STATE/run/watcher.lock/pid"

rm -f "$RUNNING"
i=0
while [ "$i" -lt 20 ]; do
  [ ! -e "$APP/files/mark.dat" ] && break
  sleep 1
  i=$((i + 1))
done
check "watcher removes marker after package exit" test ! -e "$APP/files/mark.dat"
check "watcher leaves non-target file" test -f "$APP/files/keep.dat"
check "watcher writes a backup" test "$(find "$STATE/backups" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | wc -l)" -eq 1
check "watcher summary says trigger=watcher" grep -q 'trigger=watcher rc=0 candidates=1' "$STATE/last_action.txt"
check "watcher deletes one and fails zero" grep -q 'deleted=1 failed=0 dry_run=0' "$STATE/last_action.txt"

run_cli stop > "$T/stop.out" 2>&1
rc=$?
finished_pid=$wpid
wait "$wpid" 2>/dev/null
wrc=$?
wpid=""
check "stop command exits 0" test "$rc" -eq 0
check "stop command reports stopped watcher" grep -q 'watcher: stopped' "$T/stop.out"
check "watcher process is gone after stop" sh -c '! kill -0 '"$finished_pid"' 2>/dev/null'
check "watcher lock directory removed" test ! -e "$STATE/run/watcher.lock"
check "watcher state dir has no running lock" test "$(find "$STATE/run" -maxdepth 1 -name 'watcher.lock' | wc -l)" -eq 0

run_cli restore latest > "$T/restore.out" 2>&1
rc=$?
check "restore of watcher backup exits 0" test "$rc" -eq 0
check "restored marker content is original" test "$(cat "$APP/files/mark.dat" 2>/dev/null)" = wipe-me
check "restored marker owner is app-like" test "$(stat -c '%u:%g' "$APP/files/mark.dat" 2>/dev/null)" = 2000:2000

echo "== RESULT pass=$PASS fail=$FAIL =="
[ "$FAIL" -eq 0 ]
