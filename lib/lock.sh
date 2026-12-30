# shellcheck shell=sh
# Two independent locks of the kill switch, each can be switched on/off on its own:
#   lock 1 = firewall forwardings lan/guest/iot -> wan disabled (uci)
#   lock 2 = KS_FWD chain: clients may leave only through the tunnel (files/firewall.killswitch)
# "Base" (DNS via GoodPass, no IPv6 for clients, UPnP off) stays while at least one lock is on.
# A lock switched off "for N minutes" comes back by itself (timer survives a lost SSH session
# and a reboot: the deadline is kept in uci gpguard.protect.lockN_until).

LOCK_TIMER_PID=${LOCK_TIMER_PID:-/var/run/gpx-lock-timer.pid}
LOCK_TIMER_STEP=${LOCK_TIMER_STEP:-10}
# GL firmware opens "<vpn server>2wan" again when the server comes up: this hook closes it.
LOCK1_HOTPLUG=${LOCK1_HOTPLUG:-/etc/hotplug.d/iface/95-gpguard-lock1}
LOCK1_HOTPLUG_SRC="$GPG_ROOT/files/gpguard-lock1.hotplug"
LOCK1_MUTEX=${LOCK1_MUTEX:-/var/run/gpx-lock1.lock}

lock1_state() { # on | off
	_n=0
	for s in $(wan_forwardings); do
		_n=$((_n + 1))
		[ "$(uci -q get "firewall.$s.enabled")" = 0 ] || { echo off; return; }
	done
	# no lan->wan forwarding at all: closed, but count it only when gpguard protection is set up
	if [ "$_n" -gt 0 ] || base_present; then echo on; else echo off; fi
}

# -w: without it a busy firewall ("another app is holding the xtables lock") looks like "off"
lock2_state() { if iptables -w 10 -S KS_FWD 2>/dev/null | grep -q REJECT; then echo on; else echo off; fi; }

lock_state() { if [ "$1" = 1 ]; then lock1_state; else lock2_state; fi; }

base_present() { [ -f "$KS_FILE" ] && [ "$(uci -q get firewall.killswitch.path)" = "$KS_FILE" ]; }

# Minutes left until a lock switched off for a while comes back (empty: no timer).
lock_left() {
	_u=$(gcfg_get "protect.lock$1_until")
	[ -n "$_u" ] || return 0
	_s=$((_u - $(date +%s)))
	[ "$_s" -gt 0 ] || _s=0
	echo $(((_s + 59) / 60))
}

# lock 2 is also written in an old hand-made /etc/firewall.user: switching it off would not hold
legacy_lock2() { grep -q 'KS_FWD' "${FIREWALL_USER:-/etc/firewall.user}" 2>/dev/null; }

# DNS / IPv6 / UPnP part plus the rules file (with the lock 2 switch inside).
base_ensure() {
	if base_present; then
		cmp -s "$KS_SRC" "$KS_FILE" || ks_install # older gpguard file: same rules + lock 2 switch
		return 0
	fi
	ipv6_off
	upnp_off
	ks_install
	run "$INITD/network" reload
}

base_remove() {
	run uci -q delete firewall.killswitch
	run uci commit firewall
	backup_file "$KS_FILE"
	run rm -f "$KS_FILE"
	remove_line "$SYSUPGRADE_CONF" "$KS_FILE"
}

# Lock 1 was switched on by gpguard and is not off for a while.
lock1_wanted() { [ -n "$(gcfg_get protect.reopen)" ] && [ -z "$(gcfg_get protect.lock1_until)" ]; }

lock1_hook_install() {
	keep_on_upgrade "$LOCK1_HOTPLUG"
	cmp -s "$LOCK1_HOTPLUG_SRC" "$LOCK1_HOTPLUG" 2>/dev/null && return 0
	run mkdir -p "$(dirname "$LOCK1_HOTPLUG")"
	run cp "$LOCK1_HOTPLUG_SRC" "$LOCK1_HOTPLUG"
}

