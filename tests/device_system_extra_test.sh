#!/system/bin/sh
# Device-side test for the baseline-based system-extra scanner.
# Uses only synthetic directories under /data/local/tmp via test overrides.

CLI="${1:-/data/local/tmp/antimark_module/bin/antimark}"
T="/data/local/tmp/antimark_system_extra_test.$$"
STATE="$T/state"
DATA="$T/data"
USERS="$T/users"
MEDIA="$T/mediadrm"
PERSIST="$T/persist"
OUTSIDE="$T/outside"
export ANTIMARK_STATE_DIR="$STATE"
export ANTIMARK_TEST_DATA_ROOT="$DATA"
export ANTIMARK_TEST_USERS_DIR="$USERS"
export ANTIMARK_TEST_MEDIADRM_DIR="$MEDIA"
export ANTIMARK_TEST_PERSIST_DIR="$PERSIST"
unset ANTIMARK_TEST_FORCE_RUNNING ANTIMARK_TEST_RUNNING_FILE
umask 077

PASS=0
FAIL=0
echo "== antimark system-extra scanner test =="
echo "temp=$T"
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
check() { desc="$1"; shift; if "$@"; then ok "$desc"; else bad "$desc"; fi; }
cleanup() {
  if [ "${ANTIMARK_KEEP_TMP:-0}" = 1 ]; then echo "kept temp: $T"; else rm -rf "$T"; fi
}
trap cleanup EXIT INT TERM HUP
run_cli() { /system/bin/sh "$CLI" "$@"; }

rm -rf "$T"
mkdir -p "$STATE" "$DATA" "$USERS" "$MEDIA" "$OUTSIDE" "$PERSIST/audio" "$PERSIST/camera" "$PERSIST/data/secure" "$PERSIST/sensors"
printf 'persist-wlan-original\n' > "$PERSIST/wlan_mac.bin"
printf 'audio-cal\n' > "$PERSIST/audio/cal.bin"
printf 'camera-cal\n' > "$PERSIST/camera/calib.bin"
printf 'payment-key\n' > "$PERSIST/data/secure/payment.key"
printf 'sensor-original\n' > "$PERSIST/sensors/acc.txt"
printf 'outside-data\n' > "$OUTSIDE/secret.txt"
chown -R 2000:2000 "$PERSIST" "$MEDIA" 2>/dev/null
chmod 640 "$PERSIST/audio/cal.bin"
sha256sum "$PERSIST/wlan_mac.bin" "$PERSIST/audio/cal.bin" "$PERSIST/camera/calib.bin" "$PERSIST/data/secure/payment.key" "$PERSIST/sensors/acc.txt" > "$T/critical.before.sha"

cat > "$STATE/config.conf" <<EOF
ENABLED=1
DRY_RUN=1
WATCH=0
WATCH_INTERVAL=10
AFTER_EXIT_DELAY=0
MAX_BACKUP_KB=65536
MAX_BACKUP_ENTRIES=1000
LOG_MAX_KB=512
SYSTEM_EXTRA_ENABLE=1
IDENTITY_ENABLE=0
IDENTITY_PROPS="ro.serialno ro.boot.serialno"
IDENTITY_ROTATE_ON_CLEAN=0
EOF
: > "$STATE/packages.conf"
chmod 600 "$STATE/config.conf" "$STATE/packages.conf"

