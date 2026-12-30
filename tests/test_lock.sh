# shellcheck shell=sh
# Two locks switched on/off one by one, the timer that brings a lock back, gpx summary.
# seed_router comes from test_protect.sh

ks_loaded() { # lock 2 really loaded (what lock2_state reads)
	printf -- '-N KS_FWD\n-A KS_FWD -o mptun0 -j RETURN\n-A KS_FWD -j REJECT\n' >"$MOCK_OUT/iptables_-w_10_-S_KS_FWD"
}

test_lock2_off_keeps_lock1_and_base() {
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	: >"$MOCK_LOG"
	out=$(gpg -y protect lock2 off)
	assert_eq "$(uci_get gpguard.protect.lock2)" 0
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0 "lock 1 must stay closed"
	[ -f "$KS_FILE" ] || fail "base removed while lock 1 is on"
	grep -q "firewall reload" "$MOCK_LOG" || fail "firewall not reloaded"
	assert_contains "$out" "Остаётся замок 1"
}

test_lock1_off_when_lock2_off_removes_base() {
	seed_router
	gpg -y protect on >/dev/null
	gpg -y protect lock2 off >/dev/null
	out=$(gpg -y protect lock1 off)
	assert_contains "$out" "последний"
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 1
	[ ! -f "$KS_FILE" ] || fail "base must go with the last lock"
	assert_eq "$(uci_get firewall.killswitch.path)" ""
	grep -q "firewall restart" "$MOCK_LOG" || fail "firewall not restarted"
}

test_lock1_on_from_scratch_keeps_lock2_off() {
	seed_router
	gpg -y protect lock1 on >/dev/null
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0
	assert_eq "$(uci_get gpguard.protect.lock2)" 0 "lock 2 must not come on with lock 1"
	cmp -s "$REPO/files/firewall.killswitch" "$KS_FILE" || fail "rules file not installed"
	assert_eq "$(uci_get network.wan.ipv6)" 0
}

test_lock2_on_sets_flag() {
	seed_router
	gpg -y protect lock1 on >/dev/null
	gpg -y protect lock2 on >/dev/null
	assert_eq "$(uci_get gpguard.protect.lock2)" 1
}

test_lock_off_for_minutes_sets_deadline_and_starts_timer() {
	skip_on_busybox setsid
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	out=$(gpg -y protect lock1 off 10)
	u=$(uci_get gpguard.protect.lock1_until)
	[ -n "$u" ] && [ "$u" -gt "$(date +%s)" ] || fail "no deadline: [$u]"
	grep -q "setsid .*gpguard protect timer" "$MOCK_LOG" || fail "timer not started"
	assert_contains "$out" "включится сам через 10 мин"
}

test_timer_switches_lock_back_on() {
	skip_on_busybox setsid
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	gpg -y protect lock1 off 10 >/dev/null
	uci set "gpguard.protect.lock1_until=$(($(date +%s) - 5))"
	gpg protect timer
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0 "lock 1 not back"
	assert_eq "$(uci_get gpguard.protect.lock1_until)" ""
	[ ! -f "$LOCK_TIMER_PID" ] || fail "pid file left"
}

test_lock_on_by_hand_cancels_timer() {
	skip_on_busybox setsid
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	gpg -y protect lock1 off 10 >/dev/null
	gpg -y protect lock1 on >/dev/null
	assert_eq "$(uci_get gpguard.protect.lock1_until)" ""
}

test_lock2_off_refused_with_legacy_firewall_user() {
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	echo 'iptables -A KS_FWD -j REJECT' >"$FIREWALL_USER"
	gpg -y protect lock2 off >/dev/null 2>&1 && fail "must refuse"
	assert_eq "$(uci_get gpguard.protect.lock2)" 1
}

