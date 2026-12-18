#!/system/bin/sh
MODDIR=${0%/*}
sh_path=/system/bin/sh
cli="$MODDIR/bin/antimark"
if command -v setsid >/dev/null 2>&1; then
  setsid "$sh_path" "$cli" service </dev/null >/dev/null 2>&1 &
else
  "$sh_path" "$cli" service </dev/null >/dev/null 2>&1 &
fi
exit 0
