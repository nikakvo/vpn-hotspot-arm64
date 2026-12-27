#!/system/bin/sh
# service.sh - the watchdog.
#
# Keeps the routing/firewall in line with reality: hotspot on/off, subnet
# changes, VPN up/down/reconnect (new routing table), server switch (new
# interface name), MTU changes, netd reordering or flushing FORWARD, the
# sibling modules pausing. Settings are read fresh on every pass.
#
# It sleeps until something happens. A full pass (vhs_sync, sh/rules.sh)
# starts dozens of small programs; up to 1.0-r19 it ran every 10 s and after
# every network event, also with the hotspot off, when there is nothing to
# protect. Now every event is a line in one FIFO, and the loop waits in a
# single "read" on it (a shell builtin, no program runs):
#   ip monitor   Android's tether rule (21000) = a hotspot starts or stops:
#                a new one is blocked at once (kill switch), the pass follows
#                when the burst of events has settled. While a hotspot is on
#                also the VPN's rules, links, addresses and routes
#   inotifyd     settings.conf; while a hotspot is on also the lock file every
#                iptables command opens (our rules may have been changed) and
#                WG Shield's status (another server, off, paused)
#   ctl.sh       "wake" after a setting was changed
# Timers only for what has no event: the tunnel's byte counters (every TICK s
# while devices use it, read without starting a program) and a full pass now
# and then to be safe. Where the events do not work: a pass every TICK s.

