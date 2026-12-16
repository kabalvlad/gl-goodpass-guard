# shellcheck shell=sh
# Kill switch: lock 1 (no lan->wan), lock 2 (KS_FWD), DNS lock, IPv6 off, UPnP off.

KS_FILE=${KS_FILE:-/etc/firewall.killswitch}
KS_SRC="$GPG_ROOT/files/firewall.killswitch"

# All forwarding sections (anonymous @forwarding[N] or named) with dest=wan.
wan_forwardings() {
	for s in $(uci show firewall 2>/dev/null | sed -n "s/^firewall\.\([^.=]*\)\.dest='wan'$/\1/p"); do
		[ "$(uci -q get "firewall.$s")" = forwarding ] && echo "$s"
	done
}

# Close lock 1 and remember which forwardings were open before.
lock1_close() {
	_open=""
	for s in $(wan_forwardings); do
		[ "$(uci -q get "firewall.$s.enabled")" = 0 ] || _open="$_open $s"
		run uci set "firewall.$s.enabled=0"
	done
	run uci commit firewall
	_open=${_open# }
	[ -n "$(gcfg_get protect.reopen)" ] || gcfg_set "protect.reopen=${_open:-none}"
}

# Re-open only what was open before gpguard (all, if unknown: old manual setup).
lock1_open() {
	_list=$(gcfg_get protect.reopen)
	[ -n "$_list" ] || _list=$(wan_forwardings)
	[ "$_list" = none ] && _list=""
	for s in $_list; do run uci set "firewall.$s.enabled=1"; done
	run uci commit firewall
	gcfg_set "protect.reopen="
}

ipv6_off() {
	run uci set network.wan.ipv6='0'
	for n in wan6 wwan6 tethering6; do
		uci -q get "network.$n" >/dev/null && run uci set "network.$n.disabled=1"
	done
	for z in lan guest iot; do
		uci -q get "dhcp.$z" >/dev/null || continue
		run uci set "dhcp.$z.ra=disabled"
		run uci set "dhcp.$z.dhcpv6=disabled"
		run uci set "dhcp.$z.ndp=disabled"
	done
	run uci commit network
	run uci commit dhcp
}

upnp_off() {
	if uci -q get upnpd.config >/dev/null; then
		run uci set upnpd.config.enabled='0'
		run uci set upnpd.config.enable_upnp='0'
		run uci set upnpd.config.enable_natpmp='0'
		run uci commit upnpd
	fi
	[ -x "$INITD/miniupnpd" ] || return 0
	run "$INITD/miniupnpd" stop
	run "$INITD/miniupnpd" disable
}

ks_install() {
	if [ -f "$KS_FILE" ] && ! cmp -s "$KS_SRC" "$KS_FILE"; then backup_file "$KS_FILE"; fi
	run cp "$KS_SRC" "$KS_FILE"
	run chmod +x "$KS_FILE"
	run uci set firewall.killswitch=include
	run uci set "firewall.killswitch.path=$KS_FILE"
	run uci set firewall.killswitch.type='script'
	run uci set firewall.killswitch.reload='1'
	run uci commit firewall
	keep_on_upgrade "$KS_FILE"
}

protect_on() {
	need_root
	if [ "$(goodpass_identity)" = primary ] && [ "$FORCE" != 1 ]; then
		die "этот роутер — НОДА GoodPass (primary). Kill switch ставится только на клиента. Обойти: --force"
	fi
	tunnel_up || warn "туннель mptun0 сейчас НЕ поднят: после включения у устройств пропадёт интернет, пока GoodPass не заработает"
	say "Будет: закрыт прямой выход lan->wan, выключены IPv6 и UPnP, установлен $KS_FILE (замок 2 + DNS-замок)."
	confirm "Включить защиту?" || return 1
	lock1_close
	ipv6_off
	upnp_off
	ks_install
	run "$INITD/network" reload
	run "$INITD/firewall" reload
	[ "$DRY" = 1 ] || sleep 3
	protect_status
}

protect_off() {
	need_root
	say "Будет: снят замок 2 и DNS-замок, открыт прямой выход lan->wan. IPv6 и UPnP останутся выключенными."
	warn "после этого устройства смогут выходить в интернет МИМО туннеля"
	confirm "Выключить защиту?" || return 1
	run uci -q delete firewall.killswitch
	lock1_open
	backup_file "$KS_FILE"
	run rm -f "$KS_FILE"
	remove_line "$SYSUPGRADE_CONF" "$KS_FILE"
	run "$INITD/firewall" restart
	legacy_protect_report
}

# Older setups keep the same rules in other files: report, never touch.
legacy_protect_report() {
	if [ -f /etc/firewall.dns_lock ]; then
		info "найден старый файл /etc/firewall.dns_lock (DNS-замок старой версии)"
	fi
	if grep -qE 'KS_FWD|mptun0' /etc/firewall.user 2>/dev/null; then
		info "в /etc/firewall.user есть правила KS_FWD/mptun0 (старая версия настройки)"
	fi
}

ks_file_report() {
	if [ ! -f "$KS_FILE" ]; then
		bad "файл $KS_FILE отсутствует"
	elif cmp -s "$KS_SRC" "$KS_FILE"; then
		ok "файл $KS_FILE совпадает с версией gpguard"
	else
		warn "файл $KS_FILE есть, но отличается от версии gpguard (своя правка?)"
	fi
	if [ "$(uci -q get firewall.killswitch.path)" = "$KS_FILE" ]; then
		ok "автозапуск: firewall.killswitch -> $KS_FILE"
	else
		bad "автозапуск firewall.killswitch не настроен"
	fi
}
