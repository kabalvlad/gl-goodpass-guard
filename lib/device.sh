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
	case "$1" in router | pc | server) ;; *) die "$(t dev_1)" ;; esac
	if [ "$1" = router ] && ! is_openwrt; then
		warn "$(t dev_2)"
	fi
	if [ "$1" != router ] && is_openwrt; then
		warn "$(t dev_3)"
	fi
	mkdir -p "$(dirname "$(dev_file)")"
	echo "$1" >"$(dev_file)"
	say "$(t dev_4 "$(dev_label "$1")")"
}

dev_label() {
	case "$1" in
	router) printf "$M_dev_5" ;;
	pc) printf "$M_dev_6" ;;
	server) printf "$M_dev_7" ;;
	*) printf "$M_dev_8" ;;
	esac
}

dev_choose() {
	ui_init
	ui_title "$(t dev_9 "$GPG_VERSION")"
	_sug=pc
	is_openwrt && _sug=router
	say "$(t dev_10)"
	say "$(t dev_11)"
	say "$(t dev_12)"
	say ""
	say "$(t dev_13 "$(dev_label "$_sug")")"
	ui_read "$(t dev_14)"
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
	[ -n "$GPX_LANG" ] || [ -n "$(lang_saved)" ] || lang_choose || return 0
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
	say "$(t dev_15 "$(dev_label "$(dev_get)")")"
	dev_choose && GPX_SWITCH=1
}
