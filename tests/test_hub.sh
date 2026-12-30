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
	grep -q "^ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 root@127.0.0.1 umask 077$" "$MOCK_LOG" || fail "key not sent: $(grep ^ssh "$MOCK_LOG")"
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
	echo 'model=mt3000 fw=4.11.1 role=secondary protect=only1 noupdate=on gp=up lock1=on lock2=off ping=37 ver=0.7.5 exit=149.3.7.185/GE wan=1.2.3.4/BY' \
		>"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 gpx summary --ping hub.example.org)"
	hub poll
	grep -q "^tbilisi	[0-9]*	[0-9]*	model=mt3000" "$HUB_STATE" || fail "state not written: $(cat "$HUB_STATE")"
	out=$(hub list)
	assert_contains "$out" "GP  З1  З2  ОБН  ПИНГ"
	assert_contains "$out" "GP  З1  З2  ОБН  ПИНГ     ВЕРСИЯ  ВЫХОД"
	assert_contains "$out" "✓ online   ✓   ✓   ✗   ✓    37 мс    0.7.5   149.3.7.185 GE"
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
	grep -q '^\* \* \* \* \* .* poll --cron' "$HUB_CRON" || fail "no cron line: $(cat "$HUB_CRON")"
	assert_eq "$(cat "$HUB_KEYS" "$HUB_DIR/nodes")" "$before" "update must not touch routers"
}

poll_seed() { # one online router "tbilisi"; its answer is $1
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	mkdir -p "$(dirname "$HUB_STATE")"
	SUMMARY="$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 gpx summary --ping hub.example.org)"
	echo "$1" >"$SUMMARY"
}
WAN_FILE() { cat "$(dirname "$HUB_STATE")/wan"; }

test_hub_cron_upgrade_keeps_its_user() {
	hub_seed
	mkdir -p "$(dirname "$HUB_CRON")"
	echo '*/5 * * * * anna /usr/local/bin/gpx-hub poll >/dev/null 2>&1' >"$HUB_CRON"
	(unset SUDO_USER; hub cron >/dev/null)
	grep -q '^\* \* \* \* \* anna .* poll --cron' "$HUB_CRON" || fail "user lost: $(cat "$HUB_CRON")"
	(unset SUDO_USER; hub cron >/dev/null)
	grep -q '^\* \* \* \* \* anna .* poll --cron' "$HUB_CRON" || fail "user lost on the 2nd run: $(cat "$HUB_CRON")"
}

test_hub_cron_poll_lets_a_silent_router_rest() {
	poll_seed 'model=x role=primary wan=1.2.3.4/BY'
	printf 'tbilisi\t%s\t9000\tnoanswer\n' "$(($(date +%s) - 100))" >"$HUB_STATE"
	before=$(cat "$HUB_STATE")
	hub poll --cron
	grep -q "gpx summary" "$MOCK_LOG" && fail "a dead session was kept alive"
	assert_eq "$(cat "$HUB_STATE")" "$before"
	hub poll # by hand: always ask
	grep -q "model=x" "$HUB_STATE" || fail "manual poll did not ask"
	printf 'tbilisi\t%s\t9000\tnoanswer\n' "$(($(date +%s) - 300))" >"$HUB_STATE"
	hub poll --cron
	grep -q "model=x" "$HUB_STATE" || fail "not asked again after the rest"
	[ ! -e "$HUB_STATE.lock" ] || fail "lock left"
}

test_hub_poll_pings_public_ip_of_offline_router() {
	skip_on_busybox ping
	poll_seed 'model=x role=primary wan=1.2.3.4/BY'
	hub poll
	echo "$(WAN_FILE)" | awk -F'\t' '$1 == "tbilisi" && $2 == "1.2.3.4" && $3 == $4 {f = 1} END {exit !f}' || fail "no answer noted: $(WAN_FILE)"
	rm -f "$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	printf 'tbilisi\t1.2.3.4\t1000\t1000\n' >"$(dirname "$HUB_STATE")/wan"
	echo 1 >"$MOCK_OUT/ping.rc"
	hub poll --cron
	echo "$(WAN_FILE)" | awk -F'\t' '$2 == "1.2.3.4" && $3 == 1000 && $4 > 1000 {f = 1} END {exit !f}' || fail "last answer lost: $(WAN_FILE)"
	[ ! -s "$HUB_STATE" ] || fail "offline router has a status"
	: >"$MOCK_LOG"
	printf 'tbilisi\t-f;x\t1\t1\n' >"$(dirname "$HUB_STATE")/wan"
	hub poll --cron
	grep -q "^ping" "$MOCK_LOG" && fail "bad address pinged"
	return 0
}

