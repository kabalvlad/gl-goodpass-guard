# shellcheck shell=sh
# Kill switch: on/off, node refusal, status of an existing setup.

seed_router() {
	T=$(printf '\t')
	cat >"$FAKE_UCI_DB" <<EOF
firewall.@forwarding[0]${T}forwarding
firewall.@forwarding[0].src${T}lan
firewall.@forwarding[0].dest${T}wan
firewall.@forwarding[1]${T}forwarding
firewall.@forwarding[1].src${T}guest
firewall.@forwarding[1].dest${T}wan
firewall.@forwarding[2]${T}forwarding
firewall.@forwarding[2].src${T}lan
firewall.@forwarding[2].dest${T}mptun
network.wan${T}interface
network.wan6${T}interface
dhcp.lan${T}dhcp
upnpd.config${T}upnpd
EOF
	echo secondary >"$MOCK_OUT/mptun_tools"
	echo '19: mptun0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420' >"$MOCK_OUT/ip_link_show_mptun0"
}

test_protect_on_closes_lock1_ipv6_upnp_and_installs_script() {
	seed_router
	gpg -y protect on >/dev/null
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 0
	assert_eq "$(uci_get 'firewall.@forwarding[1].enabled')" 0
	assert_eq "$(uci_get 'firewall.@forwarding[2].enabled')" "" "lan->mptun must stay untouched"
	assert_eq "$(uci_get network.wan.ipv6)" 0
	assert_eq "$(uci_get network.wan6.disabled)" 1
	assert_eq "$(uci_get dhcp.lan.ra)" disabled
	assert_eq "$(uci_get upnpd.config.enabled)" 0
	cmp -s "$REPO/files/firewall.killswitch" "$KS_FILE" || fail "killswitch script not installed"
	assert_eq "$(uci_get firewall.killswitch.path)" "$KS_FILE"
	assert_eq "$(uci_get firewall.killswitch.reload)" 1
	assert_file_has "$SYSUPGRADE_CONF" "$KS_FILE"
	grep -q "firewall reload" "$MOCK_LOG" || fail "firewall not reloaded"
}

test_protect_on_refuses_on_node_without_force() {
	seed_router
	echo primary >"$MOCK_OUT/mptun_tools"
	gpg -y protect on >/dev/null 2>&1 && fail "must refuse on a node"
	[ ! -f "$KS_FILE" ] || fail "script installed on a node"
	gpg -y --force protect on >/dev/null || fail "--force must allow it"
}

test_protect_on_backs_up_a_custom_script() {
	seed_router
	echo '# my own rules' >"$KS_FILE"
	gpg -y protect on >/dev/null
	ls "$KS_FILE".gpg-* >/dev/null 2>&1 || fail "custom script not backed up"
}

test_protect_off_reopens_and_removes() {
	seed_router
	gpg -y protect on >/dev/null
	gpg -y protect off >/dev/null
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 1
	assert_eq "$(uci_get firewall.killswitch.path)" ""
	[ ! -f "$KS_FILE" ] || fail "script still present"
	assert_file_lacks "$SYSUPGRADE_CONF" "$KS_FILE"
}

test_protect_dry_run_changes_nothing() {
	seed_router
	before=$(cat "$FAKE_UCI_DB")
	out=$(gpg -n protect on)
	assert_eq "$(cat "$FAKE_UCI_DB")" "$before" "uci changed in dry-run"
	[ ! -f "$KS_FILE" ] || fail "file written in dry-run"
	assert_contains "$out" "DRY   uci set firewall.@forwarding[0].enabled=0"
}

test_status_recognises_existing_setup() {
	skip_on_busybox ip
	seed_router
	gpg -y protect on >/dev/null
	printf -- '-N KS_FWD\n-A KS_FWD -o mptun0 -j RETURN\n-A KS_FWD -j REJECT\n' >"$MOCK_OUT/iptables_-w_10_-S_KS_FWD"
	printf -- '-A FORWARD -i br-+ -j KS_FWD\n-A FORWARD -i wgserver -j KS_FWD\n' >"$MOCK_OUT/iptables_-w_10_-S_FORWARD"
	for i in 1 2 3 4; do echo "-A PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 1553"; done >"$MOCK_OUT/iptables_-w_10_-t_nat_-S_PREROUTING"
	echo '-A FORWARD -i br-+ -j REJECT' >"$MOCK_OUT/ip6tables_-w_10_-S_FORWARD"
	echo 1 >"$MOCK_OUT/pgrep.rc"
	out=$(gpg check) || fail "check must pass: $out"
	assert_not_contains "$out" "FAIL"
	assert_contains "$out" "совпадает с версией gpguard"
}

test_check_fails_when_rules_missing() {
	seed_router
	out=$(gpg check) && fail "check must fail without rules"
	assert_contains "$out" "FAIL  замок 2: KS_FWD НЕ загружен"
	assert_contains "$out" "FAIL  замок 1: @forwarding[0] ->wan ВКЛЮЧЁН"
}

test_lock1_finds_named_forwarding() {
	seed_router
	T=$(printf '\t')
	printf 'firewall.lan_wan\tforwarding\nfirewall.lan_wan.dest\twan\n' >>"$FAKE_UCI_DB"
	gpg -y protect on >/dev/null
	assert_eq "$(uci_get firewall.lan_wan.enabled)" 0 "named forwarding must be closed"
}

test_protect_off_reopens_only_what_was_open() {
	seed_router
	uci set 'firewall.@forwarding[1].enabled=0' # guest->wan was already closed by the user
	gpg -y protect on >/dev/null
	gpg -y protect off >/dev/null
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 1
	assert_eq "$(uci_get 'firewall.@forwarding[1].enabled')" 0 "user's closed forwarding re-opened"
}

test_protect_on_twice_keeps_original_open_list() {
	seed_router
	gpg -y protect on >/dev/null
	gpg -y protect on >/dev/null
	gpg -y protect off >/dev/null
	assert_eq "$(uci_get 'firewall.@forwarding[0].enabled')" 1
}
