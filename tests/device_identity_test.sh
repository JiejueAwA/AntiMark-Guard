#!/system/bin/sh
# Device-side test for identifier rotation, history, duplicate checks, templates,
# and boot-time Android ID staging. Real SN/IMEI-like runtime properties are
# changed temporarily; Android ID files are synthetic copies under
# /data/local/tmp via ANTIMARK_TEST_USERS_DIR, never the real system file.
# All original runtime property values are restored on exit, even on failure.

CLI="${1:-/data/local/tmp/antimark_module/bin/antimark}"
MODULE="${CLI%/bin/antimark}"
T="/data/local/tmp/antimark_identity_test.$$"
STATE="$T/state"
USERS="$T/system_users"
HISTORY_FILE="$STATE/identities/history.tsv"
export ANTIMARK_STATE_DIR="$STATE"
export ANTIMARK_TEST_DATA_ROOT="$T/userdata"
export ANTIMARK_TEST_USERS_DIR="$USERS"
# Test-only override: this synthetic test rotates IMEI-like runtime properties
# and restores them before exit without rebooting. Never reboot mid-test on a
# Xiaomi device: a saved IMEI overlay triggers errimei_dev -> recovery.
export ANTIMARK_TEST_ALLOW_XIAOMI_IMEI=1
unset ANTIMARK_TEST_FORCE_RUNNING ANTIMARK_TEST_RUNNING_FILE ANTIMARK_TEST_MEDIADRM_DIR ANTIMARK_TEST_PERSIST_DIR
umask 077

PASS=0
FAIL=0
echo "== antimark identity rotation test =="
echo "temp=$T"
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
check() { desc="$1"; shift; if "$@"; then ok "$desc"; else bad "$desc"; fi; }
run_cli() { /system/bin/sh "$CLI" "$@"; }
set_serial_scheme() {
  sed "s/^SERIAL_SCHEME=.*/SERIAL_SCHEME=$1/" "$STATE/config.conf" > "$T/config.tmp" && mv "$T/config.tmp" "$STATE/config.conf"
  chmod 600 "$STATE/config.conf"
}

RP=$(command -v resetprop 2>/dev/null || true)
[ -n "$RP" ] || RP=/data/adb/ksu/bin/resetprop
SN_PROPS="ro.serialno ro.boot.serialno"
IMEI1_PROPS="persist.radio.imei persist.radio.imei1 persist.vendor.radio.imei persist.vendor.radio.imei1 ro.ril.oem.imei ro.ril.oem.imei1 ro.vendor.oem.imei ro.vendor.oem.imei1 ro.ril.miui.imei0"
IMEI2_PROPS="persist.radio.imei2 persist.vendor.radio.imei2 ro.ril.oem.imei2 ro.vendor.oem.imei2 ro.ril.miui.imei1"
MEID_PROPS="persist.radio.meid persist.vendor.radio.meid ro.ril.oem.meid ro.vendor.oem.meid"
CPUID_PROPS="ro.boot.cpuid"
ALL_PROPS="$SN_PROPS $IMEI1_PROPS $IMEI2_PROPS $MEID_PROPS $CPUID_PROPS"
SETTINGS_SHIM="$T/settings_shim"
SETTINGS_DB="$T/settings.tsv"

propv() { "$RP" "$1" 2>/dev/null | tr -d '\r\n'; }
origv() { awk -F '\t' -v p="$1" '$1==p { print $2; exit }' "$T/orig_props.tsv"; }
setting_get() { "$SETTINGS_SHIM" get "$1" "$2" 2>/dev/null | tr -d '\r\n'; }
luhn_ok() {
  s=$1
  [ "${#s}" -eq 15 ] || return 1
  case "$s" in *[!0-9]*) return 1;; esac
  body=${s%?}
  last=${s#"$body"}
  chk=$(printf '%s' "$body" | awk '{ n=length($0); sum=0; for (i=n; i>=1; i--) { d=substr($0,i,1)+0; if ((n-i)%2==0) { d*=2; if (d>9) d-=9 } sum+=d } printf "%d", (10-(sum%10))%10 }')
  [ "$chk" = "$last" ]
}
group_eq_file() {
  gprops=$1
  gfile=$2
  want=$(cat "$gfile" 2>/dev/null)
  [ -n "$want" ] || return 1
  for p in $gprops; do
    [ "$(propv "$p")" = "$want" ] || return 1
    [ "$want" != "$(origv "$p")" ] || return 1
  done
  return 0
}
group_is_original() {
  for p in $1; do
    [ "$(propv "$p")" = "$(origv "$p")" ] || return 1
  done
  return 0
}
restore_props_direct() {
  [ -s "$T/orig_props.tsv" ] || return 0
  while IFS='	' read -r rp_name rp_value; do
    [ -n "$rp_name" ] || continue
    "$RP" -n "$rp_name" "$rp_value" >/dev/null 2>&1 || true
  done < "$T/orig_props.tsv"
}
cleanup() {
  restore_props_direct
  rm -rf "$T"
}

