# shellcheck shell=sh
# GoodPass role patch and SSH link.

seed_mptun() {
	printf '#!/bin/sh\ncase "$model" in\n  x3000|mt6000|be9300) echo primary ;;\n  *) echo secondary ;;\nesac\n' >"$MPTUN_TOOLS"
	cp "$MPTUN_TOOLS" "$MPTUN_ROM"
	echo mt3000 >"$HW_MODEL_FILE"
}

test_role_node_patches_with_backup() {
	seed_mptun
	gpg -y role node >/dev/null
	grep -q 'x3000|mt3000|mt6000|be9300' "$MPTUN_TOOLS" || fail "mt3000 not added"
	cmp -s "$MPTUN_TOOLS.bak" "$MPTUN_ROM" || fail "backup is not the original"
	gpg -y role node >/dev/null
	assert_eq "$(grep -o 'mt3000' "$MPTUN_TOOLS" | wc -l | tr -d ' ')" 1 "patched twice"
}

test_role_node_refuses_unknown_firmware() {
	seed_mptun
	printf '#!/bin/sh\necho secondary\n' >"$MPTUN_TOOLS"
	out=$(gpg -y role node 2>&1) && fail "must refuse when the list is not found"
	assert_contains "$out" "прошивка изменилась"
}

test_role_restore_returns_original() {
	seed_mptun
	gpg -y role node >/dev/null
	gpg -y role restore >/dev/null
	cmp -s "$MPTUN_TOOLS" "$MPTUN_ROM" || fail "not restored"
}

test_role_client_removes_model_from_list() {
	seed_mptun
	echo mt6000 >"$HW_MODEL_FILE"
	gpg -y role client >/dev/null
	grep -q 'x3000|be9300' "$MPTUN_TOOLS" || fail "mt6000 not removed"
}

test_link_setup_saves_config() {
	gpg -y link setup vps.example.org:2222 2223 >/dev/null
	assert_eq "$(uci_get gpguard.link.host)" vps.example.org
	assert_eq "$(uci_get gpguard.link.port)" 2222
	assert_eq "$(uci_get gpguard.link.rport)" 2223
	assert_eq "$(uci_get gpguard.link.user)" rtunnel
	grep -q "dropbearkey -t ed25519 -f $LINK_KEY" "$MOCK_LOG" || fail "key not generated"
}

test_link_setup_rejects_bad_port() {
	gpg -y link setup host:22x 2223 >/dev/null 2>&1 && fail "bad port accepted"
	gpg -y link setup host >/dev/null 2>&1 && fail "missing remote port accepted"
	return 0
}

test_link_on_requires_setup() {
	gpg -y link on >/dev/null 2>&1 && fail "link on without setup must fail"
	return 0
}

test_link_on_installs_service() {
	gpg -y link setup vps.example.org 2223 >/dev/null
	: >"$LINK_KEY"
	gpg -y link on >/dev/null
	cmp -s "$REPO/files/gpguard-link.init" "$INITD/gpguard-link" || fail "init script not installed"
	assert_eq "$(uci_get gpguard.link.enabled)" 1
}

test_link_authorize_validates_and_dedups() {
	gpg link authorize 'not a key' >/dev/null 2>&1 && fail "garbage accepted"
	gpg -y link authorize 'ssh-ed25519 AAAAC3Nz test@pc' >/dev/null
	gpg -y link authorize 'ssh-ed25519 AAAAC3Nz test@pc' >/dev/null
	assert_eq "$(grep -c . "$DROPBEAR_AUTH")" 1
}


test_link_status_finds_handmade_tunnel() {
	printf '#!/bin/sh\nssh -N -R 2223:localhost:22 rtunnel@203.0.113.5 &\nexit 0\n' >"$RC_LOCAL"
	out=$(gpg link status)
	assert_contains "$out" "обратный туннель прописан в: $RC_LOCAL"
}

