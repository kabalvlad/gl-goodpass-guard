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
	assert_contains "$out" "(напрямую) router"
	assert_contains "$out" "router2"
	assert_not_contains "$out" "Host *"
}

test_pc_connect_self_mode_uses_local_port() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	gpg connect tbilisi
	grep -q "^ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 root@127.0.0.1" "$MOCK_LOG" || fail "wrong ssh: $(grep ^ssh "$MOCK_LOG")"
}

test_pc_connect_vps_mode_uses_jump() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'HUB_MODE=vps\nHUB_HOST=vps.example.org\nHUB_SSH_PORT=22\nHUB_ADMIN=me\n' >"$HOME/.config/gpx/pc.conf"
	printf 'tbilisi\t2223\tonline\n' >"$MOCK_OUT/$(mock_key ssh -o ConnectTimeout=10 -p 22 me@vps.example.org gpx-hub list --raw)"
	gpg connect tbilisi
	grep -q "^ssh -J me@vps.example.org:22 -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 root@127.0.0.1" "$MOCK_LOG" || fail "no jump: $(grep ^ssh "$MOCK_LOG")"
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
	printf '8\n\nq\n' | gpg >/dev/null
	printf '8\n\nq\n' | gpg >/dev/null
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

test_router_summary_line() {
	echo mt3000 >"$HW_MODEL_FILE"
	echo secondary >"$MOCK_OUT/mptun_tools"
	gpg -y noupdate on >/dev/null
	out=$(gpg summary)
	assert_contains "$out" "model=mt3000"
	assert_contains "$out" "role=secondary"
	assert_contains "$out" "protect=off"
	assert_contains "$out" "noupdate=on"
}

test_pc_table_shows_router_states() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB2}X" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	echo 'model=mt3000 fw=4.11.1 role=secondary protect=on noupdate=on gp=up lock1=on lock2=off ping=42' \
		>"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 gpx summary --ping hub.example.org)"
	out=$(gpg routers --full)
	assert_contains "$out" "tbilisi"
	assert_contains "$out" "✓   ✓   ✗   -   ✓    42 мс"
	assert_contains "$out" "клиент"
	assert_contains "$out" "4.11.1"
	assert_contains "$out" "minsk"
	assert_contains "$out" "✗ offline"
}

test_pc_table_reports_missing_key() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	out=$(gpg routers --full)
	assert_contains "$out" "нет входа по ключу"
}

test_pc_main_screen_lists_routers() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	out=$(printf 'q\n' | gpg)
	assert_contains "$out" "Роутеры через туннели gpx:"
	assert_contains "$out" "tbilisi"
}

test_pc_switch_device_with_d() {
	pc_mode_self
	printf 'd\n1\nq\n' | gpg >/dev/null
	assert_eq "$(cat "$GPX_DEVICE_FILE")" router
}

test_pc_remote_command_goes_after_host() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	gpg net-check >/dev/null
	echo 'ssh-ed25519 AAAApc me@pc' >"$HOME/.ssh/id_ed25519.pub"
	echo 1 >"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 true).rc"
	printf '4\ntbilisi\n\nq\n' | gpg >/dev/null 2>&1
	grep '^ssh ' "$MOCK_LOG" | grep -v 'list --raw' | while read -r line; do
		case "$line" in
		*"root@127.0.0.1 true" | *"root@127.0.0.1 umask 077"*) ;;
		"ssh -o HostKeyAlias"*) ;; # the router side script is several lines: only its first is one log line
		*) fail "command not after host: $line" ;;
		esac
	done
	grep -q "root@127.0.0.1 umask 077$" "$MOCK_LOG" || fail "key not sent"
}

# both hubs: this PC (real gpx-hub in the sandbox) + a VPS (ssh mocked)
pc_mode_both() {
	pc_mode_self
	printf 'HUB_MODE=both\nSELF_HOST=hub.example.org\nSELF_SSH_PORT=2222\nVPS_HOST=vps.example.org\nVPS_SSH_PORT=22\nVPS_ADMIN=me\n' >"$HOME/.config/gpx/pc.conf"
}
vps_says() { # ARGS... ; stdin = output of "ssh ... me@vps.example.org ARGS"
	cat >"$MOCK_OUT/$(mock_key ssh -o ConnectTimeout=10 -p 22 me@vps.example.org "$@")"
}

test_pc_old_config_is_migrated() {
	pc_mode_self
	gpg routers >/dev/null
	assert_contains "$(cat "$HOME/.config/gpx/pc.conf")" "SELF_HOST=hub.example.org"
	assert_contains "$(cat "$HOME/.config/gpx/pc.conf")" "SELF_SSH_PORT=2222"
}