file_hash() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }
ssaid_value() {
  # $1 xml/abx file, $2 package
  abx2xml "$1" "$T/probe.ssaid.xml" >/dev/null 2>&1 || return 1
  awk -v pkg="$2" '
    /<setting / {
      pk=$0; sub(/^.*package="/, "", pk); sub(/".*$/, "", pk);
      vl=$0; sub(/^.* value="/, "", vl); sub(/".*$/, "", vl);
      if (pk==pkg) { print vl; exit }
    }' "$T/probe.ssaid.xml"
}
history_has() { # kind value
  awk -F '\t' -v k="$1" -v v="$2" '$3==k && $5==v { found=1 } END { exit !found }' "$HISTORY_FILE"
}

rm -rf "$T"
mkdir -p "$STATE" "$USERS/0" "$USERS/999" "$T/userdata"
: > "$STATE/packages.conf"
mkdir -p "$STATE/logs" "$STATE/backups" "$STATE/run" "$STATE/rules" "$STATE/baselines" 2>/dev/null

cat > "$SETTINGS_SHIM" <<'EOF'
#!/system/bin/sh
DB="${ANTIMARK_TEST_SETTINGS_DB:?}"
act=$1
ns=$2
key=$3
case "$act" in
  get)
    awk -F '\t' -v ns="$ns" -v k="$key" '$1==ns && $2==k { print $3; found=1 } END { if (!found) print "null" }' "$DB"
    ;;
  put)
    val=$4
    tmp="$DB.tmp.$$"
    awk -F '\t' -v ns="$ns" -v k="$key" -v val="$val" 'BEGIN { OFS="\t" } $1==ns && $2==k { print ns,k,val; found=1; next } { print } END { if (!found) print ns,k,val }' "$DB" > "$tmp" && mv "$tmp" "$DB"
    ;;
  *) exit 2 ;;
esac
EOF
chmod 755 "$SETTINGS_SHIM"
printf 'secure\tandroid_id\t5555555555555555\nsecure\tbluetooth_address\tAA:BB:CC:DD:EE:FF\nglobal\textm_uuid\t11111111-1111-1111-1111-111111111111\nsystem\tkey_mqs_uuid\t22222222-2222-2222-2222-222222222222\n' > "$SETTINGS_DB"
export ANTIMARK_TEST_SETTINGS_CMD="$SETTINGS_SHIM"
export ANTIMARK_TEST_SETTINGS_DB="$SETTINGS_DB"

orig_set_android=$(setting_get secure android_id)
orig_set_bt=$(setting_get secure bluetooth_address)
orig_set_extm=$(setting_get global extm_uuid)
orig_set_mqs=$(setting_get system key_mqs_uuid)

# Capture all original runtime properties before any change.
: > "$T/orig_props.tsv"
for p in $ALL_PROPS; do
  v=$(propv "$p")
  [ -n "$v" ] || continue
  printf '%s\t%s\n' "$p" "$v" >> "$T/orig_props.tsv"
done
trap cleanup EXIT INT TERM HUP

cat > "$T/ssaid0.xml" <<'EOF'
<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<settings version="-1">
  <setting id="2" name="userkey" value="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" package="android" defaultValue="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" defaultSysSet="true" tag="null" />
  <setting id="12" name="10102" value="1111111111111111" package="com.example.antimarktest" defaultValue="1111111111111111" defaultSysSet="false" tag="null" />
  <setting id="13" name="10103" value="2222222222222222" package="com.example.keep" defaultValue="2222222222222222" defaultSysSet="false" tag="null" />
</settings>
EOF
cat > "$T/ssaid999.xml" <<'EOF'
<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<settings version="-1">
  <setting id="2" name="userkey" value="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" package="android" defaultValue="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" defaultSysSet="true" tag="null" />
  <setting id="12" name="10102" value="3333333333333333" package="com.example.antimarktest" defaultValue="3333333333333333" defaultSysSet="false" tag="null" />
  <setting id="13" name="10103" value="4444444444444444" package="com.example.keep" defaultValue="4444444444444444" defaultSysSet="false" tag="null" />
</settings>
EOF
check "xml2abx builds synthetic user-0 SSAID file" sh -c 'xml2abx "$1" "$2"' x "$T/ssaid0.xml" "$USERS/0/settings_ssaid.xml"
check "xml2abx builds synthetic user-999 SSAID file" sh -c 'xml2abx "$1" "$2"' x "$T/ssaid999.xml" "$USERS/999/settings_ssaid.xml"
check "synthetic SSAID files exist" test -s "$USERS/0/settings_ssaid.xml" -a -s "$USERS/999/settings_ssaid.xml"
hash0=$(file_hash "$USERS/0/settings_ssaid.xml")
hash999=$(file_hash "$USERS/999/settings_ssaid.xml")
keep0="$(ssaid_value "$USERS/0/settings_ssaid.xml" com.example.keep)"
keep999="$(ssaid_value "$USERS/999/settings_ssaid.xml" com.example.keep)"
check "synthetic target value readable for user 0" test "$(ssaid_value "$USERS/0/settings_ssaid.xml" com.example.antimarktest)" = 1111111111111111
check "synthetic target value readable for user 999" test "$(ssaid_value "$USERS/999/settings_ssaid.xml" com.example.antimarktest)" = 3333333333333333

