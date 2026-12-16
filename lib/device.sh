# shellcheck shell=sh
# Device type: router (GL.iNet modem), pc (user computer), server (VPS / PC with public IP).
# Chosen on first run, remembered, can be switched from the menu.

is_openwrt() { [ -f "${OPENWRT_RELEASE:-/etc/openwrt_release}" ]; }

dev_file() {
	if [ -n "$GPX_DEVICE_FILE" ]; then echo "$GPX_DEVICE_FILE"
	elif is_openwrt; then echo "$GPG_ROOT/device"
	else echo "${XDG_CONFIG_HOME:-$HOME/.config}/gpx/device"; fi
}

dev_get() { cat "$(dev_file)" 2>/dev/null; }

dev_set() {
	case "$1" in router | pc | server) ;; *) die "тип устройства: router, pc или server" ;; esac
	if [ "$1" = router ] && ! is_openwrt; then
		warn "это не роутер OpenWrt/GL.iNet: пункты роутера здесь работать не будут"
	fi
	if [ "$1" != router ] && is_openwrt; then
		warn "это роутер: меню компьютера/сервера на нём обычно не нужно"
	fi
	mkdir -p "$(dirname "$(dev_file)")"
	echo "$1" >"$(dev_file)"
	say "Тип устройства: $(dev_label "$1") (сменить: gpx device или пункт меню)"
}

dev_label() {
	case "$1" in
	router) printf 'роутер (модем)' ;;
	pc) printf 'компьютер пользователя' ;;
	server) printf 'сервер-посредник (VPS или ПК с белым IP)' ;;
	*) printf 'не выбран' ;;
	esac
}

dev_choose() {
	ui_init
	ui_title "gpx $GPG_VERSION — что это за устройство?"
	_sug=pc
	is_openwrt && _sug=router
	say "  1) Роутер (модем GL.iNet)          — защита, обновления, туннель к серверу"
	say "  2) Компьютер пользователя          — заходить на роутеры по SSH, проверять связь"
	say "  3) Сервер-посредник                — VPS или ПК с белым IP: через него связываются все"
	say ""
	say "  Подсказка: похоже, это $(dev_label "$_sug")."
	ui_read "Выбор [1/2/3]:"
	case "$UI_IN" in
	1) dev_set router ;;
	2) dev_set pc ;;
	3) dev_set server ;;
	"") dev_set "$_sug" ;;
	*) return 1 ;;
	esac
}

# Entry point of the interactive mode.
menu_start() {
	[ -n "$(dev_get)" ] || dev_choose || return 0
	while :; do
		case "$(dev_get)" in
		router) menu_main ;;
		pc) menu_pc ;;
		server) menu_server ;;
		*) dev_choose || return 0; continue ;;
		esac
		[ "${GPX_SWITCH:-0}" = 1 ] || return 0 # menus set GPX_SWITCH=1 after a type change
		GPX_SWITCH=0
	done
}

menu_switch_device() {
	say "Сейчас: $(dev_label "$(dev_get)")"
	dev_choose && GPX_SWITCH=1
}