test_hub_poll_keeps_details_of_trouble() {
	poll_seed 'model=x role=secondary gp=up exit=- wan=1.2.3.4/BY tping=-'
	hub poll
	grep -q "exit=-" "$(dirname "$HUB_STATE")/trouble" || fail "not kept"
	echo 'model=x role=secondary gp=up exit=5.5.5.5/GE wan=1.2.3.4/BY tping=9' >"$SUMMARY"
	hub poll
	assert_eq "$(wc -l <"$(dirname "$HUB_STATE")/trouble" | tr -d ' ')" 1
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

upd_key() { # ssh args of the update call for tbilisi on 2223
	r=$(sed -n "/^HUB_UPD_REMOTE='/,/'\$/p" "$REPO/hub/gpx-hub" | sed "1s/^HUB_UPD_REMOTE='//; \$s/'\$//")
	mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "REF=v$(sed -n 's/^HUB_VERSION="\(.*\)"/\1/p' "$REPO/hub/gpx-hub"); $r"
}

test_hub_update_routers_runs_gpx_update_and_reports_versions() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB}X" >/dev/null
	hub_online
	echo 'GPXV 0.6.5 -> 0.7.1' >"$MOCK_OUT/$(upd_key)"
	out=$(hub update-routers all </dev/null)
	assert_contains "$out" "tbilisi: ✓ 0.6.5 -> 0.7.1"
	assert_contains "$out" "minsk: offline, пропускаю"
	assert_contains "$out" "Обновлено: 1 из 2."
	grep -q "REF=v[0-9.]*; v1=.*gpx update \"\$REF\"" "$MOCK_LOG" || fail "gpx update not run"
	grep -q "gpx summary" "$MOCK_LOG" || fail "status not refreshed after the update"
}

test_hub_update_routers_reports_failure_and_missing_key() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	printf 'GPXV 0.6.5 -> 0.6.5\nERROR download failed\n' >"$MOCK_OUT/$(upd_key)"
	echo 1 >"$MOCK_OUT/$(upd_key).rc"
	out=$(hub update-routers tbilisi </dev/null)
	assert_contains "$out" "tbilisi: ✗ обновление не удалось:"
	assert_contains "$out" "ERROR download failed"
	echo 1 >"$MOCK_OUT/$(batch_key).rc"
	out=$(hub update-routers tbilisi </dev/null)
	assert_contains "$out" "нет входа по ключу — сначала пункт 8"
}

test_hub_list_shows_version_and_node_cell() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	mkdir -p "$(dirname "$HUB_STATE")"
	printf 'tbilisi\t%s\t9\tmodel=mt3000 role=primary protect=node noupdate=on gp=up lock1=on lock2=on ping=12 ver=0.7.1\n' "$(date +%s)" >"$HUB_STATE"
	out=$(hub list)
	assert_contains "$out" "✓ online   ✓   нода    ✓    12 мс    0.7.1"
	printf 'tbilisi\t%s\t9\tmodel=mt3000 role=secondary protect=on noupdate=on\n' "$(date +%s)" >"$HUB_STATE"
	assert_contains "$(hub list)" "<0.7.1"
}

test_hub_trust_validates_and_dedupes() {
	hub_seed
	out=$(printf 'ssh-ed25519 AAAApc me@pc\ncommand="reboot" ssh-rsa AAAAx\nssh-ed25519 AAAApc same-key-other-name\nssh-rsa AAAA$(x)\n' | hub trust -)
	assert_contains "$out" "ключей добавлено в список сервера: 1 (всего 1)"
	assert_contains "$out" "пропущена строка"
	assert_eq "$(cat "$HUB_TRUST")" "ssh-ed25519 AAAApc me@pc"
	echo 'ssh-ed25519 AAAAadm admin@vps' >"$HUB_ADMIN_KEY.pub"
	assert_eq "$(hub keys | grep -c .)" 2
}