cat > "$STATE/config.conf" <<EOF
ENABLED=1
DRY_RUN=1
WATCH=0
WATCH_INTERVAL=10
AFTER_EXIT_DELAY=0
MAX_BACKUP_KB=65536
MAX_BACKUP_ENTRIES=1000
LOG_MAX_KB=512
SYSTEM_EXTRA_ENABLE=0
IDENTITY_ENABLE=1
IDENTITY_PROPS="ro.serialno ro.boot.serialno"
IDENTITY_ROTATE_ON_CLEAN=1
IDENTITY_ROTATE_IMEI=1
IDENTITY_ROTATE_ANDROID_ID=1
IDENTITY_ROTATE_CPUID=1
IDENTITY_ROTATE_SETTINGS_IDS=1
ANDROID_ID_PACKAGES="com.example.antimarktest"
SERIAL_SCHEME=auto
EOF
chmod 600 "$STATE/config.conf" "$STATE/packages.conf"
run_cli status > "$T/status.init" 2>&1

check "templates directory provisioned" test -f "$STATE/templates/serial.template" -a -f "$STATE/templates/imei1.template" -a -f "$STATE/templates/android_id.template" -a -f "$STATE/templates/cpuid.template"
check "settings identifier templates provisioned" test -f "$STATE/templates/android_id_legacy.template" -a -f "$STATE/templates/bluetooth_address.template" -a -f "$STATE/templates/extm_uuid.template" -a -f "$STATE/templates/key_mqs_uuid.template"
check "template readme provisioned" grep -q '{IMEI}' "$STATE/templates/README.txt"
check "default serial template is HEX:8" grep -q '{HEX:8}' "$STATE/templates/serial.template"
check "default IMEI template is IMEI" grep -q '{IMEI}' "$STATE/templates/imei1.template"
check "default Android ID template is lowercase hex16" grep -q '{hex:16}' "$STATE/templates/android_id.template"
check "default cpuid template is 0x plus 8 uppercase hex" grep -q '0x{HEX:8}' "$STATE/templates/cpuid.template"
check "Xiaomi serial template provisioned in expected shape" grep -q '{DEC:5}/{ALNUMU:9}' "$STATE/templates/serial_xiaomi.template"
check "OPPO original serial template provisioned with 3B prefix and 14 random uppercase alnum" grep -q '3B{ALNUMU:14}' "$STATE/templates/serial_oplus.template"
check "OPPO wiped serial template provisioned in expected shape" grep -q '{ALPHAU:5}{DEC:3}' "$STATE/templates/serial_oplus_wiped.template"
check "MEID default template is 14 decimal digits" grep -q '{DEC:14}' "$STATE/templates/meid.template"
check "original runtime property snapshot has 21 values" test "$(wc -l < "$T/orig_props.tsv")" -eq 21
check "settings shim has four seeded identifiers" test "$orig_set_android" = 5555555555555555 -a "$orig_set_bt" = AA:BB:CC:DD:EE:FF -a "$orig_set_extm" = 11111111-1111-1111-1111-111111111111 -a "$orig_set_mqs" = 22222222-2222-2222-2222-222222222222

