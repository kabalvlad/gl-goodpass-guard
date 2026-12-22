# shellcheck shell=sh
# Lock 3: clients only while the GoodPass tunnel runs directly to the node.
# seed_router comes from test_protect.sh, trace_says from test_lock.sh

direct_seed() {
	skip_on_busybox ip
	seed_router
	echo secondary >"$MOCK_OUT/mptun_tools"
	echo '19: mptun0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
	export CONNTRACK_FILE="$SB/conntrack" MPNET_JSON="$SB/mpnet.json" DIRECT_STATE="$SB/direct.state"
	export DIRECT_INIT_SRC="$REPO/tests/mocks/generic" # the real init needs /etc/rc.common
	echo '{"peers":[{"endPoint":"193.108.119.147:5605","x":1}]}' >"$MPNET_JSON"
	uci set mptun.global.dns=10.6.217.2
	gpg -y protect lock3 on >/dev/null
}

# conntrack with the GoodPass server flow and (optional) a direct flow from NODE with IN packets
ct_says() { # NODE IN [SERVER-PACKETS]
	{
		printf 'ipv4     2 udp      17 157 src=192.168.1.222 dst=193.108.119.147 sport=57641 dport=5605 packets=%s bytes=1 src=193.108.119.147 dst=192.168.1.222 sport=5605 dport=57641 packets=10 bytes=1 mark=0 zone=0 use=2\n' "${3:-100}"
		[ "$1" = - ] || printf 'ipv4     2 udp      17 180 src=%s dst=192.168.1.222 sport=60529 dport=57641 packets=%s bytes=9 src=192.168.1.222 dst=%s sport=57641 dport=60529 packets=7 bytes=9 [ASSURED] mark=0 zone=0 use=2\n' "$1" "$2" "$1"
		printf 'ipv4     2 udp      17 20 src=192.168.1.222 dst=8.8.8.8 sport=5555 dport=53 packets=999999 bytes=60 src=8.8.8.8 dst=192.168.1.222 sport=53 dport=5555 packets=999999 bytes=90 mark=0 zone=0 use=2\n'
	} >"$CONNTRACK_FILE"
}

d_state() { sed -n "s/^$1=//p" "$DIRECT_STATE"; }

test_lock3_on_installs_watcher_and_starts_closed() {
	direct_seed
	assert_eq "$(uci_get gpguard.protect.lock3)" 1
	cmp -s "$DIRECT_INIT_SRC" "$INITD/gpguard-direct" || fail "watcher init not installed"
	grep -q "gpguard-direct enable" "$MOCK_LOG" || fail "watcher not enabled"
	grep -q "KS_DIR" "$KS_FILE" || fail "rules file has no lock 3"
	assert_contains "$(gpg summary)" "lock3=closed"
}

test_lock3_opens_only_after_the_direct_flow_moves_and_exit_matches() {
	direct_seed
	printf 'ip=149.3.7.185\nloc=GE\n' | trace_says mptun0
	ct_says 149.3.7.185 1000
	assert_contains "$(gpg protect direct)" "ЗАКРЫТ"
	assert_eq "$(d_state reason)" new "first sight only records the flow"
	grep -q "ping -c 2 -W 2 -I mptun0 10.6.217.2" "$MOCK_LOG" || fail "no probe through the tunnel"
	ct_says 149.3.7.185 1050
	out=$(gpg protect direct)
	assert_contains "$out" "открыт — туннель напрямую к ноде 149.3.7.185 (выход 149.3.7.185 GE)"
	grep -q "iptables -w -F KS_DIR" "$MOCK_LOG" || fail "chain not opened"
	assert_contains "$(gpg summary)" "lock3=open"
}

test_lock3_closes_when_traffic_goes_through_goodpass_servers() {
	direct_seed
	printf 'ip=149.3.7.185\nloc=GE\n' | trace_says mptun0
	ct_says 149.3.7.185 1000; gpg protect direct >/dev/null
	ct_says 149.3.7.185 1050; gpg protect direct >/dev/null
	assert_eq "$(d_state state)" open
	# the direct flow is still in conntrack but silent, the server flow grows: relayed
	ct_says 149.3.7.185 1050 5000
	: >"$MOCK_LOG"
	assert_contains "$(gpg protect direct)" "замолчал"
	assert_eq "$(d_state state)" closed
	grep -q "iptables -w -A KS_DIR -j REJECT" "$MOCK_LOG" || fail "clients not cut"
	grep -q "logger -t gpguard lock 3: closed (stale)" "$MOCK_LOG" || fail "not logged"
	# no direct flow at all
	ct_says - 0 9000
	assert_contains "$(gpg protect direct)" "нет прямого потока"
}