test_pc_both_lists_every_path() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'tbilisi\t2301\tonline\n' | vps_says gpx-hub list --raw
	out=$(printf 'q\n' | gpg)
	assert_contains "$out" "этот ПК (белый IP hub.example.org:2222) + VPS me@vps.example.org:22"
	assert_contains "$out" "РОУТЕР         ПК           VPS          GP  З1  З2  З3  ОБН  ВЕРСИЯ"
	assert_contains "$out" "tbilisi        ✗            ✓"
}

test_pc_both_one_line_per_router_with_ping_per_path() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	printf 'tbilisi\t2301\tonline\n' | vps_says gpx-hub list --raw
	printf '@hubver\t0.7.4\ntbilisi\t1\t500\tmodel=x role=secondary protect=on noupdate=on gp=up lock1=on lock2=on ping=49 ver=0.7.4\n' \
		>"$MOCK_OUT/$(mock_key ssh -o BatchMode=yes -o ConnectTimeout=8 -p 22 me@vps.example.org gpx-hub status)"
	mkdir -p "$(dirname "$HUB_STATE")"
	printf 'tbilisi\t%s\t30\tmodel=x role=secondary protect=on noupdate=on gp=up lock1=on lock2=off ping=3 ver=0.7.5 exit=149.3.7.185/GE\n' "$(date +%s)" >"$HUB_STATE"
	out=$(printf 'q\n' | gpg)
	assert_contains "$out" "Версии: этот ПК gpx 0.8.0 · ПК gpx-hub 0.8.0 · VPS gpx-hub 0.7.4"
	assert_contains "$out" "ОБН  ВЕРСИЯ  ВЫХОД"
	assert_contains "$out" "tbilisi        ✓ 3 мс       ✓ 49 мс      ✓   ✓   ✗   -   ✓    0.7.5   149.3.7.185 GE"
	[ "$(printf '%s\n' "$out" | grep -c tbilisi)" = 1 ] || fail "router must take one line"
}

test_pc_poll_asks_every_hub_and_shows_fresh_list() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	out=$(printf 'o\n\nq\n' | gpg)
	assert_contains "$out" "o) Опросить роутеры сейчас"
	assert_contains "$out" "Опрашиваю роутеры..."
	grep -q "me@vps.example.org gpx-hub poll" "$MOCK_LOG" || fail "VPS was not asked to poll"
	echo 1 >"$MOCK_OUT/$(mock_key ssh -o ConnectTimeout=10 -p 22 me@vps.example.org gpx-hub poll).rc"
	out=$(gpg poll)
	assert_contains "$out" "сервер VPS не ответил"
	assert_contains "$out" "OK    ПК"
}

test_pc_direct_hosts_skip_the_gpx_block() {
	pc_mode_self
	printf 'Host mine\n    HostName 10.0.0.1\n# >>> gpx >>> (managed by gpx, do not edit inside)\nHost gpx-tbilisi tbilisi\n    Port 2223\n# <<< gpx <<<\n' >"$HOME/.ssh/config"
	out=$(gpg routers)
	assert_contains "$out" "mine"
	assert_not_contains "$out" "tbilisi"
}

test_pc_reboot_routers_asks_and_sends() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	r=$(sed -n "s/^PC_REBOOT_REMOTE='\(.*\)'$/\1/p" "$REPO/lib/pc.sh")
	echo GPXR >"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "$r")"
	out=$(printf 'n\n' | gpg reboot-routers)
	assert_not_contains "$out" "перезагружается"
	out=$(gpg reboot-routers all -y </dev/null)
	assert_contains "$out" "tbilisi: ✓ перезагружается"
}

test_pc_add_direct_registers_on_this_pc_and_answers_the_router() {
	skip_on_busybox sleep
	pc_mode_both
	printf 'tbilisi\t2301\tonline\n' | vps_says gpx-hub list --raw
	j="-J me@vps.example.org:22 -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2301 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1"
	# shellcheck disable=SC2086
	echo yes >"$MOCK_OUT/$(mock_key ssh $j 'grep -q link_add_answer /etc/gpguard/lib/link.sh && echo yes')"
	# shellcheck disable=SC2086
	echo "ssh-ed25519 $KB2 root@router" >"$MOCK_OUT/$(mock_key ssh $j "dropbearkey -y -f /etc/gpguard/id_dropbear 2>/dev/null | grep -E '^(ssh-|ecdsa-)'")"
	echo "GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223" \
		>"$MOCK_OUT/$(mock_key sudo gpx-hub-real --lang ru add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2")"
	# shellcheck disable=SC2086
	echo "OK    сервер hub.example.org добавлен" >"$MOCK_OUT/$(mock_key ssh $j "gpx -y link add 'GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223'")"
	out=$(gpg -y direct </dev/null 2>&1)
	assert_contains "$out" "tbilisi: ✓ второй туннель добавлен (порт 2223 на этом ПК)"
}


