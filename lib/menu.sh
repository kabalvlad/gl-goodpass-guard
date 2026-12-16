# shellcheck shell=sh
# Interactive numbered menu (runs when gpx is started without arguments).

ui_init() {
	C_G="" C_R="" C_Y="" C_B="" C_0=""
	if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
		C_G=$(printf '\033[32m') C_R=$(printf '\033[31m') C_Y=$(printf '\033[33m')
		C_B=$(printf '\033[1m') C_0=$(printf '\033[0m')
	fi
}
st_on()   { printf '%s✓ %s%s' "$C_G" "$1" "$C_0"; }
st_off()  { printf '%s✗ %s%s' "$C_R" "$1" "$C_0"; }
st_warn() { printf '%s! %s%s' "$C_Y" "$1" "$C_0"; }
ui_clear() { [ -t 1 ] && printf '\033[H\033[2J'; return 0; }
ui_line()  { say "─────────────────────────────────────────────"; }
ui_title() { ui_clear; printf '%s %s%s\n' "$C_B" "$1" "$C_0"; ui_line; }
ui_read()  { printf '\n%s ' "${1:-Выбор:}"; read -r UI_IN || UI_IN=q; }
ui_pause() { printf '\nEnter — назад '; read -r _ui_x || true; }
ui_do()    { say ""; ( "$@" ); ui_pause; } # subshell: "die" must not close the menu

# ---- one-line states for the main screen (fast, no network) ----

qs_protect() {
	case "$(protect_state)" in
	node) printf 'нода: не нужна' ;;
	on) st_on "включена" ;;
	off) st_off "выключена" ;;
	*) st_warn "частично (откройте пункт)" ;;
	esac
}

# Plain state of the kill switch: on | off | partial | node
protect_state() {
	[ "$(goodpass_identity)" = primary ] && { echo node; return; }
	_ks=0
	iptables -S KS_FWD 2>/dev/null | grep -q REJECT && _ks=1
	_l1=1 _closed=0
	for s in $(wan_forwardings); do
		if [ "$(uci -q get "firewall.$s.enabled")" = 0 ]; then _closed=1; else _l1=0; fi
	done
	if [ "$_ks$_l1" = 11 ]; then echo on
	elif [ "$_ks" = 0 ] && [ "$_closed" = 0 ]; then echo off
	else echo partial; fi
}

# One line for the user computer's router table (gpx summary).
router_summary() {
	if nu_all_listed; then _nu=on; else _nu=off; fi
	printf 'model=%s fw=%s role=%s protect=%s noupdate=%s\n' \
		"$(tr -d '[:space:]' <"$HW_MODEL_FILE" 2>/dev/null || echo ?)" \
		"$(tr -d '[:space:]' </etc/glversion 2>/dev/null || echo ?)" \
		"$(goodpass_identity)" "$(protect_state)" "$_nu"
}

qs_noupdate() { if nu_all_listed; then st_on "обновления запрещены"; else st_off "обновления разрешены"; fi; }

qs_role() {
	case "$(goodpass_identity)" in
	primary) printf 'нода (выход)' ;;
	secondary) printf 'клиент' ;;
	*) printf 'GoodPass не настроен' ;;
	esac
}

qs_link() {
	_h=$(gcfg_get link.host)
	if [ -z "$_h" ]; then printf 'не настроен'
	else
		_all=0 _up=0
		for _s in $(link_slots); do
			_all=$((_all + 1))
			link_running_to "$(gcfg_get "$_s.host")" && _up=$((_up + 1))
		done
		if [ "$_all" -le 1 ] && [ "$_up" = 1 ]; then st_on "online ($(gcfg_get link.name), порт $(gcfg_get link.rport))"
		elif [ "$_all" -gt 1 ] && [ "$_up" = "$_all" ]; then st_on "online ($(gcfg_get link.name), оба пути)"
		elif [ "$_up" -gt 0 ]; then st_warn "online ($(gcfg_get link.name), путей $_up из $_all)"
		else st_off "не работает ($(gcfg_get link.name))"; fi
	fi
}