test_lock2_off_refreshes_old_rules_file() {
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	# file from gpguard 0.6: KS_FWD always on
	grep -v 'gpguard.protect.lock2' "$KS_FILE" | sed '/^if \[/d; /^else/d; /^fi$/d' >"$KS_FILE.old"
	mv "$KS_FILE.old" "$KS_FILE"
	out=$(gpg check)
	assert_contains "$out" "от прежней версии gpguard"
	gpg -y protect lock2 off >/dev/null
	cmp -s "$REPO/files/firewall.killswitch" "$KS_FILE" || fail "old file not refreshed"
}

test_rules_file_removes_chain_when_lock2_off() {
	grep -q 'gpguard.protect.lock2' "$REPO/files/firewall.killswitch" || fail "no switch in the rules file"
	grep -q 'iptables -w 10 -X KS_FWD' "$REPO/files/firewall.killswitch" || fail "chain not removed when off"
}

test_summary_has_tunnel_locks_and_ping() {
	skip_on_busybox ip
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	echo 'round-trip min/avg/max = 40.1/41.6/45.0 ms' >"$MOCK_OUT/$(mock_key ping -c 3 -W 2 hub.example.org)"
	out=$(gpg summary --ping hub.example.org)
	assert_contains "$out" "protect=on"
	assert_contains "$out" "gp=up lock1=on lock2=on ping=42"
	out=$(gpg summary --ping 'x;reboot')
	assert_contains "$out" "ping=-"
}

# exit= / wan= : the IP and country the internet sees (Cloudflare trace)
trace_says() { # "" | mptun0 ; stdin = trace answer
	if [ -n "$1" ]; then
		cat >"$MOCK_OUT/$(mock_key curl -s -m 6 --interface "$1" https://1.1.1.1/cdn-cgi/trace)"
	else
		cat >"$MOCK_OUT/$(mock_key curl -s -m 6 https://1.1.1.1/cdn-cgi/trace)"
	fi
}

test_summary_client_exit_goes_through_the_tunnel() {
	skip_on_busybox ip
	seed_router
	echo secondary >"$MOCK_OUT/mptun_tools"
	echo '19: mptun0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
	printf 'fl=1\nip=146.158.16.144\nloc=BY\n' | trace_says
	printf 'fl=1\r\nip=149.3.7.185\r\nloc=GE\r\n' | trace_says mptun0
	out=$(gpg summary)
	assert_contains "$out" "exit=149.3.7.185/GE wan=146.158.16.144/BY"
}

test_summary_node_exit_is_its_own_wan() {
	skip_on_busybox ip
	seed_router
	echo primary >"$MOCK_OUT/mptun_tools"
	printf 'ip=149.3.100.125\nloc=GE\n' | trace_says
	out=$(gpg summary)
	assert_contains "$out" "exit=149.3.100.125/GE wan=149.3.100.125/GE"
	grep -q 'interface mptun0' "$MOCK_LOG" && fail "a node must not ask through mptun0"
	return 0
}

test_summary_exit_unknown_when_tunnel_down_or_bad_answer() {
	skip_on_busybox ip
	seed_router
	echo secondary >"$MOCK_OUT/mptun_tools"
	echo '19: mptun0: <POINTOPOINT,NOARP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
	printf 'ip=1.2.3.4;reboot\nloc=<b>\n' | trace_says
	out=$(gpg summary)
	assert_contains "$out" "exit=- wan=-"
	printf 'ip=1.2.3.4\n' | trace_says
	assert_contains "$(gpg summary)" "wan=1.2.3.4/?"
}

test_menu_shows_both_locks() {
	seed_router
	gpg -y protect lock1 on >/dev/null
	out=$(printf '1\n0\nq\n' | gpg)
	assert_contains "$out" "Замок 1 — нет пути LAN → WAN:       ✓ вкл"
	assert_contains "$out" "Замок 2 — KS_FWD, только в туннель: ✗ выкл"
	assert_contains "$out" "только замок 1"
}