echo '-- 1. first rotate-id: SN/IMEI/MEID immediately, Android ID staged --'
out=$(run_cli rotate-id 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/r1.out"
propv ro.serialno > "$T/r1.sn"
i1first=${IMEI1_PROPS%% *}
i2first=${IMEI2_PROPS%% *}
meidfirst=${MEID_PROPS%% *}
propv "$i1first" > "$T/r1.i1"
propv "$i2first" > "$T/r1.i2"
propv "$meidfirst" > "$T/r1.meid"
propv "$CPUID_PROPS" > "$T/r1.cpuid"
setting_get secure android_id > "$T/r1.set.android"
setting_get secure bluetooth_address > "$T/r1.set.bt"
setting_get global extm_uuid > "$T/r1.set.extm"
setting_get system key_mqs_uuid > "$T/r1.set.mqs"
check "first rotate-id exits 0" test "$rc" -eq 0
check "first rotate stages Android ID for next boot in output" grep -q 'Android ID values are staged in pending_android_id.tsv' "$T/r1.out"
check "first rotate says values not logged" grep -q 'values not logged' "$T/r1.out"
check "SN group all equal new value and differs from original" group_eq_file "$SN_PROPS" "$T/r1.sn"
check "auto-detected Xiaomi SN is 5 digits / slash / 9 uppercase alnum" grep -Eq '^[0-9]{5}/[A-Z0-9]{9}$' "$T/r1.sn"
check "IMEI slot 1 group all equal new value and differ from original" group_eq_file "$IMEI1_PROPS" "$T/r1.i1"
check "IMEI slot 2 group all equal new value and differ from original" group_eq_file "$IMEI2_PROPS" "$T/r1.i2"
check "IMEI slot 1 value is Luhn-valid 15-digit" luhn_ok "$(cat "$T/r1.i1")"
check "IMEI slot 2 value is Luhn-valid 15-digit" luhn_ok "$(cat "$T/r1.i2")"
check "IMEI slot 1 and slot 2 new values are different" test "$(cat "$T/r1.i1")" != "$(cat "$T/r1.i2")"
check "MEID group all equal new value and differ from original" group_eq_file "$MEID_PROPS" "$T/r1.meid"
check "MEID value is 14 decimal digits" grep -Eq '^[0-9]{14}$' "$T/r1.meid"
check "cpuid property changed and follows 0x + 8 uppercase hex" sh -c 'grep -Eq "^0x[0-9A-F]{8}$" "$1" && test "$(cat "$1")" != "$2"' x "$T/r1.cpuid" "$(origv "$CPUID_PROPS")"
check "legacy android_id setting changed and is 16 hex" sh -c 'grep -Eq "^[0-9a-fA-F]{16}$" "$1" && test "$(cat "$1")" != "$2"' x "$T/r1.set.android" "$orig_set_android"
check "bluetooth_address setting changed and is MAC-shaped" sh -c 'grep -Eq "^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$" "$1" && test "$(cat "$1")" != "$2"' x "$T/r1.set.bt" "$orig_set_bt"
check "extm_uuid setting changed and is UUID-shaped" sh -c 'grep -Eq "^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$" "$1" && test "$(cat "$1")" != "$2"' x "$T/r1.set.extm" "$orig_set_extm"
check "key_mqs_uuid setting changed and is UUID-shaped" sh -c 'grep -Eq "^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$" "$1" && test "$(cat "$1")" != "$2"' x "$T/r1.set.mqs" "$orig_set_mqs"
check "identity.tsv contains 21 property overlays" test "$(wc -l < "$STATE/identity.tsv")" -eq 21
check "original_identity.tsv contains 21 original properties" test "$(wc -l < "$STATE/original_identity.tsv")" -eq 21
check "original_settings.tsv contains 4 original settings identifiers" test "$(wc -l < "$STATE/original_settings.tsv")" -eq 4
check "pending Android ID plan has two rows (users 0 and 999)" test "$(wc -l < "$STATE/identities/pending_android_id.tsv")" -eq 2
check "pending has no unexpected package" test "$(awk -F '\t' '$2=="com.example.antimarktest" {n++} END {print n+0}' "$STATE/identities/pending_android_id.tsv")" -eq 2
pending_r1_0=$(awk -F '\t' '$1=="0" {print $3}' "$STATE/identities/pending_android_id.tsv")
pending_r1_999=$(awk -F '\t' '$1=="999" {print $3}' "$STATE/identities/pending_android_id.tsv")
printf '%s\n' "$pending_r1_0" > "$T/r1.pending0"
printf '%s\n' "$pending_r1_999" > "$T/r1.pending999"
check "pending user-0 value differs from original" test "$pending_r1_0" != 1111111111111111
check "pending user-999 value differs from original" test "$pending_r1_999" != 3333333333333333
check "pending user values differ from each other" test "$pending_r1_0" != "$pending_r1_999"
check "pending values are 16 hex" sh -c 'printf "%s\n%s\n" "$1" "$2" | grep -Eq "^[0-9A-Fa-f]{16}$"' x "$pending_r1_0" "$pending_r1_999"
check "synthetic SSAID user-0 file unchanged before boot" test "$(file_hash "$USERS/0/settings_ssaid.xml")" = "$hash0"
check "synthetic SSAID user-999 file unchanged before boot" test "$(file_hash "$USERS/999/settings_ssaid.xml")" = "$hash999"
check "history records pre-action SN" history_has sn "$(origv ro.serialno)"
check "history records new SN" history_has sn "$(cat "$T/r1.sn")"
check "history records pre-action IMEI slot 1 value" history_has imei "$(origv "$i1first")"
check "history records new IMEI slot 1 value" history_has imei "$(cat "$T/r1.i1")"
check "history records new MEID value" history_has meid "$(cat "$T/r1.meid")"
check "history records new cpuid value" history_has cpuid "$(cat "$T/r1.cpuid")"
check "history records original legacy android_id setting" history_has android_id "$orig_set_android"
check "history records new legacy android_id setting" history_has android_id "$(cat "$T/r1.set.android")"
check "history records new bluetooth_address setting" history_has mac "$(cat "$T/r1.set.bt")"
check "history records new extm_uuid setting" history_has uuid "$(cat "$T/r1.set.extm")"
check "history records new key_mqs_uuid setting" history_has uuid "$(cat "$T/r1.set.mqs")"
check "history records original Android ID" history_has android_id 1111111111111111
check "history records new Android ID (user 0)" history_has android_id "$pending_r1_0"
check "one batch snapshot directory exists" test "$(find "$STATE/identities/batches" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1
first_batch=$(find "$STATE/identities/batches" -mindepth 1 -maxdepth 1 -type d | head -n 1)
check "batch has before snapshot with original SN" grep -q "$(origv ro.serialno)" "$first_batch/before.tsv"
check "batch has after snapshot with new SN" grep -q "$(cat "$T/r1.sn")" "$first_batch/after.tsv"
run_cli status > "$T/status.r1" 2>&1
check "status reports runtime overlay applied" grep -q 'identity_overlay=applied(21/21 properties; values not shown)' "$T/status.r1"
check "status reports pending Android ID rows" grep -q 'identity_android_id=pending_next_boot(2 row(s))' "$T/status.r1"
check "status reports history entries" grep -q 'identity_history_entries=' "$T/status.r1"

echo '-- 2. second rotate-id before boot avoids reuse and replaces pending plan --'
out=$(run_cli rotate-id 2>&1)
rc=$?
check "second rotate-id exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/r2.sn"
propv "$i1first" > "$T/r2.i1"
propv "$i2first" > "$T/r2.i2"
propv "$meidfirst" > "$T/r2.meid"
propv "$CPUID_PROPS" > "$T/r2.cpuid"
setting_get secure android_id > "$T/r2.set.android"
setting_get secure bluetooth_address > "$T/r2.set.bt"
setting_get global extm_uuid > "$T/r2.set.extm"
setting_get system key_mqs_uuid > "$T/r2.set.mqs"
check "second SN differs from first" test "$(cat "$T/r2.sn")" != "$(cat "$T/r1.sn")"
check "second SN group all equal and differs from original" group_eq_file "$SN_PROPS" "$T/r2.sn"
check "second auto SN still follows the Xiaomi shape" grep -Eq '^[0-9]{5}/[A-Z0-9]{9}$' "$T/r2.sn"
check "second IMEI1 differs from first" test "$(cat "$T/r2.i1")" != "$(cat "$T/r1.i1")"
check "second IMEI2 differs from first" test "$(cat "$T/r2.i2")" != "$(cat "$T/r1.i2")"
check "second IMEI groups still coherent" group_eq_file "$IMEI1_PROPS" "$T/r2.i1"
check "second IMEI slot 2 group still coherent" group_eq_file "$IMEI2_PROPS" "$T/r2.i2"
check "second IMEI slot 1 Luhn-valid" luhn_ok "$(cat "$T/r2.i1")"
check "second IMEI slot 2 Luhn-valid" luhn_ok "$(cat "$T/r2.i2")"
check "second MEID differs from first" test "$(cat "$T/r2.meid")" != "$(cat "$T/r1.meid")"
check "second MEID group coherent" group_eq_file "$MEID_PROPS" "$T/r2.meid"
check "second cpuid differs from first and remains well-formed" sh -c 'grep -Eq "^0x[0-9A-F]{8}$" "$1" && test "$(cat "$1")" != "$(cat "$2")"' x "$T/r2.cpuid" "$T/r1.cpuid"
check "second legacy android_id differs from first" test "$(cat "$T/r2.set.android")" != "$(cat "$T/r1.set.android")"
check "second bluetooth_address differs from first" test "$(cat "$T/r2.set.bt")" != "$(cat "$T/r1.set.bt")"
check "second extm_uuid differs from first" test "$(cat "$T/r2.set.extm")" != "$(cat "$T/r1.set.extm")"
check "second key_mqs_uuid differs from first" test "$(cat "$T/r2.set.mqs")" != "$(cat "$T/r1.set.mqs")"
pending_r2_0=$(awk -F '\t' '$1=="0" {print $3}' "$STATE/identities/pending_android_id.tsv")
pending_r2_999=$(awk -F '\t' '$1=="999" {print $3}' "$STATE/identities/pending_android_id.tsv")
printf '%s\n' "$pending_r2_0" > "$T/r2.pending0"
printf '%s\n' "$pending_r2_999" > "$T/r2.pending999"
check "second pending user-0 value differs from first pending" test "$pending_r2_0" != "$(cat "$T/r1.pending0")"
check "second pending user-999 value differs from first pending" test "$pending_r2_999" != "$(cat "$T/r1.pending999")"
check "second pending values are distinct" test "$pending_r2_0" != "$pending_r2_999"
check "second rotate still left SSAID files untouched" test "$(file_hash "$USERS/0/settings_ssaid.xml")" = "$hash0"
check "two batch snapshot directories exist" test "$(find "$STATE/identities/batches" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 2

echo '-- 3. simulate reboot: props return to original, boot applies saved overlay + Android ID --'
restore_props_direct
check "props are original before boot (SN group)" group_is_original "$SN_PROPS"
check "props are original before boot (IMEI1 group)" group_is_original "$IMEI1_PROPS"
check "props are original before boot (IMEI2 group)" group_is_original "$IMEI2_PROPS"
check "props are original before boot (MEID group)" group_is_original "$MEID_PROPS"
check "cpuid is original before boot" group_is_original "$CPUID_PROPS"
out=$(run_cli boot 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/boot.out"
check "boot apply exits 0" test "$rc" -eq 0
check "boot log says Android ID updated for user 0" grep -q 'Android ID updated on disk for user 0' "$T/boot.out"
check "boot log says Android ID updated for user 999" grep -q 'Android ID updated on disk for user 999' "$T/boot.out"
check "boot log says Android ID committed" grep -q 'Android ID updates committed' "$T/boot.out"
check "boot applies saved SN overlay" group_eq_file "$SN_PROPS" "$T/r2.sn"
check "boot applies saved IMEI slot 1 overlay" group_eq_file "$IMEI1_PROPS" "$T/r2.i1"
check "boot applies saved IMEI slot 2 overlay" group_eq_file "$IMEI2_PROPS" "$T/r2.i2"
check "boot applies saved MEID overlay" group_eq_file "$MEID_PROPS" "$T/r2.meid"
check "boot applies saved cpuid overlay" group_eq_file "$CPUID_PROPS" "$T/r2.cpuid"
check "boot applies saved runtime properties 21/21" grep -q 'applied saved runtime property overlay (21/21' "$T/boot.out"
check "settings android_id persisted across simulated reboot" test "$(setting_get secure android_id)" = "$(cat "$T/r2.set.android")"
check "settings bluetooth_address persisted across simulated reboot" test "$(setting_get secure bluetooth_address)" = "$(cat "$T/r2.set.bt")"
check "settings extm_uuid persisted across simulated reboot" test "$(setting_get global extm_uuid)" = "$(cat "$T/r2.set.extm")"
check "settings key_mqs_uuid persisted across simulated reboot" test "$(setting_get system key_mqs_uuid)" = "$(cat "$T/r2.set.mqs")"
check "pending Android ID plan consumed" test ! -e "$STATE/identities/pending_android_id.tsv"
check "Android ID applied timestamp exists" test -s "$STATE/identities/android_id_applied_at.txt"
check "user-0 SSAID target value equals staged value" test "$(ssaid_value "$USERS/0/settings_ssaid.xml" com.example.antimarktest)" = "$(cat "$T/r2.pending0")"
check "user-999 SSAID target value equals staged value" test "$(ssaid_value "$USERS/999/settings_ssaid.xml" com.example.antimarktest)" = "$(cat "$T/r2.pending999")"
check "user-0 non-selected package SSAID unchanged" test "$(ssaid_value "$USERS/0/settings_ssaid.xml" com.example.keep)" = "$keep0"
check "user-999 non-selected package SSAID unchanged" test "$(ssaid_value "$USERS/999/settings_ssaid.xml" com.example.keep)" = "$keep999"
check "user-0 SSAID file actually changed on disk" test "$(file_hash "$USERS/0/settings_ssaid.xml")" != "$hash0"
check "user-999 SSAID file actually changed on disk" test "$(file_hash "$USERS/999/settings_ssaid.xml")" != "$hash999"
check "original SSAID backup for user 0 exists and equals original" test "$(file_hash "$STATE/identities/original_ssaid/0/settings_ssaid.xml")" = "$hash0"
check "original SSAID backup for user 999 exists and equals original" test "$(file_hash "$STATE/identities/original_ssaid/999/settings_ssaid.xml")" = "$hash999"
check "applied timestamp output exists" test -s "$STATE/identities/android_id_applied_at.txt"
run_cli status > "$T/status.boot" 2>&1
check "status after boot reports overlay applied" grep -q 'identity_overlay=applied(21/21 properties; values not shown)' "$T/status.boot"
check "status after boot reports changed SSAID backup present" grep -q 'identity_android_id=changed_files_backup_present' "$T/status.boot"

echo '-- 4. identity-restore brings properties and SSAID files back --'
out=$(run_cli identity-restore 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/restore.out"
check "identity-restore exits 0" test "$rc" -eq 0
check "SN group equals original after restore" group_is_original "$SN_PROPS"
check "IMEI1 group equals original after restore" group_is_original "$IMEI1_PROPS"
check "IMEI2 group equals original after restore" group_is_original "$IMEI2_PROPS"
check "MEID group equals original after restore" group_is_original "$MEID_PROPS"
check "cpuid equals original after restore" group_is_original "$CPUID_PROPS"
check "legacy android_id setting equals original after restore" test "$(setting_get secure android_id)" = "$orig_set_android"
check "bluetooth_address setting equals original after restore" test "$(setting_get secure bluetooth_address)" = "$orig_set_bt"
check "extm_uuid setting equals original after restore" test "$(setting_get global extm_uuid)" = "$orig_set_extm"
check "key_mqs_uuid setting equals original after restore" test "$(setting_get system key_mqs_uuid)" = "$orig_set_mqs"
check "user-0 SSAID file restored byte-for-byte" test "$(file_hash "$USERS/0/settings_ssaid.xml")" = "$hash0"
check "user-999 SSAID file restored byte-for-byte" test "$(file_hash "$USERS/999/settings_ssaid.xml")" = "$hash999"
check "pending plan removed by restore" test ! -e "$STATE/identities/pending_android_id.tsv"
check "original SSAID backup dir emptied after restore" test -z "$(ls -A "$STATE/identities/original_ssaid" 2>/dev/null)"
check "original identity snapshot removed after restore" test ! -e "$STATE/original_identity.tsv"
check "original settings snapshot removed after restore" test ! -e "$STATE/original_settings.tsv"
check "identity.tsv removed after restore" test ! -e "$STATE/identity.tsv"
check "restore creates disable marker" test -f "$STATE/identity_disabled"
check "history is kept after restore" test -s "$STATE/identities/history.tsv"
check "batch snapshots are kept after restore" test "$(find "$STATE/identities/batches" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 2
run_cli status > "$T/status.restore" 2>&1
check "status shows disabled/restored marker" grep -q 'identity_overlay=restored_or_manually_disabled' "$T/status.restore"
check "status shows Android ID off/unmodified" grep -q 'identity_android_id=off_or_unmodified' "$T/status.restore"
out=$(run_cli boot 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/boot.after_restore"
check "boot after restore exits 0" test "$rc" -eq 0
check "boot after restore logs skip" grep -q 'skip boot apply' "$T/boot.after_restore"
check "props stay original after skipped boot" group_is_original "$SN_PROPS"
check "settings stay original after skipped boot" test "$(setting_get secure android_id)" = "$orig_set_android" -a "$(setting_get secure bluetooth_address)" = "$orig_set_bt"
check "SSAID hashes stay original after skipped boot" test "$(file_hash "$USERS/0/settings_ssaid.xml")" = "$hash0"

echo '-- 5. editable template works, and a duplicate fixed value is rejected atomically --'
set_serial_scheme generic
printf 'ABCDEF12\n' > "$STATE/templates/serial.template"
out=$(run_cli rotate-id 2>&1)
rc=$?
check "template rotation exits 0" test "$rc" -eq 0
check "fixed serial template is applied to SN group" sh -c 'test "$1" = ABCDEF12 && test "$2" = ABCDEF12' x "$(propv ro.serialno)" "$(propv ro.boot.serialno)"
propv "$i1first" > "$T/lit.i1"
propv "$i2first" > "$T/lit.i2"
propv "$meidfirst" > "$T/lit.meid"
check "literal template rotation still gives coherent IMEI1 group" group_eq_file "$IMEI1_PROPS" "$T/lit.i1"
check "literal template rotation still gives coherent IMEI2 group" group_eq_file "$IMEI2_PROPS" "$T/lit.i2"
check "literal template rotation still gives valid Luhn IMEI1" luhn_ok "$(cat "$T/lit.i1")"
check "literal template rotation still gives valid Luhn IMEI2" luhn_ok "$(cat "$T/lit.i2")"
check "literal template rotation still gives coherent MEID group" group_eq_file "$MEID_PROPS" "$T/lit.meid"
check "literal SN is recorded in history" history_has sn ABCDEF12
pending_hash_before=$(file_hash "$STATE/identities/pending_android_id.tsv")
history_before=$(wc -l < "$STATE/identities/history.tsv")
out=$(run_cli rotate-id 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/duplicate.out"
check "reusing fixed serial template fails with non-zero" test "$rc" -ne 0
check "duplicate failure says serial template failed" grep -q 'serial template failed; no identifier was applied' "$T/duplicate.out"
check "duplicate rejection leaves SN at previous fixed value" sh -c 'test "$1" = ABCDEF12 && test "$2" = ABCDEF12' x "$(propv ro.serialno)" "$(propv ro.boot.serialno)"
check "duplicate rejection leaves IMEI1 group untouched" group_eq_file "$IMEI1_PROPS" "$T/lit.i1"
check "duplicate rejection leaves IMEI2 group untouched" group_eq_file "$IMEI2_PROPS" "$T/lit.i2"
check "duplicate rejection leaves MEID group untouched" group_eq_file "$MEID_PROPS" "$T/lit.meid"
check "duplicate rejection does not change pending Android ID plan" test "$(file_hash "$STATE/identities/pending_android_id.tsv")" = "$pending_hash_before"
check "duplicate rejection does not append history" test "$(wc -l < "$STATE/identities/history.tsv")" -eq "$history_before"
cp "$MODULE/templates/serial.template" "$STATE/templates/serial.template"
out=$(run_cli identity-restore 2>&1)
rc=$?
check "restore after template tests exits 0" test "$rc" -eq 0
check "props original after template-test restore" group_is_original "$SN_PROPS"
check "SSAID original after template-test restore" test "$(file_hash "$USERS/0/settings_ssaid.xml")" = "$hash0"

echo '-- 5b. ALNUM/DEC tokens and a literal IMEI template are honored --'
printf 'SN-{ALNUM:8}-{DEC:3}\n' > "$STATE/templates/serial.template"
printf '490154203237518\n' > "$STATE/templates/imei1.template"
out=$(run_cli rotate-id 2>&1)
rc=$?
check "custom token rotation exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/custom.sn"
check "SN ALNUM/DEC template matches its pattern" grep -Eq '^SN-[A-Za-z0-9]{8}-[0-9]{3}$' "$T/custom.sn"
check "SN ALNUM/DEC template applied to the whole SN group" group_eq_file "$SN_PROPS" "$T/custom.sn"
propv "$i1first" > "$T/custom.i1"
check "literal IMEI template applied to IMEI1 group" test "$(cat "$T/custom.i1")" = 490154203237518
check "literal IMEI template is coherent across IMEI1 properties" group_eq_file "$IMEI1_PROPS" "$T/custom.i1"
check "literal IMEI template is recorded in history" history_has imei 490154203237518
propv "$i2first" > "$T/custom.i2"
check "IMEI2 still uses random default template and is valid" luhn_ok "$(cat "$T/custom.i2")"
out=$(run_cli identity-restore 2>&1)
rc=$?
check "identity-restore after custom token tests exits 0" test "$rc" -eq 0
check "props original after custom token tests" group_is_original "$IMEI1_PROPS"
cp "$MODULE/templates/serial.template" "$STATE/templates/serial.template"
cp "$MODULE/templates/imei1.template" "$STATE/templates/imei1.template"

echo '-- 5c. vendor serial schemes: oplus, oplus_wiped, generic --'
set_serial_scheme oplus
out=$(run_cli rotate-id 2>&1)
rc=$?
check "oplus scheme rotation exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/oplus16.sn"
check "oplus scheme generates 3B + 14 uppercase alphanumerics" grep -Eq '^3B[A-Z0-9]{14}$' "$T/oplus16.sn"
check "oplus original-style serial applied to both SN properties" group_eq_file "$SN_PROPS" "$T/oplus16.sn"
out=$(run_cli identity-restore 2>&1)
rc=$?
check "restore after oplus scheme exits 0" test "$rc" -eq 0

set_serial_scheme oplus_wiped
out=$(run_cli rotate-id 2>&1)
rc=$?
check "oplus_wiped scheme rotation exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/oplus8.sn"
check "oplus_wiped scheme generates 5 uppercase letters then 3 digits" grep -Eq '^[A-Z]{5}[0-9]{3}$' "$T/oplus8.sn"
check "oplus wiped-style serial applied to both SN properties" group_eq_file "$SN_PROPS" "$T/oplus8.sn"
out=$(run_cli identity-restore 2>&1)
rc=$?
check "restore after oplus_wiped scheme exits 0" test "$rc" -eq 0

set_serial_scheme generic
out=$(run_cli rotate-id 2>&1)
rc=$?
check "generic scheme rotation exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/generic.sn"
check "generic scheme generates 8 uppercase hex" grep -Eq '^[0-9A-F]{8}$' "$T/generic.sn"
check "generic serial applied to both SN properties" group_eq_file "$SN_PROPS" "$T/generic.sn"
out=$(run_cli identity-restore 2>&1)
rc=$?
check "restore after generic scheme exits 0" test "$rc" -eq 0
set_serial_scheme auto

echo '-- 6. manual Action rotates again after successful cycle --'
out=$(run_cli rotate-id 2>&1)
rc=$?
check "re-enable rotation after restore exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/pre_action.sn"
propv "$i1first" > "$T/pre_action.i1"
out=$(run_cli action 2>&1)
rc=$?
printf '%s\n' "$out" > "$T/action.out"
check "Action exits 0" test "$rc" -eq 0
propv ro.serialno > "$T/post_action.sn"
check "Action rotates SN to a new value" test "$(cat "$T/post_action.sn")" != "$(cat "$T/pre_action.sn")"
check "Action result still coherent SN group" group_eq_file "$SN_PROPS" "$T/post_action.sn"
check "Action rotates IMEI slot 1" test "$(propv "$i1first")" != "$(cat "$T/pre_action.i1")"
check "Action summary has zero file candidates and rc 0" grep -q 'trigger=manual rc=0 candidates=0 backup=none deleted=0 failed=0' "$STATE/last_action.txt"
check "Action left Android ID staged for next boot" test -s "$STATE/identities/pending_android_id.tsv"
check "Action output says Android ID staged" grep -q 'Android ID values are staged' "$T/action.out"

echo '-- 7. final restore and safety checks --'
out=$(run_cli identity-restore 2>&1)
rc=$?
check "final identity-restore exits 0" test "$rc" -eq 0
check "final SN group equals original" group_is_original "$SN_PROPS"
check "final IMEI1 group equals original" group_is_original "$IMEI1_PROPS"
check "final IMEI2 group equals original" group_is_original "$IMEI2_PROPS"
check "final MEID group equals original" group_is_original "$MEID_PROPS"
check "final cpuid equals original" group_is_original "$CPUID_PROPS"
check "final legacy android_id setting equals original" test "$(setting_get secure android_id)" = "$orig_set_android"
check "final bluetooth_address setting equals original" test "$(setting_get secure bluetooth_address)" = "$orig_set_bt"
check "final extm_uuid setting equals original" test "$(setting_get global extm_uuid)" = "$orig_set_extm"
check "final key_mqs_uuid setting equals original" test "$(setting_get system key_mqs_uuid)" = "$orig_set_mqs"
check "final original_settings.tsv removed" test ! -e "$STATE/original_settings.tsv"
check "final user-0 SSAID file restored byte-for-byte" test "$(file_hash "$USERS/0/settings_ssaid.xml")" = "$hash0"
check "final user-999 SSAID file restored byte-for-byte" test "$(file_hash "$USERS/999/settings_ssaid.xml")" = "$hash999"
check "final pending plan removed" test ! -e "$STATE/identities/pending_android_id.tsv"
check "final overlay disabled marker exists" test -f "$STATE/identity_disabled"
check "history file kept after all restores" test -s "$STATE/identities/history.tsv"
check "history never printed values in rotate output" sh -c '! grep -Fq "$1" "$2" && ! grep -Fq "$3" "$2"' x "$(origv ro.serialno)" "$T/r1.out" "$(cat "$T/r1.sn")"
check "history has no after-value reused across different batches" sh -c 'awk -F "\t" "\$2==\"after\" { k=\$3 SUBSEP \$5; if (k in batch) { if (batch[k] != \$1) bad=1 } else batch[k]=\$1 } END { exit bad }" "$1"' x "$STATE/identities/history.tsv"

echo "== RESULT pass=$PASS fail=$FAIL =="
[ "$FAIL" -eq 0 ]