test_hub_sync_pushes_all_keys_to_reachable_routers() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB}X" >/dev/null
	hub_online
	echo 'ssh-ed25519 AAAApc me@pc' | hub trust - >/dev/null
	r=$(sed -n "/^HUB_KEY_REMOTE='/,/'\$/p" "$REPO/hub/gpx-hub" | sed "1s/^HUB_KEY_REMOTE='//; \$s/'\$//")
	echo 'GPXK 1' >"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "$r")"
	out=$(hub sync)
	assert_contains "$out" "tbilisi: ✓ добавлено ключей: 1"
	assert_contains "$out" "minsk: offline, пропускаю"
}

test_hub_key_script_on_busybox_dedupes_and_rejects_options() {
	command -v busybox >/dev/null || { echo "skip: no busybox"; return 0; }
	[ ! -d /etc/dropbear ] || { echo "skip: real /etc/dropbear here"; return 0; }
	r=$(sed -n "/^HUB_KEY_REMOTE='/,/'\$/p" "$REPO/hub/gpx-hub" | sed "1s/^HUB_KEY_REMOTE='//; \$s/'\$//")
	printf 'ssh-ed25519 AAAAold old@x' >"$HOME/.ssh/authorized_keys" # no newline at the end
	out=$(printf 'ssh-ed25519 AAAAnew pc\nssh-ed25519 AAAAold renamed\ncommand="x" ssh-rsa AAAAevil\n' | busybox sh -c "$r")
	assert_eq "$out" "GPXK 1"
	assert_eq "$(cat "$HOME/.ssh/authorized_keys")" "ssh-ed25519 AAAAold old@x
ssh-ed25519 AAAAnew pc"
}

test_hub_update_routers_accepts_y_anywhere() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	out=$(hub update-routers -y </dev/null)
	assert_contains "$out" "tbilisi: offline, пропускаю"
}

test_hub_trust_takes_a_key_split_into_words() {
	hub_seed
	out=$(hub trust ssh-ed25519 AAAApc me@pc)
	assert_contains "$out" "(всего 1)"
	hub trust </dev/null >/dev/null 2>&1 && fail "trust without a key must fail"
	ln -s /etc/passwd "$HUB_TRUST.x"; rm -f "$HUB_TRUST"; mv "$HUB_TRUST.x" "$HUB_TRUST"
	hub trust ssh-ed25519 AAAAz z >/dev/null 2>&1 && fail "must refuse a symlinked list"
	return 0
}

test_hub_reboot_routers_needs_yes() {
	hub_seed
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	hub_online
	r=$(sed -n "s/^HUB_REBOOT_REMOTE='\(.*\)'$/\1/p" "$REPO/hub/gpx-hub")
	echo GPXR >"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "$r")"
	out=$(echo n | hub reboot-routers tbilisi)
	assert_not_contains "$out" "перезагружается"
	out=$(hub reboot-routers -y tbilisi </dev/null)
	assert_contains "$out" "tbilisi: ✓ перезагружается"
}

test_hub_status_starts_with_its_version() {
	hub_seed
	assert_eq "$(hub status | head -1)" "@hubver	$(sed -n 's/^HUB_VERSION="\(.*\)"/\1/p' "$REPO/hub/gpx-hub")"
}

# reap: a rebooted router gets its port back from its dead old session
reap_seed() { # owner-args age
	skip_on_busybox ps
	hub_seed
	ln -sf "$REPO/tests/mocks/generic" "$SB/bin/fakekill"
	export HUB_KILL=fakekill
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB" >/dev/null
	export HUB_SSHD_LOG="$SB/sshd.log"
	printf 'Accepted publickey for rtunnel from 1.2.3.4\nerror: bind [127.0.0.1]:2223: Address already in use\nerror: channel_setup_fwd_listener_tcpip: cannot listen to port: 2223\nerror: bind [127.0.0.1]:2223: Address already in use\n' >"$HUB_SSHD_LOG"
	echo 'LISTEN 0 128 127.0.0.1:2223 0.0.0.0:* users:(("sshd",pid=4242,fd=8))' >"$MOCK_OUT/$(mock_key ss -Hltnp 'sport = :2223')"
	echo "$1" >"$MOCK_OUT/$(mock_key ps -o args= -p 4242)"
	echo "  $2" >"$MOCK_OUT/$(mock_key ps -o etimes= -p 4242)"
}