echo '-- 1. first action initializes baseline and changes nothing --'
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/init.out"
check "baseline-init action exits 0" test "$rc" -eq 0
check "baseline init logged for mediadrm" grep -q "baseline initialized for $MEDIA" "$T/init.out"
check "baseline init logged for persist" grep -q "baseline initialized for $PERSIST" "$T/init.out"
check "mediadrm baseline file exists (empty baseline is valid)" test -f "$STATE/baseline/mediadrm.list"
check "persist baseline file exists" test -s "$STATE/baseline/persist_top.list"
check "persist baseline records the one original top-level regular file" test "$(wc -l < "$STATE/baseline/persist_top.list")" -eq 1
check "mediadrm baseline is empty" test ! -s "$STATE/baseline/mediadrm.list"
check "first action reports nothing to clean" grep -q 'nothing to clean' "$T/init.out"
run_cli status > "$T/status.out" 2>&1
check "status shows both baselines present" grep -q 'baseline_mediadrm=present(0 file(s))' "$T/status.out"
check "status shows persist baseline present" grep -q 'baseline_persist_top=present(1 file(s))' "$T/status.out"

echo '-- 2. new files are detected; critical subtrees and symlinks are ignored --'
printf 'mediadrm-new\n' > "$MEDIA/new_marker.dat"
mkdir -p "$MEDIA/sub"
printf 'mediadrm-deep\n' > "$MEDIA/sub/deep_marker.dat"
printf 'persist-stray-new\n' > "$PERSIST/stray_marker"
printf 'deep-sensor-new\n' > "$PERSIST/sensors/new_calibration.dat"
printf 'deep-payment-new\n' > "$PERSIST/data/secure/new_key.bin"
printf 'deep-audio-new\n' > "$PERSIST/audio/new_cal.bin"
printf 'deep-camera-new\n' > "$PERSIST/camera/new_cal.bin"
ln -s "$OUTSIDE/secret.txt" "$MEDIA/new_symlink"
ln -s "$OUTSIDE/secret.txt" "$PERSIST/stray_symlink"
chown -R 2000:2000 "$MEDIA" "$PERSIST" 2>/dev/null
chmod 640 "$MEDIA/new_marker.dat"

out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/dry.out"
check "dry-run after new files exits 0" test "$rc" -eq 0
check "dry-run detects exactly three new top-level/mediadrm files" grep -q 'dry-run found 3 match' "$T/dry.out"
check "dry-run reports mediadrm new marker" grep -q 'system-extra __mediadrm new_marker.dat' "$T/dry.out"
check "dry-run reports mediadrm nested new marker" grep -q 'system-extra __mediadrm sub/deep_marker.dat' "$T/dry.out"
check "dry-run reports persist top-level stray" grep -q 'system-extra __persist stray_marker' "$T/dry.out"
check "dry-run does not report new persist sensors file" sh -c '! grep -q "new_calibration.dat" "$1"' x "$T/dry.out"
check "dry-run does not report new persist data file" sh -c '! grep -q "new_key.bin" "$1"' x "$T/dry.out"
check "dry-run does not report new persist audio file" sh -c '! grep -q "audio/new_cal.bin" "$1"' x "$T/dry.out"
check "dry-run does not report symlink" sh -c '! grep -q "new_symlink" "$1"' x "$T/dry.out"
check "dry-run leaves mediadrm marker" test -f "$MEDIA/new_marker.dat"
check "dry-run leaves persist stray marker" test -f "$PERSIST/stray_marker"
check "dry-run leaves no backup" test "$(ls -A "$STATE/backups" 2>/dev/null | wc -l)" -eq 0