MODDIR=${0%/*}
. "$MODDIR/sh/common.sh"
. "$MODDIR/sh/rules.sh"
VHS_HEALTH_UPDATE=1   # only the watchdog measures the tunnel

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 2; done

mkdir -p "$STATE_DIR" "$LOGS_DIR"
conf_init
log_trim

# One watchdog only
_old=$(wd_pid)
if [ -n "$_old" ] && [ "$_old" != "$$" ]; then
  log_warn "watchdog already running (pid $_old) - not starting another"
  exit 0
fi
echo "$$" > "$WD_PIDFILE"
log_info "watchdog started (pid $$)"

FULL=${VHS_FULL:-900}           # s: a full pass although nothing was reported
FULL_ON=${VHS_FULL_ON:-300}     # s: the same while devices go through the VPN
FULL_BLOCK=${VHS_FULL_BLOCK:-60}   # s: ... while a hotspot is on without a VPN
IDLE_LOOK=${VHS_IDLE_LOOK:-300} # s: is there really no hotspot? (one program)
NEVER=2000000000                # mksh counts in 32 bits
XTLOCK="${VHS_XTLOCK:-/system/etc/xtables.lock}"
[ -f "$XTLOCK" ] || XTLOCK=""

at_most() { eval "[ \"\$$1\" -le \"$2\" ] || $1=$2"; }   # bring a deadline forward
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }

# ── Event sources ────────────────────────────────────────────────────────────
FIFO_OK=0
MON_PID=""; MON_N=0             # subshells that run ip monitor / inotifyd
INO_PID=""; INO_N=0; INO_FOR=""
FEED_N=0; FEED_TRIES=0; FEED_AT=0

feeds_stop() {
  kill "$!" 2>/dev/null         # started just now, its pid not noted yet
  for _p in "$MON_PID" "$INO_PID"; do [ -n "$_p" ] && kill "$_p" 2>/dev/null; done
  feeds_clean
}

# feed <tag> <command...>: runs the command with its output into the FIFO, in
# a subshell that writes "EXIT <tag> <number> #E" when it ends. Sets FEED_PID.
feed() {
  FEED_N=$((FEED_N + 1))
  feeds_forget "$1"
  (
    # stopped just while the program starts (_c not known yet): noted in _q
    _c=""; _q=""
    trap '_q=1; [ -z "$_c" ] || { kill "$_c" 2>/dev/null; exit 0; }' TERM INT
    trap - EXIT HUP
    _tag=$1; shift
    "$@" >&3 2>/dev/null </dev/null &
    _c=$!
    [ -z "$_q" ] || { kill "$_c" 2>/dev/null; exit 0; }
    echo "$_tag $_c" >> "$FEEDS_FILE"
    wait "$_c"
    echo "EXIT $_tag $FEED_N #E" >&3
  ) &
  FEED_PID=$!
  echo "$1 $FEED_PID" >> "$FEEDS_FILE"
}

mon_start() {
  [ -n "$IP_BIN" ] || return 1
  feed monitor "$IP_BIN" monitor link address route rule
  MON_PID=$FEED_PID; MON_N=$FEED_N
}

INO_BIN=""
if [ -n "$VHS_INOTIFYD" ]; then INO_BIN=$VHS_INOTIFYD
elif [ -n "$BB" ] && "$BB" --list 2>/dev/null | grep -qx inotifyd; then INO_BIN="$BB inotifyd"
elif [ -x /system/bin/inotifyd ]; then INO_BIN=/system/bin/inotifyd; fi
LOCK_OK=0       # 1 = the iptables lock file has reported since inotifyd started
ino_start() { # <idle|on>: what is watched depends on whether a hotspot is on
  if [ -n "$INO_PID" ]; then kill "$INO_PID" 2>/dev/null; INO_PID=""; fi
  INO_FOR=$1; LOCK_OK=0
  [ -n "$INO_BIN" ] || return 1
  set -- "$DATA_DIR:wy"
  if [ "$INO_FOR" = on ]; then
    [ -n "$XTLOCK" ] && set -- "$@" "$XTLOCK:0w"
    [ -d "$WGS_MODDIR" ] && set -- "$@" "$WGS_MODDIR:nd"
    [ -d "${WGS_STATUS_NEW%/*}" ] && set -- "$@" "${WGS_STATUS_NEW%/*}:wy"
    [ -d "${WGS_STATUS_OLD%/*}" ] && set -- "$@" "${WGS_STATUS_OLD%/*}:wy"
  fi
  # shellcheck disable=SC2086 # INO_BIN: a program and its applet name
  feed inotify $INO_BIN - "$@"
  INO_PID=$FEED_PID; INO_N=$FEED_N
}

# A helper is gone: its "EXIT" line said so (the number: not one that was
# replaced already), or its process is no longer there (the line got lost)
mon_gone() { [ -n "$MON_PID" ] || return 0; MON_PID=""; PASS_AT=0; log_warn "network events stopped - starting them again"; }
ino_gone() { [ -n "$INO_PID" ] || return 0; INO_PID=""; PASS_AT=0; }

# (Re)start what is not running: three times, then again after FULL s.
EV_OK=""
feeds_check() {
  _want=idle; [ -n "$P_TETHERS" ] && _want=on
  if [ "$FIFO_OK" = 1 ]; then
    if [ -z "$MON_PID" ] || { [ -z "$INO_PID" ] && [ -n "$INO_BIN" ]; }; then
      [ $((NOW - FEED_AT)) -ge "$FULL" ] && FEED_TRIES=0
      if [ "$FEED_TRIES" -lt 3 ]; then
        FEED_TRIES=$((FEED_TRIES + 1)); FEED_AT=$NOW
        [ -n "$MON_PID" ] || mon_start
        [ -n "$INO_PID" ] || ino_start "$_want"
        sleep 0.3 2>/dev/null || sleep 1
        alive "$MON_PID" || MON_PID=""
        alive "$INO_PID" || INO_PID=""
        at_most FOLLOW_AT $((NOW + 3))     # what changed before they listened
      fi
    fi
    if [ -n "$INO_PID" ] && [ "$INO_FOR" != "$_want" ]; then
      ino_start "$_want"
      [ "$_want" = on ] && at_most FOLLOW_AT $((NOW + 3))
    fi
  fi
  _was=$EV_OK
  if [ -n "$MON_PID" ] && [ -n "$INO_PID" ]; then EV_OK=1; else EV_OK=0; fi
  if [ "$EV_OK" != "$_was" ]; then
    if [ "$EV_OK" = 1 ]; then : > "$EV_OK_FILE"; log_info "events: on (network, settings)"
    else rm -f "$EV_OK_FILE"; log_warn "events unavailable - checking every ${TICK}s"; fi
  fi
  unset _want _was
}

# ── What a line means ────────────────────────────────────────────────────────
# A pass when it has been quiet for SETTLE s: netd is busy exactly now - a VPN
# coming up or going down, a hotspot starting - and must not have to wait for
# our xtables lock. At the latest SETTLE_MAX s after the first event.
need_pass() {
  [ "$EV_FIRST" != 0 ] || EV_FIRST=$NOW
  SETTLE_AT=$((NOW + SETTLE))
  [ "$SETTLE_AT" -le $((EV_FIRST + SETTLE_MAX)) ] || SETTLE_AT=$((EV_FIRST + SETTLE_MAX))
}
# Someone used iptables (often only a question) or changed our ip rules (often
# ourselves): compare soon. Each comparison doubles the wait before the next
# one, up to TICK s; 30 quiet seconds reset it.
need_look() {
  [ -n "$P_TETHERS" ] || return 0
  [ $((NOW - L_EV)) -ge 30 ] && L_GAP=1
  L_EV=$NOW
  _x=$((L_LAST + L_GAP)); [ "$_x" -ge "$NOW" ] || _x=$NOW
  at_most LOOK_AT "$_x"
}
# "21000: from all iif wlan2 lookup wlan0": a tether interface that is not in
# our plan is blocked until the pass has set it up (ip rule only, no lock)
guard_new() {
  _gi=${1#* iif }; _gi=${_gi%% *}
  case "$1" in *" iif "*) ;; *) return ;; esac
  case " $P_TETHERS " in *" $_gi="*) return ;; esac
  case " $GUARDED " in *" $_gi "*) return ;; esac
  [ "$(conf_get ENABLED)" = 1 ] && [ "$(conf_get KILL_SWITCH)" = 1 ] || return
  _guard_add "$_gi"
  GUARDED="$GUARDED $_gi"
}
# A link, address or route line: does it concern the hotspot or a VPN?
ours() {
  [ -n "$P_TETHERS" ] || return 1
  case "$1" in *" tun"[0-9]* | *" wg"* | *" ppp"* | *" ipsec"* | *" tap"[0-9]*) return 0 ;; esac
  for _e in $P_TETHERS "$VPN_IF" "$C_VPN_IFACE"; do
    _e=${_e%%=*}
    [ -n "$_e" ] || continue
    case "$1" in *" $_e "* | *" $_e: "* | *" $_e@"*) return 0 ;; esac
  done
  return 1
}
# busybox "read" drops what it had when its time runs out in the middle of a
# line: a line can lack its beginning, seldom all of it. So files are known by
# the END of the line, pieces of a rule's number count, and an empty line
# means "something happened".
on_event() {
  case "$1" in
    "") need_pass; return ;;
    wake | ake | ke | e) PASS_AT=0; return ;;
    "EXIT monitor $MON_N #E") mon_gone; return ;;
    "EXIT inotify $INO_N #E") ino_gone; return ;;
    *"#E") return ;;                                  # one that was replaced
    21000:*) guard_new "$1"; need_pass; return ;;
    "Deleted 21000:"*) need_pass; return ;;
    2[01][0-9][0-9][0-9]:* | "Deleted 20"[0-9][0-9][0-9]:*) need_look; return ;;
    1[1237]000:* | "Deleted 1"[1237]000:*)            # VPN, local networks
      if [ -n "$P_TETHERS" ]; then need_pass; else at_most IDLE_AT $((NOW + SETTLE)); fi; return ;;
    1000:*from* | 0*:*from*) need_pass; return ;;     # cut
    [0-9]*:*from* | "Deleted "[0-9]*:*from*) return ;;   # other rules
    *xtables.lock | *s.lock) LOCK_OK=1; need_look; return ;;
    *settings.conf | *s.conf) PASS_AT=0; return ;;
    *status) wgs_look; return ;;
    *"$WGS_MODDIR"*) case "$1" in *disable | *remove) need_pass ;; esac; return ;;
    *"	"*.tmp | *"	"*.tmp.* | *"	"tick) return ;;     # other files of the folders
    *" lookup "* | *unreachable*) need_pass; return ;;   # the end of some rule
  esac
  ours "$1" && need_pass
}

# wait_event <seconds>: until a line comes or the time is over. After a line
# whatever follows within 0.2 s is taken too: netd changes many rules in a row
wait_event() {
  _t0=$NOW
  if [ "$FIFO_OK" = 0 ]; then sleep "$1"; set_now; return; fi
  _l=""; _r=1
  read -r -t "$1" _l <&3 2>/dev/null && _r=0
  set_now
  if [ "$_r" != 0 ] && [ -z "$_l" ]; then
    # a read that comes back at once without a line must not become a busy loop
    [ "$NOW" -gt "$_t0" ] || sleep 1
    return
  fi
  on_event "$_l"
  [ "$_l" = wake ] && return
  _i=0
  while [ "$_i" -lt 50 ] && read -r -t 0.2 _l <&3 2>/dev/null; do on_event "$_l"; _i=$((_i + 1)); done
  set_now
}

# ── Looks: small questions between the passes ────────────────────────────────
# What the plan and vhs_verify decide on, as one text
fw_now() {
  {
    if [ -n "$IPTS4_BIN" ]; then "$IPTS4_BIN" 2>/dev/null
    else for _ft in filter nat mangle; do ipt_dump 4 "$_ft"; done; fi
    [ "$S_V6" = 1 ] && ipt_dump 6 filter
    ip rule 2>/dev/null
  } | grep -E '^(-A (FORWARD|VHS_|tetherctrl_FORWARD|PREROUTING|POSTROUTING|OUTPUT .*--dport 53)|(20350|20400|20500|20600|21000):)'
}
# WG Shield's tunnel, as far as it matters here (its file is also rewritten
# when only its numbers change)
wgs_key() {
  WGS_KEY=""
  while IFS='=' read -r _k _v; do
    case "$_k" in state | reason | iface | table | tunnel) WGS_KEY="$WGS_KEY $_v" ;; esac
  done 2>/dev/null < "$(wgs_status_file)"
  [ -f "$WGS_MODDIR/disable" ] || [ -f "$WGS_MODDIR/remove" ] && WGS_KEY=off
  unset _k _v
}
wgs_look() {
  [ -n "$P_TETHERS" ] || return 0
  wgs_key
  [ "$WGS_KEY" = "$WGS_SEEN" ] || at_most PASS_AT $((NOW + 1))
}
fw_look() {
  L_LAST=$NOW; LOOK_AT=$NEVER
  L_GAP=$((L_GAP * 2)); [ "$L_GAP" -le "$TICK" ] || L_GAP=$TICK
  wgs_look
  if [ "$(fw_now)" != "$FW_SEEN" ]; then PASS_AT=0; L_GAP=1; return; fi
  [ "$LOCK_OK" = 1 ] || LOOK_AT=$((NOW + TICK))
}
# No hotspot known: is there one after all? (its event got lost)
idle_look() {
  IDLE_AT=$((NOW + IDLE_LOOK))
  _il=$(ip rule 2>/dev/null)
  case "$_il" in *21000:*) ;; *) return ;; esac
  for _in in $(printf '%s\n' "$_il" | sed -n 's/^21000:.* iif \([A-Za-z0-9_.-]*\) .*/\1/p' | sort -u); do
    [ -d "/sys/class/net/$_in" ] || continue
    [ "$P_STATE" = disabled ] || { vhs_quick_guard; PASS_AT=0; }
    break
  done
}