test_hub_reap_removes_the_dead_session_once() {
	reap_seed "sshd: rtunnel" 900
	out=$(hub reap)
	assert_contains "$out" "порт 2223 (tbilisi)"
	grep -q "fakekill 4242" "$MOCK_LOG" || fail "session not killed"
	grep -q "logger -t gpx-hub port 2223 (tbilisi): stale tunnel session pid 4242" "$MOCK_LOG" || fail "not logged"
	[ -f "$(dirname "$HUB_STATE")/reap.2223" ] || fail "no pause stamp"
	# within 10 minutes the same port is left alone
	out=$(hub reap)
	assert_not_contains "$out" "2223"
}

test_hub_reap_leaves_young_foreign_and_single_failures() {
	reap_seed "sshd: rtunnel" 20
	assert_not_contains "$(hub reap)" "2223" "a fresh session is not touched"
	reap_seed "/usr/bin/python3 server.py" 900
	assert_not_contains "$(hub reap)" "2223" "a non-tunnel process is not touched"
	reap_seed "sshd: rtunnel" 900
	printf 'error: bind [127.0.0.1]:2223: Address already in use\n' >"$HUB_SSHD_LOG"
	assert_not_contains "$(hub reap)" "2223" "one refused try is not enough"
}

test_hub_cron_has_reap_as_root() {
	hub_seed
	mkdir -p "$(dirname "$HUB_CRON")"
	hub cron >/dev/null
	grep -q '^\* \* \* \* \* root .* reap' "$HUB_CRON" || fail "no reap line: $(cat "$HUB_CRON")"
}

# ---- Telegram bot ----
BOT_TOK=123456789:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
bot_api_says() { cat >"$MOCK_OUT/$(mock_key curl -s -m 15 -K -)"; }

bot_seed() {
	mkdir -p "$HUB_DIR"
	printf 'HUB_HOST=h.example.org\nHUB_SSH_PORT=22\nHUB_LANG=ru\n' >"$HUB_DIR/hub.conf"
	echo '{"ok":true,"result":{"id":1,"is_bot":true,"username":"mybot"}}' | bot_api_says
	echo "$BOT_TOK" | hub bot setup 2>&1
}

test_hub_bot_setup_keeps_the_token_private() {
	out=$(BOT_TZ=Europe/Minsk; export BOT_TZ; bot_seed) || fail "setup failed: $out"
	assert_eq "$(cat "$HUB_BOT_DIR/secrets/bot.token")" "$BOT_TOK"
	assert_eq "$(stat -c %a "$HUB_BOT_DIR/secrets/bot.token")" 600
	assert_eq "$(stat -c %a "$HUB_BOT_DIR/secrets")" 700
	assert_not_contains "$out" "$BOT_TOK" "token printed"
	grep -q "$BOT_TOK" "$MOCK_LOG" && fail "token in a command line"
	code=$(printf '%s\n' "$out" | sed -n 's|^https://t.me/mybot?start=||p')
	assert_eq "${#code}" 48
	assert_eq "$(cut -d' ' -f1 "$HUB_BOT_DIR/secrets/bot.owner")" "$(printf '%s' "$code" | sha256sum | cut -d' ' -f1)"
	cmp -s "$REPO/hub/gpx-bot" "$HUB_BOT_DIR/gpx-bot" || fail "bot not installed"
	assert_file_has "$HUB_BOT_DIR/.env" "TZ=Europe/Minsk"
	assert_file_has "$HUB_BOT_DIR/.env" "BOT_LANG=ru"
	grep -q "docker compose -f $HUB_BOT_DIR/docker-compose.yml up -d" "$MOCK_LOG" || fail "container not started"
	[ -f "$(dirname "$HUB_STATE")/online" ] || fail "no tunnel list for the bot"
}

