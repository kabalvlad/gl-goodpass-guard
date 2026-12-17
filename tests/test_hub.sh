# shellcheck shell=sh
# gpx-hub server side.

hub_seed() {
	mkdir -p "$HUB_DIR"
	printf 'HUB_HOST=hub.example.org\nHUB_SSH_PORT=22\n' >"$HUB_DIR/hub.conf"
}

KB='AAAAC3NzaC1lZDI1NTE5AAAAIExampleKey0123456789abcdefABCDEF'

test_hub_init_writes_sshd_config() {
	printf '# main\nPort 22\n' >"$HUB_SSHD_MAIN"
	printf 'hub.example.org\n2222\n' | hub init >/dev/null
	grep -q '^Include ' "$HUB_SSHD_MAIN" || fail "Include not added"
	grep -q 'Match User rtunnel' "$HUB_SSHD_D/40-gpx-hub.conf" || fail "match block missing"
	grep -q 'PermitListen any' "$HUB_SSHD_D/40-gpx-hub.conf" || fail "PermitListen any missing"
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_SSH_PORT=2222"
}

test_hub_init_rolls_back_bad_sshd() {
	printf 'Port 22\n' >"$HUB_SSHD_MAIN"
	echo 1 >"$MOCK_OUT/sshd.rc"
	printf 'h\n22\n' | hub init >/dev/null 2>&1 && fail "must fail when sshd -t fails"
	[ ! -f "$HUB_SSHD_D/40-gpx-hub.conf" ] || fail "bad config left in place"
}

test_hub_add_assigns_ports_and_restricts_key() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB}X" >/dev/null
	grep -qxF "restrict,port-forwarding,permitlisten=\"2223\",permitopen=\"127.0.0.1:*\" ssh-ed25519 $KB gpx:tbilisi" "$HUB_KEYS" || fail "key line wrong: $(cat "$HUB_KEYS")"
	grep -q 'permitlisten="2224".*gpx:minsk$' "$HUB_KEYS" || fail "second port wrong"
}

test_hub_add_skips_busy_port() {
	hub_seed
	echo 'LISTEN 0 128 127.0.0.1:2223 0.0.0.0:*' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	out=$(hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB")
	assert_contains "$out" "GPX-OK v1 tbilisi hub.example.org 22 rtunnel 2224"
}

test_hub_add_rejects_duplicates_and_garbage() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 ${KB}Y" >/dev/null 2>&1 && fail "duplicate name"
	hub add "GPX-JOIN v1 other ssh-ed25519 $KB" >/dev/null 2>&1 && fail "duplicate key"
	hub add "GPX-JOIN v1 x ssh-ed25519 AAA\"\$(reboot)" >/dev/null 2>&1 && fail "injection in key"
	hub add "hello" >/dev/null 2>&1 && fail "garbage"
	assert_eq "$(grep -c . "$HUB_KEYS")" 1
}

test_hub_list_shows_online_offline_and_manual_keys() {
	hub_seed
	echo 'ssh-ed25519 AAAAold root@GL-MT3000' >"$HUB_KEYS"
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB}X" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	out=$(hub list)
	assert_contains "$out" "tbilisi"
	assert_contains "$out" "✓ online"
	assert_contains "$out" "✗ offline"
	assert_contains "$out" "ключей без имени (настроены вручную): 1"
}

test_hub_import_and_remove() {
	hub_seed
	hub import router2 2223 >/dev/null
	assert_contains "$(hub list)" "router2"
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub remove tbilisi >/dev/null
	grep -q 'gpx:tbilisi' "$HUB_KEYS" && fail "key not removed"
	assert_not_contains "$(hub list)" "tbilisi"
}

test_hub_sshconfig_has_proxyjump() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	out=$(hub sshconfig)
	assert_contains "$out" "Host gpx-tbilisi"
	assert_contains "$out" "ProxyJump gpx-hub"
	assert_contains "$out" "HostKeyAlias gpx-tbilisi"
}

test_hub_init_rejects_unsafe_host() {
	printf 'Port 22\n' >"$HUB_SSHD_MAIN"
	printf 'x;reboot\n22\n' | hub init >/dev/null 2>&1 && fail "unsafe host accepted"
	[ ! -f "$HUB_DIR/hub.conf" ] || ! grep -q reboot "$HUB_DIR/hub.conf" || fail "unsafe host saved"
}

