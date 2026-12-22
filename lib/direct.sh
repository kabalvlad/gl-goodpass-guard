# shellcheck shell=sh
# Lock 3: clients get internet only while the GoodPass tunnel runs DIRECTLY to our node.
# GoodPass talks to its server (mpnet.json "endPoint", UDP) to exchange keys and punch
# through NAT; the data then flows straight between client and node over the same local
# UDP port. If the direct flow stops (data relayed through GoodPass servers, node gone,
# node changed its IP), the KS_DIR chain rejects every client packet until it is back.
#
# The watcher (procd service gpguard-direct, "gpx protect watch") every DIRECT_STEP s:
#   - sends 2 pings through mptun0 to the tunnel DNS (so the flow moves even with no clients),
#   - reads conntrack: the UDP flow on the GoodPass local port whose peer is not the server,
#   - direct = that flow got new packets from the peer since the last look,
#   - before opening and every DIRECT_EXIT_EVERY s: the exit IP seen through the tunnel
#     must be the IP of that flow (our node), else closed.
# Closed at boot (no state file in /var/run), opens by itself when direct, closes by itself.

DIRECT_STATE=${DIRECT_STATE:-/var/run/gpx-direct.state}
DIRECT_INIT=${DIRECT_INIT:-$INITD/gpguard-direct}
DIRECT_INIT_SRC=${DIRECT_INIT_SRC:-$GPG_ROOT/files/gpguard-direct.init}
CONNTRACK_FILE=${CONNTRACK_FILE:-/proc/net/nf_conntrack}
MPNET_JSON=${MPNET_JSON:-/etc/mptun/mpnet.json}
DIRECT_STEP=${DIRECT_STEP:-5}
DIRECT_EXIT_EVERY=${DIRECT_EXIT_EVERY:-60}

lock3_state() { if [ "$(gcfg_get protect.lock3)" = 1 ]; then echo on; else echo off; fi; }

# key=value from the state file (written only by the watcher, as root)
direct_get() { sed -n "s/^$1=//p" "$DIRECT_STATE" 2>/dev/null | head -1; }

# open | closed (lock 3 on) or off
direct_runtime() {
	[ "$(lock3_state)" = on ] || { echo off; return; }
	if [ "$(direct_get state)" = open ]; then echo open; else echo closed; fi
}

# GoodPass servers (IPv4) the tunnel talks to for keys / NAT punching
direct_servers() {
	grep -o '"endPoint" *: *"[0-9.]*:[0-9]*"' "$MPNET_JSON" 2>/dev/null |
		sed 's/.*"\([0-9.]*\):[0-9]*"$/\1/' | sort -u | tr '\n' ' '
}

# "PEER IN SRV": the direct tunnel flow (peer IP, packets received from it) and the packets
# exchanged with the GoodPass servers. "- 0 SRV" = no direct flow.
direct_flow() {
	awk -v srv=" $(direct_servers)" '
		$3 != "udp" { next }
		{
			n = 0; split("", o); split("", r)
			for (i = 4; i <= NF; i++) {
				split($i, kv, "=")
				if (kv[1] == "src") n++
				if (n == 1) o[kv[1]] = kv[2]; else if (n == 2) r[kv[1]] = kv[2]
			}
			if (index(srv, " " o["dst"] " ")) {
				lp[o["src"] ":" o["sport"]] = 1
				spk += o["packets"] + r["packets"]
				next
			}
			k++
			fs[k] = o["src"]; fsp[k] = o["sport"]; fd[k] = o["dst"]; fdp[k] = o["dport"]
			fo[k] = o["packets"] + 0; fr[k] = r["packets"] + 0
		}
		END {
			best = "-"; bin = 0
			for (i = 1; i <= k; i++) {
				if ((fd[i] ":" fdp[i]) in lp) { p = fs[i]; in_ = fo[i] }      # node opened it
				else if ((fs[i] ":" fsp[i]) in lp) { p = fd[i]; in_ = fr[i] } # we opened it
				else continue
				if (in_ >= bin) { best = p; bin = in_ }
			}
			printf "%s %d %d\n", best, bin, spk + 0
		}' "$CONNTRACK_FILE" 2>/dev/null
}

direct_probe() {
	_dns=$(uci -q get mptun.global.dns 2>/dev/null)
	case "$_dns" in "" | *[!0-9.]*) return 0 ;; esac
	ping -c 2 -W 2 -I mptun0 "$_dns" >/dev/null 2>&1
	return 0
}

# Put the firewall in line with STATE (open | closed). Only when lock 3 is on.
direct_fw() {
	[ "$(lock3_state)" = on ] || return 0
	iptables -N KS_DIR 2>/dev/null
	if [ "$1" = open ]; then
		iptables -F KS_DIR
	elif ! iptables -S KS_DIR 2>/dev/null | grep -q REJECT; then
		iptables -F KS_DIR
		iptables -A KS_DIR -o br-+ -j RETURN
		iptables -A KS_DIR -o wgserver -j RETURN
		iptables -A KS_DIR -j REJECT
	fi
	for _i in br-+ wgserver; do
		iptables -C FORWARD -i "$_i" -j KS_DIR 2>/dev/null || iptables -I FORWARD 1 -i "$_i" -j KS_DIR
	done
}