test_lock3_back_at_once_after_a_flow_was_not_seen() {
	direct_seed
	printf 'ip=149.3.7.185\nloc=GE\n' | trace_says mptun0
	ct_says 149.3.7.185 1000; gpg protect direct >/dev/null
	ct_says 149.3.7.185 1050; gpg protect direct >/dev/null
	ct_says - 0
	gpg protect direct >/dev/null
	assert_eq "$(d_state state)" closed
	assert_eq "$(grep -c 'sleep 1' "$MOCK_LOG")" 2 "a missing flow is read 3 times"
	assert_eq "$(d_state peer)" 149.3.7.185 "the last node is kept"
	ct_says 149.3.7.185 1100
	gpg protect direct >/dev/null
	assert_eq "$(d_state state)" open "no extra round after the flow is back"
}

test_lock3_stays_closed_when_exit_is_not_the_node() {
	direct_seed
	printf 'ip=37.232.79.118\nloc=GE\n' | trace_says mptun0
	ct_says 149.3.7.185 1000; gpg protect direct >/dev/null
	ct_says 149.3.7.185 1050
	assert_contains "$(gpg protect direct)" "выходной IP не совпадает"
	assert_eq "$(d_state state)" closed
}

test_lock3_closed_when_tunnel_down_and_new_node_is_rechecked() {
	direct_seed
	printf 'ip=149.3.7.185\nloc=GE\n' | trace_says mptun0
	ct_says 149.3.7.185 1000; gpg protect direct >/dev/null
	ct_says 149.3.7.185 1050; gpg protect direct >/dev/null
	ct_says 149.3.100.125 10 # another node: closed until checked again
	assert_contains "$(gpg protect direct)" "новый поток"
	echo '19: mptun0: <POINTOPOINT,NOARP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
	assert_contains "$(gpg protect direct)" "туннель GoodPass не поднят"
}

test_lock3_unknown_exit_keeps_a_working_direct_path() {
	direct_seed
	printf 'ip=149.3.7.185\nloc=GE\n' | trace_says mptun0
	ct_says 149.3.7.185 1000; gpg protect direct >/dev/null
	ct_says 149.3.7.185 1050; gpg protect direct >/dev/null
	: | trace_says mptun0 # the check service does not answer
	sed -i 's/^checked=.*/checked=0/' "$DIRECT_STATE"
	ct_says 149.3.7.185 1100
	gpg protect direct >/dev/null
	assert_eq "$(d_state state)" open
}

test_lock3_off_removes_watcher_and_keeps_other_locks() {
	direct_seed
	gpg -y protect on >/dev/null
	out=$(gpg -y protect lock3 off)
	assert_contains "$out" "Замки 1 и 2 это не трогает"
	assert_eq "$(uci_get gpguard.protect.lock3)" 0
	[ ! -f "$INITD/gpguard-direct" ] || fail "watcher left"
	[ -f "$KS_FILE" ] || fail "rules file removed while locks 1 and 2 are on"
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0
	assert_contains "$(gpg summary)" "lock3=off"
}

test_lock3_refused_on_a_node() {
	skip_on_busybox ip
	seed_router
	echo primary >"$MOCK_OUT/mptun_tools"
	gpg -y protect lock3 on >/dev/null 2>&1 && fail "lock 3 must be refused on a node"
	assert_eq "$(uci_get gpguard.protect.lock3)" ""
}

test_lock3_watcher_leaves_firewall_alone_when_already_right() {
	direct_seed
	printf -- '-P FORWARD DROP\n-N KS_DIR\n-A FORWARD -i wgserver -j KS_DIR\n-A FORWARD -i br-+ -j KS_DIR\n-A KS_DIR -o br-+ -j RETURN\n-A KS_DIR -o wgserver -j RETURN\n-A KS_DIR -j REJECT\n' \
		>"$MOCK_OUT/$(mock_key iptables -w -S)"
	ct_says - 0
	: >"$MOCK_LOG"
	gpg protect direct >/dev/null
	grep -q "iptables -w -[FAI]" "$MOCK_LOG" && fail "closed chain rewritten: $(grep iptables "$MOCK_LOG")"
	return 0
}

test_rules_file_lock3_closed_unless_watcher_says_open() {
	grep -q "grep -qx 'state=open' /var/run/gpx-direct.state" "$REPO/files/firewall.killswitch" || fail "no state check"
	grep -q 'gpguard.protect.lock3' "$REPO/files/firewall.killswitch" || fail "no switch"
	grep -q 'protect watch' "$REPO/files/gpguard-direct.init" || fail "init does not run the watcher"
}
