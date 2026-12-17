# shellcheck shell=sh
# Two locks switched on/off one by one, the timer that brings a lock back, gpx summary.
# seed_router comes from test_protect.sh

ks_loaded() { # lock 2 really loaded (what lock2_state reads)
	printf -- '-N KS_FWD\n-A KS_FWD -o mptun0 -j RETURN\n-A KS_FWD -j REJECT\n' >"$MOCK_OUT/iptables_-S_KS_FWD"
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
	grep -q 'iptables -X KS_FWD' "$REPO/files/firewall.killswitch" || fail "chain not removed when off"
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