test_hub_bot_bad_token_changes_nothing() {
	mkdir -p "$HUB_DIR"
	echo '{"ok":false,"error_code":401}' | bot_api_says
	echo "$BOT_TOK" | hub bot setup >/dev/null 2>&1 && fail "refused token accepted"
	echo "hello" | hub bot setup >/dev/null 2>&1 && fail "malformed token accepted"
	[ ! -e "$HUB_BOT_DIR/secrets/bot.token" ] || fail "token kept"
	grep -q "docker compose .* up" "$MOCK_LOG" && fail "container started"
	return 0
}

test_hub_bot_off_keeps_people() {
	bot_seed >/dev/null
	echo '{"users":{}}' >"$HUB_BOT_DIR/data/state.json"
	hub bot off >/dev/null
	[ ! -e "$HUB_BOT_DIR/secrets/bot.token" ] || fail "token left"
	[ -e "$HUB_BOT_DIR/data/state.json" ] || fail "people lost"
	grep -q "docker compose .* down" "$MOCK_LOG" || fail "container not removed"
}

test_hub_bot_update_keeps_an_edited_compose_file() {
	bot_seed >/dev/null
	export HUB_LANG_INST="$SB/share/lang"
	hub install >/dev/null
	cmp -s "$REPO/hub/gpx-bot.compose.yml" "$HUB_BOT_DIR/docker-compose.yml" || fail "untouched file must follow the update"
	echo "# mine" >>"$HUB_BOT_DIR/docker-compose.yml"
	echo "TZ=Asia/Tbilisi" >"$HUB_BOT_DIR/.env"
	# the next version of the repository
	mkdir "$SB/next"
	cp -R "$REPO/hub" "$REPO/lang" "$SB/next/"
	echo "# newer" >>"$SB/next/hub/gpx-bot.compose.yml"
	$SHELL_UNDER_TEST "$SB/next/hub/gpx-hub" install >/dev/null || fail "install failed"
	assert_file_has "$HUB_BOT_DIR/docker-compose.yml" "# mine"
	assert_file_has "$HUB_BOT_DIR/docker-compose.new.yml" "# newer"
	assert_file_has "$HUB_BOT_DIR/.env" "TZ=Asia/Tbilisi"
}

# the installed gpx-hub is alone in /usr/local/bin: the bot files come from its share directory
test_hub_bot_setup_from_the_installed_copy() {
	mkdir -p "$HUB_DIR"
	printf 'HUB_HOST=h.example.org\nHUB_SSH_PORT=22\nHUB_LANG=ru\n' >"$HUB_DIR/hub.conf"
	export HUB_LANG_INST="$SB/share/lang"
	hub install >/dev/null
	: >"$MOCK_LOG"
	echo '{"ok":true,"result":{"username":"mybot"}}' | bot_api_says
	echo "$BOT_TOK" | $SHELL_UNDER_TEST "$HUB_BIN" bot setup >/dev/null 2>&1 || fail "setup failed"
	cmp -s "$REPO/hub/gpx-bot" "$HUB_BOT_DIR/gpx-bot" || fail "bot not installed"
	grep -q "githubusercontent" "$MOCK_LOG" && fail "must not download"
	return 0
}

test_hub_bot_restore_takes_only_known_files() {
	bot_seed >/dev/null
	mkdir "$SB/b"
	echo '{"users":{"1":{}}}' >"$SB/b/state.json"
	echo '[1]' >"$SB/b/events.jsonl"
	echo evil >"$SB/b/gpx-bot"
	tar -czf "$SB/b.tgz" -C "$SB/b" state.json events.jsonl gpx-bot
	echo '{"users":{}}' >"$HUB_BOT_DIR/data/state.json"
	hub bot restore "$SB/b.tgz" >/dev/null || fail "restore failed"
	assert_eq "$(cat "$HUB_BOT_DIR/data/state.json")" '{"users":{"1":{}}}'
	assert_eq "$(cat "$HUB_BOT_DIR/data/state.json.before-restore")" '{"users":{}}'
	cmp -s "$REPO/hub/gpx-bot" "$HUB_BOT_DIR/gpx-bot" || fail "program replaced from the archive"
	echo junk >"$SB/bad.tgz"
	hub bot restore "$SB/bad.tgz" >/dev/null 2>&1 && fail "junk accepted"
	return 0
}

