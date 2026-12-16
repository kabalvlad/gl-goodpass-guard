# shellcheck shell=sh
# Block/unblock firmware & package update servers via dnsmasq (router's own DNS).

NU_LIST=${NU_LIST:-"fw.gl-inet.com dl.gl-inet.com"}
NU_LEGACY_SCRIPT=${NU_LEGACY_SCRIPT:-/etc/noupdate.sh}
NU_LEGACY_STATE=${NU_LEGACY_STATE:-/etc/noupdate.state}
NU_LEGACY_HOOK='(sleep 30; sh /etc/noupdate.sh boot) &'

nu_listed() {
	uci -q get 'dhcp.@dnsmasq[0].address' 2>/dev/null | tr ' ' '\n' | grep -qxF "/$1/"
}

nu_all_listed() {
	for d in $NU_LIST; do nu_listed "$d" || return 1; done
	return 0
}

# Saved wish: gpguard config first, then the old /etc/noupdate.state.
# Default 0: installing gpguard alone never turns the block on.
nu_wanted() {
	_w=$(gcfg_get noupdate.enabled)
	if [ -z "$_w" ] && [ -f "$NU_LEGACY_STATE" ]; then
		[ "$(cat "$NU_LEGACY_STATE")" = off ] && _w=0 || _w=1
	fi
	if [ -z "$_w" ] && [ -f "$NU_LEGACY_SCRIPT" ] && nu_all_listed; then _w=1; fi
	echo "${_w:-0}"
}

nu_apply() { # $1 = on | off
	for d in $NU_LIST; do
		run uci -q del_list "dhcp.@dnsmasq[0].address=/$d/"
		[ "$1" = on ] && run uci add_list "dhcp.@dnsmasq[0].address=/$d/"
	done
	run uci commit dhcp
	run "$INITD/dnsmasq" restart
	[ "$DRY" = 1 ] || sleep 2
}

noupdate_set() { # $1 = on | off
	need_root
	nu_apply "$1"
	if [ "$1" = on ]; then gcfg_set noupdate.enabled=1; else gcfg_set noupdate.enabled=0; fi
	# keep the old script (if any) in sync, so it will not undo our choice at boot
	if [ -f "$NU_LEGACY_STATE" ]; then
		[ "$DRY" = 1 ] || echo "$1" >"$NU_LEGACY_STATE"
	fi
	noupdate_status
}

nu_probe() { # prints one line, returns 0 if the server is reachable
	_open=1
	if nslookup "$1" 127.0.0.1 2>/dev/null | grep -q '^Name:'; then _r=resolves; _open=0; else _r=no-address; fi
	if ping -c 1 -W 2 "$1" >/dev/null 2>&1; then _p=ping-OK; else _p=ping-FAIL; fi
	if curl -s -o /dev/null -m 8 "https://$1/" 2>/dev/null; then _h=https-OK; _open=0; else _h=https-FAIL; fi
	printf '      %-16s %-11s %-10s %s\n' "$1" "$_r" "$_p" "$_h"
	return $_open
}

noupdate_status() {
	head1 "Запрет обновлений"
	_reach=0
	for d in $NU_LIST; do nu_probe "$d" && _reach=1; done
	if nu_all_listed; then info "запрет в /etc/config/dhcp: есть"; else info "запрет в /etc/config/dhcp: нет"; fi
	[ "$(nu_wanted)" = 1 ] && info "после перезагрузки: запрещено" || info "после перезагрузки: разрешено"
	if [ "$_reach" = 0 ]; then ok "обновления ЗАПРЕЩЕНЫ (серверы недоступны)"; else ok "обновления РАЗРЕШЕНЫ (серверы доступны)"; fi
	if [ -f "$NU_LEGACY_SCRIPT" ] || grep -qxF "$NU_LEGACY_HOOK" "$RC_LOCAL" 2>/dev/null; then
		info "найден старый /etc/noupdate.sh: можно перейти на gpguard командой 'gpguard migrate'"
	fi
}

# Called at boot: restore the block if something removed it.
noupdate_boot() {
	[ "$(nu_wanted)" = 1 ] || return 0
	nu_all_listed && return 0
	nu_apply on
	logger -t gpguard "update block re-applied at boot"
}

# Take over an old /etc/noupdate.sh setup.
noupdate_migrate() {
	need_root
	if [ ! -f "$NU_LEGACY_SCRIPT" ] && ! grep -qxF "$NU_LEGACY_HOOK" "$RC_LOCAL" 2>/dev/null; then
		say "старого /etc/noupdate.sh нет, переносить нечего"
		return 0
	fi
	_w=$(nu_wanted)
	say "Будет: состояние ($([ "$_w" = 1 ] && echo запрещено || echo разрешено)) перенесено в gpguard,"
	say "строка старого скрипта убрана из rc.local, файлы перенесены в $GPG_ROOT/legacy/."
	confirm "Перенести?" || return 1
	gcfg_set "noupdate.enabled=$_w"
	backup_file "$RC_LOCAL"
	remove_line "$RC_LOCAL" "$NU_LEGACY_HOOK"
	run mkdir -p "$GPG_ROOT/legacy"
	for f in "$NU_LEGACY_SCRIPT" "$NU_LEGACY_STATE"; do
		[ -f "$f" ] || continue
		run mv "$f" "$GPG_ROOT/legacy/"
		remove_line "$SYSUPGRADE_CONF" "$f"
	done
	say "Готово. Дальше: gpguard noupdate on|off|status"
}