test_pc_both_uses_the_online_path() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'tbilisi\t2301\tonline\n' | vps_says gpx-hub list --raw
	echo 'model=mt3000 fw=4.11.1 role=secondary protect=on noupdate=on' \
		>"$MOCK_OUT/$(mock_key ssh -J me@vps.example.org:22 -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2301 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 gpx summary --ping vps.example.org)"
	out=$(gpg routers --full)
	assert_contains "$out" "✓ VPS"
	assert_contains "$out" "-   ✓   ✓   -   ✓    -" "old router gpx: locks taken from protect="
}

test_pc_both_add_router_gives_one_line_for_two_hubs() {
	pc_mode_both
	echo "GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223" \
		>"$MOCK_OUT/$(mock_key sudo gpx-hub-real --lang ru add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2")"
	echo "GPX-OK v1 tbilisi vps.example.org 22 rtunnel 2301" |
		cat >"$MOCK_OUT/$(mock_key ssh -t -o ConnectTimeout=10 -p 22 me@vps.example.org "sudo gpx-hub --lang ru 'add' 'GPX-JOIN v1 tbilisi ssh-ed25519 $KB2'")"
	out=$(printf '6\nGPX-JOIN v1 tbilisi ssh-ed25519 %s\n\nq\n' "$KB2" | gpg 2>&1)
	assert_contains "$out" "GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223 GPX-OK v1 tbilisi vps.example.org 22 rtunnel 2301"
}

test_pc_both_reuses_existing_registration() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo "GPX-OK v1 tbilisi vps.example.org 22 rtunnel 2301" |
		cat >"$MOCK_OUT/$(mock_key ssh -t -o ConnectTimeout=10 -p 22 me@vps.example.org "sudo gpx-hub --lang ru 'add' 'GPX-JOIN v1 tbilisi ssh-ed25519 $KB2'")"
	out=$(printf '6\nGPX-JOIN v1 tbilisi ssh-ed25519 %s\n\nq\n' "$KB2" | gpg 2>&1)
	assert_contains "$out" "уже есть на этом сервере"
	assert_contains "$out" "GPX-OK v1 tbilisi hub.example.org 2222 rtunnel 2223 GPX-OK v1 tbilisi vps.example.org"
}

test_pc_sshconfig_both_has_backup_alias() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	printf 'tbilisi\t2301\toffline\n' | vps_says gpx-hub list --raw
	printf '8\n\nq\n' | gpg >/dev/null
	c=$(cat "$HOME/.ssh/config")
	assert_contains "$c" "Host gpx-tbilisi gpx-tbilisi-self tbilisi
    HostName 127.0.0.1
    Port 2223"
	assert_contains "$c" "Host gpx-tbilisi-vps
"
	assert_contains "$c" "ProxyJump gpx-hub"
}

test_pc_forward_hint_shows_lan_address() {
	skip_on_busybox ip
	pc_mode_self
	echo '1.1.1.1 via 192.168.0.1 dev wlx0 src 192.168.0.50 uid 1000' >"$MOCK_OUT/$(mock_key ip route get 1.1.1.1)"
	out=$(printf '5\n4\n\nq\n' | gpg 2>&1)
	assert_contains "$out" "белый IP принадлежит роутеру провайдера"
	assert_contains "$out" "внешний порт 2222, протокол TCP  ->  192.168.0.50, внутренний порт 2222"
	assert_contains "$out" "http://192.168.0.1"
}

test_pc_check_tests_forward_from_vps() {
	pc_mode_both
	echo 1 >"$MOCK_OUT/$(mock_key ssh -o BatchMode=yes -o ConnectTimeout=8 -p 22 me@vps.example.org nc -z -w 5 hub.example.org 2222).rc"
	out=$(gpg net-check 2>&1)
	assert_contains "$out" "снаружи (с VPS) порт hub.example.org:2222 закрыт"
}

