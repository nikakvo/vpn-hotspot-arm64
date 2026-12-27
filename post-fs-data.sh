#!/system/bin/sh
# post-fs-data.sh - early boot: clear the previous boot's runtime state.
# Nothing is routed yet at this point (no tethering, no VPN), so there is
# nothing to install; the watchdog (service.sh) takes over after boot.
MODDIR=${0%/*}
[ -f "$MODDIR/sh/common.sh" ] || exit 0
. "$MODDIR/sh/common.sh"
# r15: one folder - the first boot after an update moves the old files
layout_migrate
mkdir -p "$STATE_DIR" "$LOGS_DIR"
rm -rf "$LOCK_DIR"
rm -f "$WD_PIDFILE" "$FEEDS_FILE" "$EV_FIFO" "$EV_OK_FILE" "$TICK_FILE" "$STATUS_FILE" \
      "$APPLIED_FILE" "$IPT_WAIT_FILE" "$STATE_DIR/events" "$STATE_DIR/monitor.pid" "$STATE_DIR/monitor.fifo" "$STATE_DIR/since" "$STATE_DIR/netd_busy" "$STATE_DIR/tunnel" "$STATE_DIR/last_vpn" "$STATE_DIR/iptr_wait"
# up to 1.0-r19 the files here were created writable for everyone
chmod -R go-w "$DATA_DIR" 2>/dev/null