test_hub_shows_unnamed_live_tunnel() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	printf 'LISTEN 0 128 127.0.0.1:2223 0.0.0.0:*\nLISTEN 0 128 127.0.0.1:2230 0.0.0.0:*\nLISTEN 0 128 0.0.0.0:2240 0.0.0.0:*\nLISTEN 0 128 127.0.0.1:22 0.0.0.0:*\n' >"$MOCK_OUT/$(mock_key ss -Hltn)"
	out=$(hub list --raw)
	assert_contains "$out" "port-2230	2230	online"
	assert_not_contains "$out" "port-2223" "registered port shown as unnamed"
	assert_not_contains "$out" "port-2240" "public listener is not a tunnel"
	assert_not_contains "$out" "port-22	"
	hub import router2 2230 >/dev/null
	assert_not_contains "$(hub list --raw)" "port-2230"
}

test_hub_show_repeats_answer() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	assert_contains "$(hub show tbilisi)" "GPX-OK v1 tbilisi hub.example.org 22 rtunnel 2223"
	hub show nobody >/dev/null 2>&1 && fail "unknown router shown"
	return 0
}

test_hub_init_enables_sshd_autostart() {
	echo disabled >"$MOCK_OUT/$(mock_key systemctl is-enabled ssh.socket)"
	echo disabled >"$MOCK_OUT/$(mock_key systemctl is-enabled ssh.service)"
	echo disabled >"$MOCK_OUT/$(mock_key systemctl is-enabled sshd.service)"
	out=$(printf 'hub.example.org\n22\n' | hub init 2>&1)
	grep -q '^systemctl enable ssh.service' "$MOCK_LOG" || fail "sshd autostart not enabled"
	assert_contains "$out" "теперь включён"
}

test_hub_init_keeps_socket_activation() {
	echo enabled >"$MOCK_OUT/$(mock_key systemctl is-enabled ssh.socket)"
	out=$(printf 'hub.example.org\n22\n' | hub init 2>&1)
	assert_contains "$out" "включён (ssh.socket)"
	grep -q '^systemctl enable' "$MOCK_LOG" && fail "touched socket-activated sshd"
	return 0
}

test_hub_init_refuses_router_port_as_ssh_port() {
	printf 'Port 22\n' >"$HUB_SSHD_MAIN"
	out=$(printf 'hub.example.org\n2223\n' | hub init 2>&1) && fail "2223 accepted as SSH port"
	assert_contains "$out" "порты 2223-2423 сервер выдаёт роутерам"
	[ -f "$HUB_DIR/hub.conf" ] && grep -q 'HUB_SSH_PORT=2223' "$HUB_DIR/hub.conf" && fail "saved"
	return 0
}

test_hub_init_warns_when_sshd_listens_elsewhere() {
	printf 'Port 22\n' >"$HUB_SSHD_MAIN"
	printf 'port 22\naddressfamily any\n' >"$MOCK_OUT/$(mock_key sshd -T)"
	out=$(printf 'hub.example.org\n2200\nn\n' | hub init 2>&1) && fail "kept without confirmation"
	assert_contains "$out" "слушает порт(ы) 22, а не 2200"
	out=$(printf 'hub.example.org\n2200\ny\n' | hub init 2>&1) || fail "confirmed port refused: $out"
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_SSH_PORT=2200"
	out=$(printf 'hub.example.org\n22\n' | hub init 2>&1)
	assert_not_contains "$out" "ВНИМАНИЕ"
}

test_hub_add_writes_admin_ssh_config_with_plain_name() {
	hub_seed
	cf="$SB/hub-user-ssh/config"
	mkdir -p "$(dirname "$cf")"
	printf 'Host barber\n    HostName 198.51.100.7\n' >"$cf"
	hub add "GPX-JOIN v1 tbl ssh-ed25519 $KB r" >/dev/null
	hub add "GPX-JOIN v1 barber ssh-ed25519 ${KB}X r" >/dev/null
	c=$(cat "$cf")
	assert_contains "$c" "Host barber
    HostName 198.51.100.7"
	assert_contains "$c" "Host gpx-tbl tbl
    HostName 127.0.0.1
    Port 2223"
	assert_contains "$c" "Host gpx-barber
    HostName 127.0.0.1"
	assert_not_contains "$c" "Host gpx-barber barber"
	hub remove tbl >/dev/null
	assert_not_contains "$(cat "$cf")" "gpx-tbl"
	assert_eq "$(grep -c '>>> gpx-hub >>>' "$cf")" 1 "block duplicated"
}

# ---- 0.7: keys, status polling ----
hub_online() { echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"; }
batch_key() { mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 root@127.0.0.1 true; }

test_hub_key_skips_router_with_working_key() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	out=$(hub key tbilisi)
	assert_contains "$out" "вход по ключу уже работает"
	grep -q "umask 077" "$MOCK_LOG" && fail "key sent although it works"
	return 0
}