# ── The full pass ────────────────────────────────────────────────────────────
do_pass() {
  if shutting_down; then
    QUIET_ON_SHUTDOWN=0; log_info "watchdog: system shutting down, stopping"; exit 0
  fi
  _ev=$EV_FIRST; EV_FIRST=0; SETTLE_AT=$NEVER
  # As it is BEFORE the pass: when the pass changes something, the next look
  # sees a difference and there is one more pass, but nothing is missed
  if [ -n "$P_TETHERS" ]; then FW_SEEN=$(fw_now); else FW_SEEN=-; fi
  wgs_key; WGS_SEEN=$WGS_KEY
  vhs_sync
  _src=$?
  GUARDED=""
  C_VPN_IFACE=$(conf_get VPN_IFACE)
  date +%s > "$TICK_FILE"
  set_now
  [ "$FOLLOW_AT" -gt "$NOW" ] || FOLLOW_AT=$NEVER
  # netd goes on for some seconds after its last event: one more pass
  [ "$_ev" = 0 ] || [ -z "$P_TETHERS" ] || at_most FOLLOW_AT $((NOW + 10))
  feeds_check
  # When is the next one needed, if nothing is reported until then?
  HEALTH_AT=$NEVER; IDLE_AT=$NEVER
  if [ "$_src" = 2 ]; then
    # changed under us, or netd is in the middle of a VPN change
    [ "$P_STATE" = passthrough ] || vhs_quick_guard
    PASS_AT=$((NOW + SETTLE))
  elif [ -z "$P_TETHERS" ]; then
    PASS_AT=$((NOW + FULL)); IDLE_AT=$((NOW + IDLE_LOOK)); LOOK_AT=$NEVER
    log_trim
  else
    if [ "$P_STATE" = vpn ]; then PASS_AT=$((NOW + FULL_ON)); else PASS_AT=$((NOW + FULL_BLOCK)); fi
    case "$P_TETHERS" in *"=-"*) PASS_AT=$((NOW + SETTLE)) ;; esac   # no address yet
    [ -z "$VPN_IF" ] || HEALTH_AT=$((NOW + TICK))
    [ "$FW_SEEN" != - ] || at_most LOOK_AT $((NOW + 1))
    [ "$LOCK_OK" = 1 ] || at_most LOOK_AT $((NOW + TICK))
    log_trim
  fi
  [ "$EV_OK" = 1 ] || at_most PASS_AT $((NOW + TICK))
  unset _ev _src
}