test_timer_keeps_retrying_when_lock_cannot_come_back() {
	skip_on_busybox setsid
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	gpg -y protect lock1 off 10 >/dev/null
	echo primary >"$MOCK_OUT/mptun_tools" # lock_on refuses on a node
	past=$(($(date +%s) - 5))
	uci set "gpguard.protect.lock1_until=$past"
	# the timer keeps waiting for the next try: stop it after a few seconds
	LOCK_TIMER_STEP=0 timeout 3 $SHELL_UNDER_TEST "$REPO/gpguard" protect timer || true
	u=$(uci_get gpguard.protect.lock1_until)
	[ -n "$u" ] && [ "$u" -gt "$past" ] || fail "deadline dropped after a failed restore: [$u]"
}

test_lock_off_arms_timer_before_opening() {
	skip_on_busybox setsid
	seed_router
	gpg -y protect on >/dev/null
	ks_loaded
	gpg -y protect lock1 off 10 >/dev/null
	t_line=$(grep -n "uci set gpguard.protect.lock1_until" "$MOCK_LOG" | head -1 | cut -d: -f1)
	o_line=$(grep -n "uci set firewall.@forwarding\[0\].enabled=1" "$MOCK_LOG" | tail -1 | cut -d: -f1)
	[ -n "$t_line" ] && [ -n "$o_line" ] && [ "$t_line" -lt "$o_line" ] || fail "deadline written after the lock opened ($t_line / $o_line)"
}

test_link_add_keeps_running_tunnel_and_uses_free_slot() {
	printf '#!/bin/sh\necho "linkinit $*" >>"$MOCK_LOG"\n' >"$SB/fake-link.init"
	export LINK_INIT_SRC="$SB/fake-link.init"
	T=$(printf '\t')
	printf 'gpguard.link\tmodule\ngpguard.link.host\tvps.example.org\ngpguard.link.port\t22\ngpguard.link.user\trtunnel\ngpguard.link.rport\t2224\ngpguard.link.name\ttbilisi\ngpguard.link.enabled\t1\n' >>"$FAKE_UCI_DB"
	gpg -y link add 'GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223' >/dev/null
	assert_eq "$(uci_get gpguard.link.host)" vps.example.org "first server must stay"
	assert_eq "$(uci_get gpguard.link2.host)" hub.example.org
	assert_eq "$(uci_get gpguard.link2.rport)" 2223
	grep -qx "linkinit start" "$MOCK_LOG" || fail "new tunnel not started: $(grep linkinit "$MOCK_LOG")"
	grep -qx "linkinit restart" "$MOCK_LOG" && fail "running tunnels restarted"
	# both slots used: refuse a third server
	gpg -y link add 'GPX-OK v1 tbilisi third.example.org 22 rtunnel 2230' >/dev/null 2>&1 && fail "third server accepted"
	return 0
}

test_link_add_refuses_when_tunnels_switched_off() {
	printf 'gpguard.link\tmodule\ngpguard.link.host\tvps.example.org\ngpguard.link.port\t22\ngpguard.link.user\trtunnel\ngpguard.link.rport\t2224\ngpguard.link.enabled\t0\n' >>"$FAKE_UCI_DB"
	gpg -y link add 'GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223' >/dev/null 2>&1 && fail "switched-off tunnels woken up"
	assert_eq "$(uci_get gpguard.link2.host)" "" "nothing written"
}

# GL firmware: a VPN server coming up sets firewall.<iface>2wan.enabled=1 (vpn_server_func.sh).
gl_opens_wgserver2wan() {
	uci set firewall.wgserver2wan=forwarding
	uci set firewall.wgserver2wan.src=wgserver
	uci set firewall.wgserver2wan.dest=wan
	uci set firewall.wgserver2wan.enabled=1
}