test_pc_ssh_config_plain_name_unless_taken() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	hub add "GPX-JOIN v1 minsk ssh-ed25519 ${KB2}X" >/dev/null
	printf 'Host minsk\n    HostName 198.51.100.9\n' >"$HOME/.ssh/config"
	printf '8\n\nq\n' | gpg >/dev/null
	c=$(cat "$HOME/.ssh/config")
	assert_contains "$c" "Host gpx-tbilisi tbilisi
    HostName 127.0.0.1"
	assert_contains "$c" "Host gpx-minsk
    HostName 127.0.0.1"
	assert_contains "$c" "HostName 198.51.100.9"
	# rerun: the plain name stays (its own earlier block does not count as taken)
	printf '8\n\nq\n' | gpg >/dev/null
	assert_contains "$(cat "$HOME/.ssh/config")" "Host gpx-tbilisi tbilisi"
}

test_pc_main_screen_shows_hub_status() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	mkdir -p "$(dirname "$HUB_STATE")"
	printf 'tbilisi\t%s\t900\tmodel=mt3000 role=secondary protect=on noupdate=off gp=down lock1=on lock2=on ping=-\n' "$(date +%s)" >"$HUB_STATE"
	out=$(printf 'q\n' | gpg)
	assert_contains "$out" "GP  З1  З2  З3  ОБН  ПИНГ"
	assert_contains "$out" "✓ online   ✗   ✓   ✓   -   ✗    -"
	assert_contains "$out" "0 мин назад"
}

test_pc_update_routers_through_the_hub() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	r=$(sed -n "/^PC_UPD_REMOTE='/,/'\$/p" "$REPO/lib/pc.sh" | sed "1s/^PC_UPD_REMOTE='//; \$s/'\$//")
	v=$(sed -n 's/^GPG_VERSION="\(.*\)"/\1/p' "$REPO/lib/common.sh")
	echo 'GPXV 0.7.0 -> 0.7.1' >"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "REF=v$v; $r")"
	out=$(gpg update-routers </dev/null)
	assert_contains "$out" "tbilisi: ✓ 0.7.0 -> 0.7.1"
	assert_contains "$out" "Обновлено: 1 из 1."
}

test_pc_sync_shares_keys_and_writes_ssh_config() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'LISTEN 0 128 127.0.0.1:2223' >"$MOCK_OUT/$(mock_key ss -Hltn 'sport = :2223')"
	echo 'ssh-ed25519 AAAApc me@pc' >"$HOME/.ssh/id_ed25519.pub"
	r=$(sed -n "/^PC_KEY_REMOTE='/,/'\$/p" "$REPO/lib/pc.sh" | sed "1s/^PC_KEY_REMOTE='//; \$s/'\$//")
	echo 'GPXK 0' >"$MOCK_OUT/$(mock_key ssh -o HostKeyAlias=gpx-tbilisi -o StrictHostKeyChecking=accept-new -p 2223 -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 root@127.0.0.1 "$r")"
	out=$(gpg -y sync </dev/null)
	assert_contains "$(cat "$HUB_TRUST")" "AAAApc"
	assert_contains "$out" "tbilisi: ✓ добавлено ключей: 0"
	grep -q "Host gpx-tbilisi" "$HOME/.ssh/config" || fail "ssh config not written"
}

test_pc_sync_asks_before_spreading_keys() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	echo 'ssh-ed25519 AAAApc me@pc' >"$HOME/.ssh/id_ed25519.pub"
	out=$(printf 'n\n' | gpg sync 2>&1)
	assert_contains "$out" "получат вход root"
	[ ! -s "$HUB_TRUST" ] || fail "key added although the user said no"
}

test_pc_sshconfig_main_name_takes_the_online_path() {
	pc_mode_both
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null # on this PC, offline
	printf 'tbilisi\t2301\tonline\n' | vps_says gpx-hub list --raw
	printf '8\n\nq\n' | gpg >/dev/null
	grep -q "^Host gpx-tbilisi gpx-tbilisi-vps tbilisi$" "$HOME/.ssh/config" || fail "main name: $(grep ^Host "$HOME/.ssh/config")"
	awk '/^Host gpx-tbilisi gpx-tbilisi-vps tbilisi$/ {f = 1} f && /Port/ {print $2; exit}' "$HOME/.ssh/config" | grep -qx 2301 || fail "main name must use the online VPS path"
	grep -q "^Host gpx-tbilisi-self$" "$HOME/.ssh/config" || fail "no -self alias"
}

test_pc_status_note_without_hub_data() {
	pc_mode_self
	hub add "GPX-JOIN v1 tbilisi ssh-ed25519 $KB2" >/dev/null
	out=$(printf 'q\n' | gpg)
	assert_not_contains "$out" "0 мин назад"
	assert_not_contains "$out" "ОБН  ПИНГ"
}
