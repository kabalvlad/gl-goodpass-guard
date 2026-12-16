# shellcheck shell=sh
# Router <-> gpx-hub join flow, and the interactive menu.

KEY_B64='AAAAC3NzaC1lZDI1NTE5AAAAIExampleKey0123456789abcdefABCDEF'

test_join_request_prints_one_line() {
	: >"$LINK_KEY"
	echo "ssh-ed25519 $KEY_B64 root@GL-MT3000" >"$MOCK_OUT/dropbearkey"
	out=$(gpg link request tbilisi hub.example.org:2222)
	assert_contains "$out" "GPX-JOIN v1 tbilisi ssh-ed25519 $KEY_B64"
	assert_eq "$(uci_get gpguard.link.name)" tbilisi
	assert_eq "$(uci_get gpguard.link.host)" "" "step 1 must not store a server"
}

test_step1_clears_wrong_address_and_menu_waits_for_step2() {
	: >"$LINK_KEY"
	uci set gpguard.link=module
	uci set gpguard.link.host=2223 # a port typed as the address by an older gpx
	uci set gpguard.link.port=22
	gpg link request tbc >/dev/null
	assert_eq "$(uci_get gpguard.link.host)" ""
	out=$(printf '4\n3\n\n0\nq\n' | gpg 2>&1)
	assert_contains "$out" "ждёт шаг 2 (tbc)"
	assert_contains "$out" "sudo gpx-hub show tbc"
	gpg -y link answer 'GPX-OK v1 tbl hub.example.org 22 rtunnel 2223' >/dev/null 2>&1
	assert_eq "$(uci_get gpguard.link.host)" hub.example.org
	assert_eq "$(uci_get gpguard.link.name)" tbl
}

test_step1_menu_asks_only_the_name() {
	: >"$LINK_KEY"
	echo "ssh-ed25519 $KEY_B64 root@GL-MT3000" >"$MOCK_OUT/dropbearkey"
	out=$(printf '4\n1\ntbilisi\n\n0\nq\n' | gpg 2>&1)
	assert_contains "$out" "GPX-JOIN v1 tbilisi ssh-ed25519 $KEY_B64"
	assert_not_contains "$out" "Адрес сервера"
}

test_join_request_rejects_bad_name() {
	gpg link request 'Bad Name' hub >/dev/null 2>&1 && fail "bad name accepted"
	gpg link request '-x' hub >/dev/null 2>&1 && fail "leading dash accepted"
	return 0
}

test_join_answer_configures_and_starts() {
	: >"$LINK_KEY"
	gpg -y link answer 'GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2224' >/dev/null
	assert_eq "$(uci_get gpguard.link.rport)" 2224
	assert_eq "$(uci_get gpguard.link.user)" rtunnel
	assert_eq "$(uci_get gpguard.link.enabled)" 1
	cmp -s "$REPO/files/gpguard-link.init" "$INITD/gpguard-link" || fail "service not installed"
}

test_join_answer_rejects_garbage() {
	gpg -y link answer 'hello world' >/dev/null 2>&1 && fail "garbage accepted"
	gpg -y link answer 'GPX-OK v1 x h 22x rtunnel 2224' >/dev/null 2>&1 && fail "bad port accepted"
	gpg -y link answer 'GPX-OK v1 x h 22 rtunnel 2224;reboot' >/dev/null 2>&1 && fail "injection accepted"
	assert_eq "$(uci_get gpguard.link.host)" ""
}

test_full_join_flow_with_hub() {
	printf 'HUB_HOST=hub.example.org\nHUB_SSH_PORT=2222\n' >"$SB/hub.conf.in"
	mkdir -p "$HUB_DIR" && cp "$SB/hub.conf.in" "$HUB_DIR/hub.conf"
	: >"$LINK_KEY"
	echo "ssh-ed25519 $KEY_B64 root@GL" >"$MOCK_OUT/dropbearkey"
	req=$(gpg link request tbilisi hub.example.org:2222 | grep '^GPX-JOIN')
	ans=$(hub add "$req" | grep '^GPX-OK')
	assert_eq "$ans" "GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223"
	gpg -y link answer "$ans" >/dev/null
	assert_eq "$(uci_get gpguard.link.rport)" 2223
}

test_menu_shows_states_and_quits() {
	out=$(printf 'q\n' | gpg)
	assert_contains "$out" "1) Защита (kill switch)"
	assert_contains "$out" "✗ выключена"
	assert_contains "$out" "✗ обновления разрешены"
	assert_contains "$out" "4) SSH-доступ через сервер    не настроен"
}

test_menu_noupdate_on_via_items() {
	out=$(printf '2\n2\n\n0\nq\n' | gpg)
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "/fw.gl-inet.com/ /dl.gl-inet.com/"
	assert_contains "$out" "✓ обновления запрещены"
}

test_menu_survives_failing_action() {
	# role node with unknown model -> die inside the item; menu must keep running
	out=$(printf '3\n2\n\n0\nq\n' | gpg 2>&1)
	assert_contains "$out" "не удалось определить модель"
	assert_contains "$out" "4) Вернуть заводской mptun_tools"
}

test_menu_eof_exits_cleanly() {
	printf '1\n' | gpg >/dev/null 2>&1 || fail "menu must exit 0 on end of input"
}

test_join_answer_two_servers() {
	: >"$LINK_KEY"
	gpg -y link answer 'GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223 GPX-OK v1 tbilisi vps.example.org 22 rtunnel 2301' >/dev/null
	assert_eq "$(uci_get gpguard.link.host)" hub.example.org
	assert_eq "$(uci_get gpguard.link.rport)" 2223
	assert_eq "$(uci_get gpguard.link2.host)" vps.example.org
	assert_eq "$(uci_get gpguard.link2.port)" 22
	assert_eq "$(uci_get gpguard.link2.rport)" 2301
}

test_join_answer_adds_second_server_later() {
	: >"$LINK_KEY"
	gpg -y link answer 'GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223' >/dev/null
	gpg -y link answer 'GPX-OK v1 tbilisi vps.example.org 22 rtunnel 2301' >/dev/null
	assert_eq "$(uci_get gpguard.link.host)" hub.example.org
	assert_eq "$(uci_get gpguard.link2.host)" vps.example.org
	# same server again only updates its own slot
	gpg -y link answer 'GPX-OK v1 tbilisi vps.example.org 22 rtunnel 2305' >/dev/null
	assert_eq "$(uci_get gpguard.link2.rport)" 2305
	assert_eq "$(uci_get gpguard.link.rport)" 2223
}

test_join_answer_rejects_three_or_bad_host() {
	gpg -y link answer 'GPX-OK v1 a h1 22 rtunnel 1 GPX-OK v1 a h2 22 rtunnel 2 GPX-OK v1 a h3 22 rtunnel 3' >/dev/null 2>&1 && fail "three accepted"
	gpg -y link answer 'GPX-OK v1 a h;x 22 rtunnel 1' >/dev/null 2>&1 && fail "bad host accepted"
	return 0
}

test_link_init_runs_one_instance_per_server() {
	grep -q 'for sec in link link2' "$REPO/files/gpguard-link.init" || fail "no loop over servers"
	grep -q 'procd_open_instance "$sec"' "$REPO/files/gpguard-link.init" || fail "instances not named"
}