test_lock1_on_installs_hotplug_hook() {
	seed_router
	gpg -y protect on >/dev/null
	cmp -s "$REPO/files/gpguard-lock1.hotplug" "$LOCK1_HOTPLUG" || fail "hotplug hook not installed"
	assert_file_has "$SYSUPGRADE_CONF" "$LOCK1_HOTPLUG"
}

test_lock1_off_removes_hotplug_hook() {
	seed_router
	gpg -y protect on >/dev/null
	gpg -y protect lock1 off >/dev/null
	[ ! -f "$LOCK1_HOTPLUG" ] || fail "hook left after lock 1 off"
	assert_file_lacks "$SYSUPGRADE_CONF" "$LOCK1_HOTPLUG"
}

test_enforce_closes_forwarding_opened_by_firmware() {
	seed_router
	gpg -y protect on >/dev/null
	gl_opens_wgserver2wan
	: >"$MOCK_LOG"
	gpg protect enforce
	assert_eq "$(uci_get firewall.wgserver2wan.enabled)" 0 "wgserver2wan must be closed again"
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0
	assert_contains "$(uci_get gpguard.protect.reopen)" "wgserver2wan" "lock 1 off must give it back"
	grep -q "firewall reload" "$MOCK_LOG" || fail "firewall not reloaded"
	case "$SHELL_UNDER_TEST" in *busybox*) ;; # busybox runs its own logger applet
	*) grep -q "logger .*wgserver2wan" "$MOCK_LOG" || fail "not logged" ;; esac
}

test_enforce_does_nothing_when_all_closed() {
	seed_router
	gpg -y protect on >/dev/null
	: >"$MOCK_LOG"
	gpg protect enforce
	! grep -q "firewall reload" "$MOCK_LOG" || fail "needless firewall reload"
}

test_enforce_keeps_lock1_open_when_switched_off() {
	seed_router
	gpg -y protect on >/dev/null
	gpg -y protect lock1 off >/dev/null
	gl_opens_wgserver2wan
	gpg protect enforce
	assert_eq "$(uci_get firewall.wgserver2wan.enabled)" 1 "lock 1 is off by the user"
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 1
}

test_enforce_respects_lock1_timer() {
	seed_router
	gpg -y protect on >/dev/null
	uci set "gpguard.protect.lock1_until=$(($(date +%s) + 600))"
	gl_opens_wgserver2wan
	gpg protect enforce
	assert_eq "$(uci_get firewall.wgserver2wan.enabled)" 1 "lock 1 is off for a while"
}

test_boot_recloses_lock1_and_installs_hook_on_older_setup() {
	seed_router
	gpg -y protect on >/dev/null
	rm -f "$LOCK1_HOTPLUG" # set up by gpguard < 0.7.4
	gl_opens_wgserver2wan
	gpg boot
	assert_eq "$(uci_get firewall.wgserver2wan.enabled)" 0
	[ -f "$LOCK1_HOTPLUG" ] || fail "hook not installed at boot"
}

test_boot_leaves_router_without_protection_alone() {
	seed_router
	gl_opens_wgserver2wan
	gpg boot
	assert_eq "$(uci_get firewall.wgserver2wan.enabled)" 1
	[ ! -f "$LOCK1_HOTPLUG" ] || fail "hook installed without protection"
}

test_hotplug_hook_runs_enforce_only_on_ifup() {
	skip_on_busybox sleep
	sed "s#/etc/gpguard/gpguard#$SB/fake-gpguard#g" "$REPO/files/gpguard-lock1.hotplug" >"$SB/hook"
	printf '#!/bin/sh\necho "enforce $*" >>"%s"\n' "$SB/enf" >"$SB/fake-gpguard"
	chmod +x "$SB/fake-gpguard"
	(ACTION=ifdown INTERFACE=wgserver; . "$SB/hook")
	(ACTION=ifup INTERFACE=wgserver; . "$SB/hook")
	i=0; while [ ! -s "$SB/enf" ] && [ $i -lt 50 ]; do i=$((i + 1)); /bin/sleep 0.1; done
	assert_eq "$(cat "$SB/enf" 2>/dev/null)" "enforce protect enforce"
}