test_role_refuses_unknown_model() {
	seed_mptun
	: >"$HW_MODEL_FILE"
	gpg -y role node >/dev/null 2>&1 && fail "must refuse unknown model"
	cmp -s "$MPTUN_TOOLS" "$MPTUN_ROM" || fail "file changed"
}

test_role_client_does_not_touch_similar_names() {
	printf 'case "$m" in\n  mt6000|t6000|be9300) echo primary ;;\nesac\n' >"$MPTUN_TOOLS"
	cp "$MPTUN_TOOLS" "$MPTUN_ROM"
	echo t6000 >"$HW_MODEL_FILE"
	gpg -y role client >/dev/null
	grep -q 'mt6000|be9300' "$MPTUN_TOOLS" || fail "wrong model removed: $(cat "$MPTUN_TOOLS")"
}

test_link_authorize_asks_without_yes() {
	out=$(echo n | gpg link authorize 'ssh-ed25519 AAAAC3Nz test@pc')
	assert_contains "$out" "Отменено"
	[ ! -s "$DROPBEAR_AUTH" ] || fail "key added without consent"
}

test_link_ssh_rejects_bad_port() {
	gpg -y link setup vps.example.org 2223 >/dev/null
	gpg link ssh 22a >/dev/null 2>&1 && fail "bad port accepted"
	return 0
}

test_link_key_prints_restricted_line() {
	gpg -y link setup vps.example.org 2224 >/dev/null
	: >"$LINK_KEY"
	echo 'ssh-ed25519 AAAAkey root@router' >"$MOCK_OUT/dropbearkey"
	out=$(gpg link key)
	assert_contains "$out" 'restrict,port-forwarding,permitlisten="2224",permitopen="127.0.0.1:*" ssh-ed25519 AAAAkey root@router'
}

# Runs start_service of the real init file with procd stubbed; prints the tunnel command.
link_init_command() {
	uci set gpguard.link.enabled=1
	uci set gpguard.link.host=vps.example.org
	uci set gpguard.link.rport=2228
	(
		procd_open_instance() { :; }
		procd_close_instance() { :; }
		procd_set_param() { [ "$1" = command ] && { shift; echo "$*"; }; return 0; }
		# shellcheck source=/dev/null
		. "$REPO/files/gpguard-link.init"
		start_service
	)
}

# dropbear lists option names only in "-o help", "-h" just mentions that command
test_link_init_exits_when_forward_is_refused() {
	echo "-o option     Set option in OpenSSH-like format ('-o help' to list options)" >"$MOCK_OUT/$(mock_key dbclient -h)"
	printf 'dbclient: Available options:\n\tBatchMode\n\tExitOnForwardFailure\n' >"$MOCK_OUT/$(mock_key dbclient -o help)"
	assert_contains "$(link_init_command)" "-o ExitOnForwardFailure=yes"
}

test_link_init_old_dropbear_without_option() {
	printf 'dbclient: Available options:\n\tBatchMode\n' >"$MOCK_OUT/$(mock_key dbclient -o help)"
	out=$(link_init_command)
	assert_contains "$out" "-R 2228:127.0.0.1:22"
	assert_not_contains "$out" "ExitOnForwardFailure"
}

# The init system starts the tunnel with the old file before "gpx boot" replaces it.
test_boot_restarts_tunnel_only_when_init_changed() {
	uci set gpguard.link.enabled=1
	cp "$REPO/tests/mocks/generic" "$SB/new.init"
	export LINK_INIT_SRC="$SB/new.init"
	printf '#!/bin/sh\n# old\n' >"$INITD/gpguard-link"
	chmod +x "$INITD/gpguard-link"
	gpg boot
	grep -q '^gpguard-link restart' "$MOCK_LOG" || fail "new init file not applied"
	: >"$MOCK_LOG"
	gpg boot
	grep -q '^gpguard-link restart' "$MOCK_LOG" && fail "working tunnel restarted without need"
	return 0
}
