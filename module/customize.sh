#!/system/bin/sh
# This script is SOURCED by the KernelSU/Magisk installer; do not exit here.
# KernelSU resets extracted module files to 0644, so restore executable bits
# for the entry points and the CLI after installation.

if [ -n "${MODPATH:-}" ]; then
  for rel in action.sh post-fs-data.sh service.sh uninstall.sh bin/antimark; do
    if [ -f "$MODPATH/$rel" ]; then
      chmod 0755 "$MODPATH/$rel" 2>/dev/null || true
    fi
  done
fi
