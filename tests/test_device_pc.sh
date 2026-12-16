# shellcheck shell=sh
# Device type choice and the user-computer side.

KB2='AAAAC3NzaC1lZDI1NTE5AAAAIExampleKey0123456789abcdefABCDEF'

pc_mode_self() {
	rm -f "$GPX_DEVICE_FILE"
	echo pc >"$GPX_DEVICE_FILE"
	mkdir -p "$HOME/.config/gpx" "$HUB_DIR"
	printf 'HUB_MODE=self\nHUB_HOST=hub.example.org\nHUB_SSH_PORT=2222\n' >"$HOME/.config/gpx/pc.conf"
	printf 'HUB_HOST=hub.example.org\nHUB_SSH_PORT=2222\n' >"$HUB_DIR/hub.conf"
	# real gpx-hub from the repo, called as a command
	printf '#!/bin/sh\nexec %s "%s" "$@"\n' "$SHELL_UNDER_TEST" "$REPO/hub/gpx-hub" >"$SB/bin/gpx-hub-real"
	chmod +x "$SB/bin/gpx-hub-real"
	export HUB_LOCAL=gpx-hub-real
}

test_first_run_asks_and_remembers() {
	rm -f "$GPX_DEVICE_FILE"
	out=$(printf '2\nq\n' | gpg)
	assert_contains "$out" "что это за устройство?"
	assert_eq "$(cat "$GPX_DEVICE_FILE")" pc
	out=$(printf 'q\n' | gpg)
	assert_not_contains "$out" "что это за устройство?"
	assert_contains "$out" "компьютер пользователя"
}

test_first_run_suggests_router_on_openwrt() {
	rm -f "$GPX_DEVICE_FILE"
	: >"$OPENWRT_RELEASE"
	printf '\nq\n' | gpg >/dev/null
	assert_eq "$(cat "$GPX_DEVICE_FILE")" router
}

test_switch_device_from_menu() {
	out=$(printf '7\n3\nq\n' | gpg) # router menu -> 7 switch -> 3 server -> server menu -> q
	assert_eq "$(cat "$GPX_DEVICE_FILE")" server
	assert_contains "$out" "сервер-посредник"
}

test_device_cli() {
	gpg device pc >/dev/null
	assert_eq "$(cat "$GPX_DEVICE_FILE")" pc
	gpg device toaster >/dev/null 2>&1 && fail "bad type accepted"
	assert_contains "$(gpg device)" "компьютер пользователя"
}

test_pc_lists_hub_and_direct_hosts() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'Host router\n    HostName 192.168.8.1\nHost router2\n    Port 2223\nHost *\n    ServerAliveInterval 30\n' >"$HOME/.ssh/config"
	out=$(gpg routers)
	assert_contains "$out" "tbilisi"
	assert_contains "$out" "✗ offline"
	assert_contains "$out" "Напрямую (из ~/.ssh/config):"
	assert_contains "$out" "router2"
	assert_not_contains "$out" "Host *"
}

test_pc_connect_self_mode_uses_local_port() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	gpg connect tbilisi
	grep -q "^ssh -o HostKeyAlias=gpx-tbilisi -p 2223 root@127.0.0.1" "$MOCK_LOG" || fail "wrong ssh: $(grep ^ssh "$MOCK_LOG")"
}

test_pc_connect_vps_mode_uses_jump() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'HUB_MODE=vps\nHUB_HOST=vps.example.org\nHUB_SSH_PORT=22\nHUB_ADMIN=me\n' >"$HOME/.config/gpx/pc.conf"
	printf 'tbilisi\t2223\tonline\n' >"$MOCK_OUT/$(mock_key ssh -o ConnectTimeout=10 -p 22 me@vps.example.org gpx-hub list --raw)"
	gpg connect tbilisi
	grep -q "^ssh -J me@vps.example.org:22 -o HostKeyAlias=gpx-tbilisi -p 2223 root@127.0.0.1" "$MOCK_LOG" || fail "no jump: $(grep ^ssh "$MOCK_LOG")"
}

test_pc_connect_direct_host() {
	pc_mode_self
	printf 'Host router\n    HostName 192.168.8.1\n' >"$HOME/.ssh/config"
	gpg connect router
	grep -qx "ssh router" "$MOCK_LOG" || fail "direct ssh not used"
	gpg connect nosuch >/dev/null 2>&1 && fail "unknown name accepted"
	return 0
}

test_pc_sshconfig_block_is_replaced_not_duplicated() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'Host router\n    HostName 192.168.8.1\n' >"$HOME/.ssh/config"
	printf '7\n\nq\n' | gpg >/dev/null
	printf '7\n\nq\n' | gpg >/dev/null
	assert_eq "$(grep -c '^Host gpx-tbilisi' "$HOME/.ssh/config")" 1 "block duplicated"
	grep -q '^Host router$' "$HOME/.ssh/config" || fail "user entries lost"
	grep -q 'Port 2223' "$HOME/.ssh/config" || fail "port missing"
}

test_pc_add_router_rejects_garbage() {
	pc_mode_self
	out=$(printf '6\nhello; rm -rf /\n\nq\n' | gpg 2>&1)
	assert_contains "$out" "это не строка GPX-JOIN"
	out=$(printf '6\nGPX-JOIN v1 x ssh-ed25519 A$(reboot)\n\nq\n' | gpg 2>&1)
	assert_contains "$out" "лишние символы"
}

test_pc_check_reports_hub_port() {
	pc_mode_self
	echo 1 >"$MOCK_OUT/nc.rc"
	out=$(gpg net-check)
	assert_contains "$out" "FAIL  порт SSH hub.example.org:2222 недоступен"
}
