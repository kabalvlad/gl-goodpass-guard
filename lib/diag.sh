# shellcheck shell=sh
# gpx diag [--off SECONDS] [--ensure]: what is wrong right now, as a text report for gpx-hub.
# First line: "cause=CODE,CODE guard=RESULT". No keys or passwords are printed.
#   --off N    the router was away for N seconds: tell a reboot from a lost line
#   --ensure   the server guards the locks: switch on the ones that are off

DIAG_PING_HOST=${DIAG_PING_HOST:-1.1.1.1}

# May the server switch locks on here? Clients of a set up GoodPass only, never nodes.
guard_allowed() {
	[ "$(goodpass_identity)" = secondary ] || return 1
	base_present || [ "$(uci -q get mptun.global.enable)" = 1 ]
}

# Switch on every lock that is off. Prints on:N | timer:N | fail:N per lock, "none" or "skip".
# A lock switched off "for N minutes" is left alone: it comes back by itself.
lock_ensure() {
	guard_allowed || { echo skip; return 0; }
	_out=""
	for _g in 1 2; do
		[ "$(lock_state "$_g")" = off ] || continue
		if [ "$(gcfg_get "protect.lock${_g}_until")" ] && [ "$(lock_left "$_g")" -gt 0 ]; then
			_out="$_out,timer:$_g"
			continue
		fi
		(ASSUME_YES=1 lock_on "$_g") </dev/null >/dev/null 2>&1
		for _w in 1 2 3 4 5; do [ "$(lock_state "$_g")" = on ] && break; sleep 1; done
		if [ "$(lock_state "$_g")" = on ]; then
			_out="$_out,on:$_g"
			logger -t gpguard "lock $_g was off: switched on by the server" 2>/dev/null
		else
			_out="$_out,fail:$_g"
		fi
	done
	_out=${_out#,}
	echo "${_out:-none}"
}

# Why a lock is off, before anything is repaired.
diag_lock_cause() {
	for _g in 1 2; do
		[ "$(lock_state "$_g")" = off ] || continue
		if [ -n "$(gcfg_get "protect.lock${_g}_until")" ]; then echo lock_timer
		elif ! base_present && ! legacy_lock2 && [ -z "$(gcfg_get protect.reopen)" ]; then echo lock_never
		elif [ "$_g" = 2 ] && [ "$(gcfg_get protect.lock2)" = 0 ]; then echo lock_user
		elif [ "$_g" = 1 ] && [ -z "$(gcfg_get protect.reopen)" ]; then echo lock_user
		else echo lock_lost; fi
	done | sort -u
}

diag_locks() {
	echo "lock1=$(lock1_state) lock2=$(lock2_state) rules_file=$(base_present && echo yes || echo no)"
	uci -q show gpguard.protect
	for s in $(wan_forwardings); do echo "forwarding $s -> wan: enabled=$(uci -q get "firewall.$s.enabled")"; done
	iptables -w 10 -S KS_FWD 2>&1
	iptables -w 10 -S FORWARD 2>&1 | grep KS_FWD
	ls -l "$KS_FILE" "$UCI_CONF_DIR/firewall" 2>&1
}

diag_loss() { sed -n 's/.* \([0-9.]*\)% packet loss.*/\1/p' "$1" 2>/dev/null | cut -d. -f1; }
diag_dead() { [ "$(diag_loss "$1")" = 100 ]; } # no "loss" line = not measured
diag_lossy() { _x=$(diag_loss "$1"); [ "${_x:-0}" -ge 25 ]; }

diag_pings() { # DIR NODE-IP: all at once, about 6 s
	_gw=$(ip route show default 2>/dev/null | sed -n 's/.* via \([0-9.]*\) .*/\1/p' | head -1)
	[ -z "$_gw" ] || ping -c 5 -W 2 "$_gw" >"$1/gateway" 2>&1 &
	ping -c 5 -W 2 "$DIAG_PING_HOST" >"$1/internet" 2>&1 &
	if tunnel_up; then
		[ -z "$2" ] || ping -c 5 -W 2 -I mptun0 "$2" >"$1/node" 2>&1 &
		ping -c 5 -W 2 -I mptun0 "$DIAG_PING_HOST" >"$1/tunnel" 2>&1 &
	fi
	wait
}

diag_net_cause() { # DIR OFF-SECONDS UPTIME
	if [ "$2" -gt 0 ]; then
		if [ "$3" -lt "$2" ]; then echo reboot; else echo line; fi
	fi
	if diag_dead "$1/internet"; then echo wan_down
	elif diag_lossy "$1/internet"; then echo wan_loss; fi
	[ "$(goodpass_identity)" = secondary ] || return 0
	if ! tunnel_up; then echo gp_off
	elif diag_dead "$1/node" && diag_dead "$1/tunnel"; then echo node_silent
	elif diag_dead "$1/tunnel"; then echo node_noinet
	elif diag_lossy "$1/tunnel"; then echo tunnel_loss; fi
}

diag_section() { echo; echo "== $1"; }

cmd_diag() {
	need_root
	_off=0 _ens=0
	while [ $# -gt 0 ]; do
		case "$1" in
		--off) _off=$2; shift ;;
		--ensure) _ens=1 ;;
		*) usage; exit 2 ;;
		esac
		shift
	done
	case "$_off" in "" | *[!0-9]*) _off=0 ;; esac
	_dd=$(mktemp -d /tmp/gpx-diag.XXXXXX) || die "mktemp"
	_lc="" _gr=""
	if [ "$(goodpass_identity)" = secondary ]; then _lc=$(diag_lock_cause); fi
	diag_locks >"$_dd/locks" 2>&1
	# the locks first: the rest of the report can wait
	[ "$_ens" = 1 ] && _gr=$(lock_ensure)
	_node=$(uci -q get mptun.global.dns)
	_rx=$(cat /sys/class/net/mptun0/statistics/rx_bytes 2>/dev/null)
	diag_pings "$_dd" "$_node"
	_rx2=$(cat /sys/class/net/mptun0/statistics/rx_bytes 2>/dev/null)
	_upt=$(cut -d. -f1 "${PROC_UPTIME:-/proc/uptime}" 2>/dev/null)
	_cause=$({ [ -z "$_lc" ] || echo "$_lc"; diag_net_cause "$_dd" "$_off" "${_upt:-0}"; } | tr '\n' ',')
	_cause=${_cause%,}
	echo "cause=${_cause:-passed} guard=${_gr:--}"
	echo "time: $(date)   gpx $GPG_VERSION   role: $(goodpass_identity)"
	echo "uptime: ${_upt:-?} s   away: $_off s   load: $(cat /proc/loadavg 2>/dev/null)"
	diag_section "locks (before any repair)"; cat "$_dd/locks"
	for _f in gateway internet node tunnel; do
		diag_section "ping: $_f"
		if [ -f "$_dd/$_f" ]; then grep -vE '^$|bytes from' "$_dd/$_f"; else echo "not measured"; fi
	done
	diag_section "GoodPass"
	ip -s link show mptun0 2>&1
	echo "received while measuring: $((${_rx2:-0} - ${_rx:-0})) bytes"
	echo "node in the tunnel: ${_node:-?}"
	diag_section "uplink"
	ip route show 2>&1
	ubus call network.interface.wan status 2>/dev/null | grep -E '"(up|uptime|device|address|proto)"'
	free 2>/dev/null
	diag_section "log"
	# the GoodPass daemon repeats "Allowed IP" every few seconds and dropbear logs our own polls
	logread 2>/dev/null | grep -vE 'Allowed IP|dropbear' | grep -viE 'password|private|secret|token' | tail -n 120
	rm -rf "$_dd"
}