test_hub_key_creates_and_sends_admin_key() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	echo 1 >"$MOCK_OUT/$(batch_key).rc"
	echo 'ssh-ed25519 AAAAadmin admin@vps' >"$HUB_ADMIN_KEY.pub"
	out=$(hub key all)
	assert_contains "$out" "Введите пароль root роутера «tbilisi»"
	grep -q "^ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 root@127.0.0.1 umask 077; read -r k" "$MOCK_LOG" || fail "key not sent: $(grep ^ssh "$MOCK_LOG")"
}

test_hub_key_makes_a_key_when_none() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	echo 1 >"$MOCK_OUT/$(batch_key).rc"
	hub key tbilisi >/dev/null 2>&1
	grep -q "^ssh-keygen -q -t ed25519 -N  -f $HUB_ADMIN_KEY" "$MOCK_LOG" || fail "no ssh-keygen: $(cat "$MOCK_LOG")"
}

test_hub_key_offline_router_is_skipped() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	out=$(hub key all)
	assert_contains "$out" "tbilisi: offline, пропускаю"
}

test_hub_poll_and_list_show_states() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB}X" >/dev/null
	hub_online
	echo 'model=mt3000 fw=4.11.1 role=secondary protect=only1 noupdate=on gp=up lock1=on lock2=off ping=37' \
		>"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 gpx summary --ping hub.example.org)"
	hub poll
	grep -q "^tbilisi	[0-9]*	[0-9]*	model=mt3000" "$HUB_STATE" || fail "state not written: $(cat "$HUB_STATE")"
	out=$(hub list)
	assert_contains "$out" "GP  З1  З2  ОБН  ПИНГ"
	assert_contains "$out" "✓ online   ✓   ✓   ✗   ✓    37 мс"
	assert_contains "$out" "✗ offline"
	assert_contains "$out" "мин назад"
	out=$(hub status)
	assert_contains "$out" "tbilisi	0	"
}

test_hub_poll_marks_missing_key() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	echo 1 >"$MOCK_OUT/$(batch_key).rc"
	hub poll
	assert_contains "$(hub list)" "нет ключа: пункт 8 или gpx-hub key tbilisi"
}

test_hub_install_sets_up_polling_and_keeps_routers() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	before=$(cat "$HUB_KEYS" "$HUB_DIR/nodes")
	mkdir -p "$(dirname "$HUB_CRON")"
	hub install >/dev/null
	grep -q '^\*/5 \* \* \* \* .* poll' "$HUB_CRON" || fail "no cron line: $(cat "$HUB_CRON")"
	assert_eq "$(cat "$HUB_KEYS" "$HUB_DIR/nodes")" "$before" "update must not touch routers"
}

test_hub_poll_keeps_one_run_at_a_time() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	mkdir -p "$HUB_STATE.lock"
	hub poll
	grep -q "gpx summary" "$MOCK_LOG" && fail "second poll ran while the first holds the lock"
	[ ! -f "$HUB_STATE" ] || fail "status written by a skipped poll"
}

test_hub_sshconfig_keeps_symlink_and_backs_up() {
	hub_seed
	mkdir -p "$SB/dotfiles" "$(dirname "$HUB_USER_SSH_CONFIG")"
	printf 'Host mine\n    HostName 10.0.0.1\n' >"$SB/dotfiles/config"
	ln -s "$SB/dotfiles/config" "$HUB_USER_SSH_CONFIG"
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	[ -L "$HUB_USER_SSH_CONFIG" ] || fail "symlink replaced by a file"
	grep -q 'Host gpx-tbilisi tbilisi' "$SB/dotfiles/config" || fail "block not written through the link"
	grep -q 'Host mine' "$SB/dotfiles/config" || fail "user host lost"
	[ -f "$HUB_USER_SSH_CONFIG.gpx-hub.bak" ] || fail "no backup"
}

test_hub_sshconfig_leaves_broken_block_alone() {
	hub_seed
	mkdir -p "$(dirname "$HUB_USER_SSH_CONFIG")"
	printf '# >>> gpx-hub >>> (managed)\nHost old\nHost mine\n    HostName 10.0.0.1\n' >"$HUB_USER_SSH_CONFIG"
	before=$(cat "$HUB_USER_SSH_CONFIG")
	out=$(hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB")
	assert_eq "$(cat "$HUB_USER_SSH_CONFIG")" "$before" "broken block: file must stay"
	assert_contains "$out" "без конца"
}

test_hub_update_does_not_touch_ssh_config() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	printf 'Host extra\n' >>"$HUB_USER_SSH_CONFIG"
	before=$(cat "$HUB_USER_SSH_CONFIG")
	hub install >/dev/null
	assert_eq "$(cat "$HUB_USER_SSH_CONFIG")" "$before"
}