# gpx 0.8.0-0.8.1 left lock 3 on routers: "gpx update" (old code) calls "protect refresh" (new code)
test_update_removes_what_lock3_left() {
	seed_router
	gpg -y protect lock2 on >/dev/null
	uci set gpguard.protect.lock3=1
	uci set gpguard.protect.lock3_until=5
	cp "$REPO/tests/mocks/generic" "$INITD/gpguard-direct"
	export LOCK3_STATE="$SB/direct.state"
	echo state=closed >"$LOCK3_STATE"
	echo 'iptables -N KS_DIR' >>"$KS_FILE"
	echo '-A KS_DIR -j REJECT' >"$MOCK_OUT/iptables_-w_-S_KS_DIR"
	: >"$MOCK_LOG"
	gpg protect refresh >/dev/null || fail "refresh failed"
	assert_eq "$(uci_get gpguard.protect.lock3)" ""
	assert_eq "$(uci_get gpguard.protect.lock3_until)" ""
	assert_eq "$(uci_get gpguard.protect.lock2)" 1 "lock 2 setting"
	[ ! -e "$INITD/gpguard-direct" ] || fail "watcher init left"
	[ ! -e "$LOCK3_STATE" ] || fail "state file left"
	cmp -s "$REPO/files/firewall.killswitch" "$KS_FILE" || fail "rules file not refreshed"
	grep -q "gpguard-direct stop" "$MOCK_LOG" || fail "watcher not stopped"
	grep -q "iptables -w -X KS_DIR" "$MOCK_LOG" || fail "chain not removed"
	grep -q "KS_FWD" "$MOCK_LOG" && fail "lock 2 chain touched"
	return 0
}

test_update_adds_lock_waiting_to_the_rules_file() {
	seed_router
	gpg -y protect lock2 on >/dev/null
	grep -E '^ *ip6?tables|\|\| ip6?tables' "$KS_FILE" | grep -vE '^#' | grep -E 'ip6?tables -[^w]' && fail "a rule does not wait"
	sed 's/ -w 10//g; /^# -w: /d' "$REPO/files/firewall.killswitch" >"$KS_FILE" # as 0.9.3 wrote it
	assert_eq "$(md5sum <"$KS_FILE" | cut -d" " -f1)" fccd2f0caa1f86ee9dc80adbba7a9b93 "not the real 0.9.3 file"
	: >"$MOCK_LOG"
	gpg protect refresh >/dev/null || fail "refresh failed"
	cmp -s "$REPO/files/firewall.killswitch" "$KS_FILE" || fail "old file not replaced"
	[ -x "$KS_FILE" ] || fail "not executable"
	grep -q "firewall reload" "$MOCK_LOG" && fail "firewall reloaded by an update"
	return 0
}

test_cleanup_without_lock3_changes_nothing() {
	seed_router
	gpg -y protect lock2 on >/dev/null
	echo '# my own line' >>"$KS_FILE"
	cp "$KS_FILE" "$SB/before"
	: >"$MOCK_LOG"
	rm -f "$MOCK_OUT/iptables_-w_-S_KS_DIR"
	gpg protect refresh >/dev/null || fail "refresh failed"
	cmp -s "$SB/before" "$KS_FILE" || fail "rules file changed"
	assert_not_contains "$(gpg help)" "lock3"
}

test_summary_tunnel_ping_only_for_clients() {
	skip_on_busybox ping
	seed_router
	echo '19: mptun0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
	echo 'round-trip min/avg/max = 96.628/97.710/98.555 ms' >"$MOCK_OUT/$(mock_key ping -c 3 -W 2 -I mptun0 1.1.1.1)"
	echo secondary >"$MOCK_OUT/mptun_tools"
	assert_contains "$(gpg summary --ping hub.example.org)" "tping=98"
	assert_contains "$(gpg summary)" "tping=-"
	echo primary >"$MOCK_OUT/mptun_tools"
	assert_contains "$(gpg summary --ping hub.example.org)" "tping=-"
}