_wd_exit() {
  rm -f "$WD_PIDFILE"
  log_info "watchdog stopped"
  exit 0
}
trap 'feeds_stop' EXIT
trap '_wd_exit' TERM INT HUP

feeds_clean
rm -f "$EV_FIFO"
if mkfifo -m 600 "$EV_FIFO" 2>/dev/null; then exec 3<>"$EV_FIFO"; FIFO_OK=1   # read+write: never blocks, never ends
else log_warn "no event pipe - checking every ${TICK}s"; fi

# 1.0-r17: quiet and gone while the phone shuts down (see shutting_down)
QUIET_ON_SHUTDOWN=1
P_TETHERS=""; P_STATE=""; VPN_IF=""; C_VPN_IFACE=""; GUARDED=""
PASS_AT=0; SETTLE_AT=$NEVER; FOLLOW_AT=$NEVER; LOOK_AT=$NEVER; HEALTH_AT=$NEVER; IDLE_AT=$NEVER
EV_FIRST=0; L_EV=0; L_LAST=0; L_GAP=1; FW_SEEN=-; WGS_SEEN=""
while :; do
  set_now
  [ -z "$MON_PID" ] || alive "$MON_PID" || mon_gone
  [ -z "$INO_PID" ] || alive "$INO_PID" || ino_gone
  if [ "$NOW" -ge "$PASS_AT" ] || [ "$NOW" -ge "$SETTLE_AT" ] || [ "$NOW" -ge "$FOLLOW_AT" ]; then
    do_pass
  elif [ "$NOW" -ge "$LOOK_AT" ]; then
    fw_look
  elif [ "$NOW" -ge "$HEALTH_AT" ]; then
    HEALTH_AT=$((NOW + TICK))
    tunnel_health "$VPN_IF"
    [ "$VPN_HEALTH" = "$P_TUN" ] || PASS_AT=0
  elif [ "$NOW" -ge "$IDLE_AT" ]; then
    idle_look
  else
    _next=$PASS_AT
    for _x in "$SETTLE_AT" "$FOLLOW_AT" "$LOOK_AT" "$HEALTH_AT" "$IDLE_AT"; do [ "$_x" -lt "$_next" ] && _next=$_x; done
    _next=$((_next - NOW))
    [ "$FIFO_OK" = 0 ] && [ "$_next" -gt "$TICK" ] && _next=$TICK
    wait_event "$_next"
  fi
done