direct_save() { # STATE REASON PEER IN EXIT CHECKED SINCE
	_t="$DIRECT_STATE.tmp"
	printf 'state=%s\nreason=%s\npeer=%s\nin=%s\nexit=%s\nchecked=%s\nsince=%s\n' "$@" >"$_t" &&
		mv "$_t" "$DIRECT_STATE"
}

# One look. Uses/updates the state file. Sets DS_STATE (open|closed) and DS_REASON:
# ok | notun | noct | noflow | new (first sight of this peer) | stale (no packets: relayed)
# | exit (exit IP is not the peer) | noexit (exit IP unknown, cannot open)
direct_step() {
	_pst=$(direct_get state) _ppeer=$(direct_get peer) _pin=$(direct_get in)
	_pex=$(direct_get exit) _pchk=$(direct_get checked) _since=$(direct_get since)
	_now=$(date +%s)
	DS_STATE=closed _peer=- _in=0 _ex=$_pex _chk=${_pchk:-0}
	if [ ! -r "$CONNTRACK_FILE" ]; then
		DS_REASON=noct
	elif ! tunnel_up; then
		DS_REASON=notun
	else
		direct_probe
		# shellcheck disable=SC2046 # three words: peer, packets, server packets
		set -- $(direct_flow)
		_peer=${1:--} _in=${2:-0}
		if [ "$_peer" = - ]; then DS_REASON=noflow
		elif [ "$_peer" != "$_ppeer" ]; then DS_REASON=new
		elif [ "$_in" -le "${_pin:-0}" ]; then DS_REASON=stale
		elif [ "$_pst" = open ] && [ $((_now - _chk)) -lt "$DIRECT_EXIT_EVERY" ]; then
			DS_STATE=open DS_REASON=ok
		else
			_ex=$(summary_ipcc --interface mptun0)
			if [ "$_ex" = - ]; then
				# a check service that does not answer must not cut a working direct path
				if [ "$_pst" = open ]; then DS_STATE=open DS_REASON=ok; else DS_REASON=noexit; fi
			elif [ "${_ex%/*}" = "$_peer" ]; then
				DS_STATE=open DS_REASON=ok _chk=$_now
			else
				DS_REASON=exit _chk=$_now
			fi
		fi
	fi
	[ "$DS_STATE" = "$_pst" ] || _since=$_now
	direct_save "$DS_STATE" "$DS_REASON" "$_peer" "$_in" "${_ex:--}" "$_chk" "${_since:-$_now}"
	direct_fw "$DS_STATE"
	if [ "$DS_STATE" != "$_pst" ]; then
		if [ "$DS_STATE" = open ]; then
			logger -t gpguard "lock 3: open, tunnel goes directly to node $_peer (exit ${_ex:--})" 2>/dev/null
		else
			logger -t gpguard "lock 3: closed ($DS_REASON), peer $_peer" 2>/dev/null
		fi
	fi
	return 0
}

# gpx protect watch (run by procd): one look every DIRECT_STEP s while lock 3 is on.
direct_watch() {
	while [ "$(lock3_state)" = on ]; do
		direct_step
		sleep "$DIRECT_STEP"
	done
}

direct_service_install() {
	run cp "$DIRECT_INIT_SRC" "$DIRECT_INIT"
	run chmod +x "$DIRECT_INIT"
	run "$DIRECT_INIT" enable
	run "$DIRECT_INIT" restart
}

direct_service_remove() {
	[ -f "$DIRECT_INIT" ] || return 0
	run "$DIRECT_INIT" stop
	run "$DIRECT_INIT" disable
	run rm -f "$DIRECT_INIT"
}

# boot / after "gpx update": the watcher runs the current code and init file
direct_refresh() {
	[ "$(lock3_state)" = on ] || return 0
	if ! cmp -s "$DIRECT_INIT_SRC" "$DIRECT_INIT" 2>/dev/null; then
		direct_service_install
	else
		run "$DIRECT_INIT" enable
		run "$DIRECT_INIT" restart
	fi
}

# "now: open — direct to 149.3.7.185 (exit 149.3.7.185 GE)" / "now: CLOSED — <why>"
direct_now_text() {
	if [ "$(direct_runtime)" = open ]; then
		t l3_now_open "$(direct_get peer)" "$(direct_get exit | tr '/' ' ')"
	else
		_r=$(direct_get reason)
		case "$_r" in ok | notun | noct | noflow | new | stale | exit | noexit) ;; *) _r=start ;; esac
		t l3_now_closed "$(t "l3_r_$_r")"
	fi
}