lock1_hook_remove() {
	run rm -f "$LOCK1_HOTPLUG"
	remove_line "$SYSUPGRADE_CONF" "$LOCK1_HOTPLUG"
}

# Add forwardings to the list that "lock 1 off" opens again (they were open, not by us).
lock1_reopen_add() {
	_r=$(gcfg_get protect.reopen)
	[ "$_r" = none ] && _r=""
	for s in "$@"; do
		case " $_r " in *" $s "*) ;; *) _r="$_r $s" ;; esac
	done
	gcfg_set "protect.reopen=${_r# }"
}

# gpx protect enforce (hotplug, boot): close "->wan" forwardings the firmware opened again.
lock1_enforce() {
	lock1_wanted || return 0
	mkdir "$LOCK1_MUTEX" 2>/dev/null || return 0
	_fixed=""
	for s in $(wan_forwardings); do
		[ "$(uci -q get "firewall.$s.enabled")" = 0 ] && continue
		run uci set "firewall.$s.enabled=0"
		_fixed="$_fixed $s"
	done
	if [ -n "$_fixed" ]; then
		run uci commit firewall
		# shellcheck disable=SC2086 # one argument per section name
		lock1_reopen_add $_fixed
		run "$INITD/firewall" reload >/dev/null 2>&1
		logger -t gpguard "lock 1 closed again (opened by firmware):$_fixed" 2>/dev/null
	fi
	rmdir "$LOCK1_MUTEX" 2>/dev/null
	return 0
}

lock_usage() { die "$(t lk_usage)"; }

# lock_set 1|2 on|off [MINUTES]  (off with MINUTES > 0: comes back by itself)
lock_set() {
	_ln=$1 _la=$2 _lm=${3:-0}
	case "$_ln:$_la" in 1:on | 1:off | 2:on | 2:off) ;; *) lock_usage ;; esac
	case "$_lm" in "" | *[!0-9]*) lock_usage ;; esac
	need_root
	if [ "$_la" = off ] && [ "$_lm" = 0 ] && [ "$(lock_state "$_ln")" = off ]; then
		gcfg_del "protect.lock${_ln}_until"
		say "$(t lk_is_off "$_ln")"
		return 0
	fi
	if [ "$_la" = on ]; then lock_on "$_ln"; else lock_off "$_ln" "$_lm"; fi || return 1
	[ "$DRY" = 1 ] || sleep 2
	lock_report
}

lock_on() {
	if [ "$(goodpass_identity)" = primary ] && [ "$FORCE" != 1 ]; then
		die "$(t pr_1)"
	fi
	tunnel_up || warn "$(t pr_2)"
	gcfg_del "protect.lock$1_until"
	if [ "$1" = 1 ]; then
		# the rules file may be new here: keep lock 2 as it is now
		[ "$(lock2_state)" = on ] || base_present || gcfg_set protect.lock2=0
		lock1_close
	else
		gcfg_set protect.lock2=1
	fi
	base_ensure
	run "$INITD/firewall" reload
	logger -t gpguard "lock $1 on" 2>/dev/null
	ok "$(t lk_now_on "$1")"
}

lock_off() { # N MINUTES
	_other=$((3 - $1))
	if [ "$1" = 2 ] && legacy_lock2; then
		die "$(t lk_legacy2 "${FIREWALL_USER:-/etc/firewall.user}")"
	fi
	if [ "$(lock_state "$_other")" = on ]; then
		say "$(t lk_stays "$1" "$_other")"
	else
		warn "$(t lk_last "$1")"
	fi
	[ "$2" -gt 0 ] && say "$(t lk_back_in "$1" "$2")"
	confirm "$(t lk_confirm "$1")" || return 1
	# the way back is armed BEFORE the lock opens: a lost SSH session cannot leave it open
	if [ "$2" -gt 0 ]; then
		gcfg_set "protect.lock$1_until=$(($(date +%s) + $2 * 60))"
		lock_timer_spawn
	else
		gcfg_del "protect.lock$1_until"
	fi
	if [ "$1" = 1 ]; then
		lock1_open
	else
		gcfg_set protect.lock2=0
		! base_present || cmp -s "$KS_SRC" "$KS_FILE" || ks_install
	fi
	if [ "$(lock_state "$_other")" = on ]; then
		run "$INITD/firewall" reload
	else
		base_remove
		run "$INITD/firewall" restart
	fi
	logger -t gpguard "lock $1 off by command (minutes: $2, from: ${SSH_CLIENT:-console})" 2>/dev/null
	ok "$(t lk_now_off "$1")"
}

