# shellcheck shell=sh
# Independent locks of the kill switch, each can be switched on/off on its own:
#   lock 1 = firewall forwardings lan/guest/iot -> wan disabled (uci)
#   lock 2 = KS_FWD chain: clients may leave only through the tunnel (files/firewall.killswitch)
#   lock 3 = KS_DIR chain: only while the tunnel runs directly to the node (lib/direct.sh)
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

lock2_state() { if iptables -S KS_FWD 2>/dev/null | grep -q REJECT; then echo on; else echo off; fi; }

lock_state() { case "$1" in 1) lock1_state ;; 2) lock2_state ;; *) lock3_state ;; esac; }

# Is any lock other than N on? (the base and the rules file must stay then)
lock_other_on() { # N
	for _o in 1 2 3; do
		[ "$_o" = "$1" ] && continue
		[ "$(lock_state "$_o")" = on ] && return 0
	done
	return 1
}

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
	case "$_ln:$_la" in [123]:on | [123]:off) ;; *) lock_usage ;; esac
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
	case "$1" in
	2) gcfg_set protect.lock2=1 ;;
	*)
		# the rules file may be new here: keep lock 2 as it is now
		[ "$(lock2_state)" = on ] || base_present || gcfg_set protect.lock2=0
		;;
	esac
	if [ "$1" = 1 ]; then
		lock1_close
	elif [ "$1" = 3 ]; then
		gcfg_set protect.lock3=1
		run rm -f "$DIRECT_STATE" # start closed: open only after a fresh direct check
	fi
	base_ensure
	run "$INITD/firewall" reload
	[ "$1" = 3 ] && direct_service_install
	ok "$(t lk_now_on "$1")"
	[ "$1" = 3 ] && info "$(t l3_wait)"
	return 0
}

lock_off() { # N MINUTES
	if [ "$1" = 2 ] && legacy_lock2; then
		die "$(t lk_legacy2 "${FIREWALL_USER:-/etc/firewall.user}")"
	fi
	if [ "$1" = 3 ]; then
		say "$(t l3_off_note)"
	elif [ "$(lock_state "$((3 - $1))")" = on ]; then
		say "$(t lk_stays "$1" "$((3 - $1))")"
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
	case "$1" in
	1) lock1_open ;;
	2) gcfg_set protect.lock2=0 ;;
	3)
		gcfg_set protect.lock3=0
		direct_service_remove
		run rm -f "$DIRECT_STATE"
		;;
	esac
	[ "$1" = 1 ] || ! base_present || cmp -s "$KS_SRC" "$KS_FILE" || ks_install
	if lock_other_on "$1"; then
		run "$INITD/firewall" reload
	else
		base_remove
		run "$INITD/firewall" restart
	fi
	ok "$(t lk_now_off "$1")"
}

lock_report() {
	for _n in 1 2 3; do
		if [ "$(lock_state "$_n")" = on ]; then
			ok "$(t lk_is_on "$_n")"
			[ "$_n" = 3 ] && info "$(direct_now_text)"
			continue
		fi
		_l=$(lock_left "$_n")
		if [ -n "$_l" ]; then warn "$(t lk_is_off_for "$_n" "$_l")"
		elif [ "$_n" = 3 ]; then info "$(t lk_is_off 3)" # optional lock: off is normal
		else warn "$(t lk_is_off "$_n")"; fi
	done
}

lock_timer_pending() { [ -n "$(gcfg_get protect.lock1_until)$(gcfg_get protect.lock2_until)$(gcfg_get protect.lock3_until)" ]; }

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
		for _n in 1 2 3; do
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