menu_main() {
	ui_init
	while :; do
		ui_title "gpx $GPG_VERSION — $(cat "$HW_MODEL_FILE" 2>/dev/null || hostname), прошивка $(cat /etc/glversion 2>/dev/null || echo ?)"
		say "  1) Защита (kill switch)       $(qs_protect)"
		say "  2) Запрет обновлений          $(qs_noupdate)"
		say "  3) Роль GoodPass              $(qs_role)"
		say "  4) SSH-доступ через сервер    $(qs_link)"
		say "  5) Полная проверка всего"
		say "  6) Обновить gpx"
		say "  7) Сменить тип устройства"
		say ""
		say "  h) Справка   q) Выход"
		ui_read
		case "$UI_IN" in
		1) menu_protect ;;
		2) menu_noupdate ;;
		3) menu_role ;;
		4) menu_link ;;
		5) ui_do cmd_status ;;
		6) ui_do cmd_update ;;
		7) menu_switch_device; [ "$GPX_SWITCH" = 1 ] && break ;;
		h | H | '?') ui_do help_full ;;
		q | Q | 0 | exit) break ;;
		esac
	done
	ui_clear
}

menu_protect() {
	while :; do
		ui_title "1. Защита (kill switch)   $(qs_protect)"
		say "  1) Подробная проверка"
		say "  2) Включить защиту"
		say "  3) Выключить защиту"
		say "  4) Живой тест: виртуальный клиент (выключите GoodPass -> должно быть НЕТ ИНТЕРНЕТА)"
		say "  5) Убрать виртуального клиента"
		say "  6) Трафик реальных устройств за 60 с: туннель / в обход"
		say ""
		say "  0) Назад"
		ui_read
		case "$UI_IN" in
		1) ui_do protect_status ;;
		2) ui_do protect_on ;;
		3) ui_do protect_off ;;
		4) ui_do kst_up_run ;;
		5) ui_do kst_down ;;
		6) ui_do kst_clients 60 ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_noupdate() {
	while :; do
		ui_title "2. Запрет обновлений   $(qs_noupdate)"
		say "  1) Проверить (адрес, ping, https)"
		say "  2) Запретить обновления"
		say "  3) Разрешить обновления"
		say "  4) Перейти со старого /etc/noupdate.sh"
		say ""
		say "  0) Назад"
		ui_read
		case "$UI_IN" in
		1) ui_do noupdate_status ;;
		2) ui_do noupdate_set on ;;
		3) ui_do noupdate_set off ;;
		4) ui_do noupdate_migrate ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_role() {
	while :; do
		ui_title "3. Роль GoodPass   $(qs_role)"
		say "  1) Подробно"
		say "  2) Сделать нодой (до настройки GoodPass)"
		say "  3) Сделать клиентом"
		say "  4) Вернуть заводской mptun_tools"
		say ""
		say "  0) Назад"
		ui_read
		case "$UI_IN" in
		1) ui_do role_status ;;
		2) ui_do role_node ;;
		3) ui_do role_client ;;
		4) ui_do role_restore ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_link() {
	while :; do
		ui_title "4. SSH-доступ через сервер   $(qs_link)"
		say "  Подключение к серверу gpx-hub (ПК с публичным IP или VPS):"
		say "  1) Шаг 1: получить запрос для сервера"
		say "  2) Шаг 2: вставить ответ сервера и включить"
		say ""
		say "  3) Подробный статус"
		say "  4) Включить туннель"
		say "  5) Выключить туннель"
		say "  6) Разрешить вход ключу (ваш ПК или другой роутер)"
		say "  7) Зайти на другой роутер через сервер"
		say ""
		say "  0) Назад"
		ui_read
		case "$UI_IN" in
		1) menu_link_request ;;
		2) menu_link_answer ;;
		3) ui_do link_status ;;
		4) ui_do link_on ;;
		5) ui_do link_off ;;
		6) printf 'Вставьте публичный ключ (ssh-ed25519 AAAA...): '; read -r _k || _k=""; ui_do link_authorize "$_k" ;;
		7) printf 'Порт другого роутера на сервере: '; read -r _p || _p=""; ui_do link_ssh "$_p" ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_link_request() {
	_dn=$(gcfg_get link.name)
	[ -n "$_dn" ] || _dn=$(hostname | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-')
	printf 'Имя этого роутера (латиница, например tbilisi) [%s]: ' "$_dn"
	read -r _n || _n=""
	[ -n "$_n" ] || _n=$_dn
	_dh=$(gcfg_get link.host)
	printf 'Адрес сервера gpx-hub (IP или имя[:порт ssh]; при двух путях — любой из них) [%s]: ' "$_dh"
	read -r _h || _h=""
	[ -n "$_h" ] || _h=$_dh
	ui_do link_join_request "$_n" "$_h"
}

menu_link_answer() {
	say "Вставьте строку, которую выдал компьютер или сервер (начинается с GPX-OK; если путей два — строка длинная, вставьте её целиком):"
	read -r _a || _a=""
	ui_do link_join_answer "$_a"
}

kst_up_run() {
	ip netns list 2>/dev/null | grep -q "^$KST_NS" || kst_up
	kst_run
}