lock_report() {
	for _n in 1 2; do
		if [ "$(lock_state "$_n")" = on ]; then ok "$(t lk_is_on "$_n")"
		else
			_l=$(lock_left "$_n")
			if [ -n "$_l" ]; then warn "$(t lk_is_off_for "$_n" "$_l")"; else warn "$(t lk_is_off "$_n")"; fi
		fi
	done
}

lock_timer_pending() { [ -n "$(gcfg_get protect.lock1_until)$(gcfg_get protect.lock2_until)" ]; }

# Detached from the SSH session: a lost connection must not cancel the way back.
lock_timer_spawn() {
	[ "$DRY" = 1 ] && return 0
	if [ -f "$LOCK_TIMER_PID" ] && kill -0 "$(cat "$LOCK_TIMER_PID" 2>/dev/null)" 2>/dev/null; then
		return 0
	fi
	if have setsid; then
		setsid "$GPG_ROOT/gpguard" protect timer </dev/null >/dev/null 2>&1 &
	else
		nohup "$GPG_ROOT/gpguard" protect timer </dev/null >/dev/null 2>&1 &
	fi
}

# gpx protect timer: switch locks back on when their time is up, then exit.
lock_timer_run() {
	echo $$ >"$LOCK_TIMER_PID" 2>/dev/null
	while lock_timer_pending; do
		_now=$(date +%s)
		for _n in 1 2; do
			_u=$(gcfg_get "protect.lock${_n}_until")
			[ -n "$_u" ] && [ "$_now" -ge "$_u" ] || continue
			# lock_on clears the deadline itself; on failure keep trying every minute
			if (ASSUME_YES=1 lock_on "$_n") >/dev/null 2>&1; then
				logger -t gpguard "lock $_n back on (timer)" 2>/dev/null
			else
				logger -t gpguard "lock $_n: timer could not switch it back on, retry in 1 min" 2>/dev/null
				gcfg_set "protect.lock${_n}_until=$((_now + 60))"
			fi
		done
		lock_timer_pending && sleep "$LOCK_TIMER_STEP"
	done
	rm -f "$LOCK_TIMER_PID"
}

# gpx 0.8.0-0.8.1 had an optional lock 3 (chain KS_DIR + watcher gpguard-direct). It is gone:
# remove what it left on the router. Locks 1 and 2 are not touched, the firewall is not reloaded.
LOCK3_INIT=${LOCK3_INIT:-$INITD/gpguard-direct}
LOCK3_STATE=${LOCK3_STATE:-/var/run/gpx-direct.state}
lock3_cleanup() {
	if [ -f "$LOCK3_INIT" ]; then
		run "$LOCK3_INIT" stop
		run "$LOCK3_INIT" disable
		run rm -f "$LOCK3_INIT"
	fi
	run rm -f "$LOCK3_STATE"
	[ -z "$(gcfg_get protect.lock3)" ] || gcfg_del protect.lock3
	[ -z "$(gcfg_get protect.lock3_until)" ] || gcfg_del protect.lock3_until
	# the rules file first: a firewall reload must not bring the chain back
	if base_present && grep -q KS_DIR "$KS_FILE"; then ks_install; fi
	iptables -w -S KS_DIR >/dev/null 2>&1 || return 0
	for _i in br-+ wgserver; do
		if iptables -w -C FORWARD -i "$_i" -j KS_DIR 2>/dev/null; then
			run iptables -w -D FORWARD -i "$_i" -j KS_DIR
		fi
	done
	run iptables -w -F KS_DIR
	run iptables -w -X KS_DIR
}