# ---- gpx diag: the report for the server ----
diag_seed() {
	seed_router
	echo secondary >"$MOCK_OUT/mptun_tools"
	uci set mptun.global.enable=1
	uci set mptun.global.dns=10.1.1.2
	echo 5000 >"$SB/uptime"; export PROC_UPTIME="$SB/uptime"
	echo '19: mptun0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
}
ping_says() { echo "5 packets transmitted, 5 packets received, $2% packet loss" >"$MOCK_OUT/$(mock_key ping -c 5 -W 2 $1)"; }
first() { gpg diag "$@" 2>/dev/null | head -1; }

test_diag_ensure_switches_both_locks_on() {
	diag_seed
	out=$(first --ensure)
	assert_contains "$out" "cause=lock_never"
	assert_contains "$out" "guard=on:1,"
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0
	cmp -s "$REPO/files/firewall.killswitch" "$KS_FILE" || fail "no rules file"
	printf -- '-A KS_FWD -j REJECT\n' >"$MOCK_OUT/iptables_-w_10_-S_KS_FWD"
	: >"$MOCK_LOG"
	assert_contains "$(first --ensure)" "guard=none"
	grep -q "firewall reload" "$MOCK_LOG" && fail "firewall reloaded without need"
	return 0
}

test_diag_without_ensure_changes_nothing() {
	diag_seed
	assert_contains "$(first)" "guard=-"
	[ ! -e "$KS_FILE" ] || fail "protection switched on"
}

test_diag_ensure_skips_nodes_and_routers_without_goodpass() {
	diag_seed
	echo primary >"$MOCK_OUT/mptun_tools"
	assert_contains "$(first --ensure)" "guard=skip"
	echo secondary >"$MOCK_OUT/mptun_tools"
	uci set mptun.global.enable=0
	assert_contains "$(first --ensure)" "guard=skip"
	[ ! -e "$KS_FILE" ] || fail "locks switched on"
}

test_diag_ensure_respects_the_timer() {
	diag_seed
	gpg -y protect on >/dev/null
	uci set gpguard.protect.lock2=0
	uci set gpguard.protect.lock2_until=$(($(date +%s) + 600))
	out=$(first --ensure)
	assert_contains "$out" "cause=lock_timer"
	assert_contains "$out" "guard=timer:2"
	assert_eq "$(uci_get gpguard.protect.lock2)" 0
}

test_diag_names_the_cause() {
	skip_on_busybox ping
	diag_seed
	printf -- '-A KS_FWD -j REJECT\n' >"$MOCK_OUT/iptables_-w_10_-S_KS_FWD"
	gpg -y protect on >/dev/null
	for h in 1.1.1.1 "-I mptun0 10.1.1.2" "-I mptun0 1.1.1.1"; do ping_says "$h" 0; done
	assert_contains "$(first)" "cause=passed "
	assert_contains "$(first --off 100)" "cause=line "
	assert_contains "$(first --off 9000)" "cause=reboot "
	ping_says "-I mptun0 1.1.1.1" 40
	assert_contains "$(first)" "cause=tunnel_loss "
	ping_says "-I mptun0 1.1.1.1" 100
	assert_contains "$(first)" "cause=node_noinet "
	ping_says "-I mptun0 10.1.1.2" 100
	assert_contains "$(first)" "cause=node_silent "
	ping_says 1.1.1.1 100
	assert_contains "$(first)" "cause=wan_down,node_silent "
	rm "$MOCK_OUT/ip_link_show_mptun0"
	ping_says 1.1.1.1 0
	assert_contains "$(first)" "cause=gp_off "
}