echo '-- 3. real action removes only the new safe files, with backup --'
sed 's/^DRY_RUN=1$/DRY_RUN=0/' "$STATE/config.conf" > "$T/config.real" && mv "$T/config.real" "$STATE/config.conf"
chmod 600 "$STATE/config.conf"
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/real.out"
check "real system-extra action exits 0" test "$rc" -eq 0
check "mediadrm new marker removed" test ! -e "$MEDIA/new_marker.dat"
check "mediadrm nested new marker removed" test ! -e "$MEDIA/sub/deep_marker.dat"
check "persist stray top-level marker removed" test ! -e "$PERSIST/stray_marker"
check "persist wlan_mac.bin kept" test -f "$PERSIST/wlan_mac.bin"
check "persist camera original kept" test -f "$PERSIST/camera/calib.bin"
check "persist audio original kept" test -f "$PERSIST/audio/cal.bin"
check "persist payment key kept" test -f "$PERSIST/data/secure/payment.key"
check "new persist sensors file kept (subdir ignored)" test -f "$PERSIST/sensors/new_calibration.dat"
check "new persist data file kept (subdir ignored)" test -f "$PERSIST/data/secure/new_key.bin"
check "new persist audio file kept (subdir ignored)" test -f "$PERSIST/audio/new_cal.bin"
check "new persist camera file kept (subdir ignored)" test -f "$PERSIST/camera/new_cal.bin"
check "symlink new_symlink kept" test -L "$MEDIA/new_symlink"
check "symlink persisted (target not removed)" test -f "$OUTSIDE/secret.txt"
check "critical original files unchanged" sha256sum -c "$T/critical.before.sha"
check "system-extra action created one backup" test "$(find "$STATE/backups" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | wc -l)" -eq 1
check "last_action counts 3 candidates and 3 deleted" grep -q 'candidates=3 backup=.* deleted=3 failed=0 dry_run=0' "$STATE/last_action.txt"
backup_id=$(sed -n 's/.* backup=\([^ ]*\).*/\1/p' "$STATE/last_action.txt" | tail -n 1)
check "backup manifest has 3 entries" test "$(wc -l < "$STATE/backups/$backup_id/manifest.tsv")" -eq 3
check "backup belongs to both system-extra scopes" sh -c 'grep -q "^sys\.__mediadrm" "$1" && grep -q "^sys\.__persist" "$1"' x "$STATE/backups/$backup_id/bases.tsv"

echo '-- 4. restore brings system-extra files back with metadata --'
out=$(run_cli restore latest 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/restore.out"
check "system-extra restore exits 0" test "$rc" -eq 0
check "mediadrm marker content restored" test "$(cat "$MEDIA/new_marker.dat" 2>/dev/null)" = mediadrm-new
check "mediadrm nested marker content restored" test "$(cat "$MEDIA/sub/deep_marker.dat" 2>/dev/null)" = mediadrm-deep
check "persist stray content restored" test "$(cat "$PERSIST/stray_marker" 2>/dev/null)" = persist-stray-new
check "restored mediadrm marker owner is preserved" test "$(stat -c '%u:%g' "$MEDIA/new_marker.dat" 2>/dev/null)" = 2000:2000
check "restored mediadrm marker mode is preserved" test "$(stat -c '%a' "$MEDIA/new_marker.dat" 2>/dev/null)" = 640

echo '-- 5. reset-baseline re-snapshots and protects current files --'
out=$(run_cli reset-baseline 2>&1)
rc=$?
check "reset-baseline exits 0" test "$rc" -eq 0
check "mediadrm baseline cleared" test ! -e "$STATE/baseline/mediadrm.list"
check "persist baseline cleared" test ! -e "$STATE/baseline/persist_top.list"
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/reset-run.out"
check "re-snapshot run exits 0" test "$rc" -eq 0
check "re-snapshot run does not delete current new files" test -f "$MEDIA/new_marker.dat"
check "re-snapshot run reports nothing to clean" grep -q 'nothing to clean' "$T/reset-run.out"
check "re-snapshot recreated mediadrm baseline" test -s "$STATE/baseline/mediadrm.list"
check "re-snapshot recreated persist baseline" test -f "$STATE/baseline/persist_top.list"
printf 'sensor-new-after-reset\n' > "$PERSIST/sensors/after_reset.dat"
out=$(run_cli run 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/after-reset.out"
check "after baseline reset only new persist sensors file is ignored" grep -q 'nothing to clean' "$T/after-reset.out"
check "new persist sensors file still exists" test -f "$PERSIST/sensors/after_reset.dat"

echo "== RESULT pass=$PASS fail=$FAIL =="
[ "$FAIL" -eq 0 ]