# ---- guard: locks always on, trouble reports ----
RD() { dirname "$HUB_STATE"; }
diag_file() { printf '%s' "$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "$1")"; }
guard_seed() { poll_seed "$1"; hub guard on >/dev/null; : >"$MOCK_LOG"; }

test_guard_is_off_by_default_and_remembered() {
	poll_seed 'model=x role=secondary gp=up lock1=off lock2=off exit=5.5.5.5/GE'
	hub poll
	grep -q "gpx diag" "$MOCK_LOG" && fail "guard works without being switched on"
	assert_contains "$(hub guard)" "охрана выключена"
	hub guard on >/dev/null
	hub lang en >/dev/null
	grep -qx 'HUB_GUARD=on' "$HUB_DIR/hub.conf" || fail "forgotten: $(cat "$HUB_DIR/hub.conf")"
	hub guard off >/dev/null
	! grep -q HUB_GUARD "$HUB_DIR/hub.conf" || fail "not switched off"
}

test_guard_switches_lost_lock_on_every_time() {
	guard_seed 'model=x role=secondary gp=up lock1=on lock2=off exit=5.5.5.5/GE'
	printf 'cause=lock_lost guard=on:2\ndetails\n' >"$(diag_file 'gpx diag --ensure')"
	hub poll; hub poll
	assert_eq "$(grep -c 'gpx diag --ensure' "$MOCK_LOG")" 2
	out=$(hub reports)
	assert_contains "$out" "tbilisi: замок 2 был выключен — правила замка пропали"
	assert_contains "$out" "сервер снова включил замок 2"
	f=$(cut -f7 "$(RD)/reports/index" | head -1)
	assert_contains "$(hub reports "$f")" "details"
	assert_contains "$(hub reports "$f")" "all routers as the server saw them"
	assert_eq "$(stat -c %a "$(RD)/reports/$f")" 600
}

test_guard_does_not_hammer_a_lock_it_cannot_switch_on() {
	guard_seed 'model=x role=secondary gp=up lock1=off lock2=on exit=5.5.5.5/GE'
	echo 'cause=lock_lost guard=fail:1' >"$(diag_file 'gpx diag --ensure')"
	hub poll; hub poll
	assert_eq "$(grep -c 'gpx diag' "$MOCK_LOG")" 1
}

test_guard_never_touches_nodes_and_healthy_clients() {
	guard_seed 'model=x role=primary gp=up lock1=off lock2=off exit=5.5.5.5/GE'
	hub poll
	echo 'model=x role=secondary gp=up lock1=on lock2=on exit=5.5.5.5/GE' >"$SUMMARY"
	hub poll
	grep -q "gpx diag" "$MOCK_LOG" && fail "asked without a reason"
	return 0
}

test_guard_reports_tunnel_trouble_once_and_the_return() {
	guard_seed 'model=x role=secondary gp=up lock1=on lock2=on exit=- wan=1.2.3.4/BY'
	echo 'cause=node_silent guard=-' >"$(diag_file 'gpx diag')"
	hub poll; hub poll
	assert_eq "$(grep -c 'gpx diag' "$MOCK_LOG")" 1 "one report per trouble"
	assert_contains "$(hub reports tbilisi)" "нет интернета через туннель — нода не отвечает через туннель"
	rm -f "$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	hub poll
	[ -s "$(RD)/reports/.off.tbilisi" ] || fail "absence not noted"
	hub_online
	echo 'model=x role=secondary gp=up lock1=on lock2=on exit=5.5.5.5/GE' >"$SUMMARY"
	: >"$MOCK_LOG"
	hub poll
	grep -q "gpx diag --off [0-9]" "$MOCK_LOG" || fail "no report after the return"
	[ ! -e "$(RD)/reports/.off.tbilisi" ] || fail "still marked as away"
	assert_contains "$(hub reports)" "был не на связи — роутер не прислал отчёт"
	assert_contains "$(hub reports ../../etc/passwd 2>&1)" "gpx-hub"
}
