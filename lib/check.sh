# shellcheck shell=sh
# Read-only checks of the kill switch, based on what is really loaded.

check_tunnel() {
	if tunnel_up; then
		ok "туннель mptun0 поднят"
		_exit=$(curl -s -m 10 --interface mptun0 https://ifconfig.me 2>/dev/null)
		info "IP выхода через ноду: ${_exit:-не удалось узнать}"
	else
		bad "туннель mptun0 НЕ поднят"
	fi
}

check_lock1() {
	_n=0
	for s in $(wan_forwardings); do
		_n=$((_n + 1))
		if [ "$(uci -q get "firewall.$s.enabled")" = 0 ]; then
			ok "замок 1: $s ->wan выключен"
		else
			bad "замок 1: $s ->wan ВКЛЮЧЁН (прямой выход открыт)"
		fi
	done
	[ "$_n" -gt 0 ] || ok "замок 1: правил lan->wan нет"
}

check_lock2() {
	if iptables -S KS_FWD 2>/dev/null | grep -q REJECT; then
		ok "замок 2: цепочка KS_FWD загружена"
	else
		bad "замок 2: KS_FWD НЕ загружен"
	fi
	if [ "$(iptables -S FORWARD 2>/dev/null | grep -c KS_FWD)" -ge 2 ]; then
		ok "замок 2: подключён к br-+ и wgserver"
	else
		bad "замок 2: НЕ подключён к FORWARD"
	fi
}

check_dns_ipv6_upnp() {
	if [ "$(iptables -t nat -S PREROUTING 2>/dev/null | grep -c 'to-ports 1553')" -ge 4 ]; then
		ok "DNS-замок: все DNS клиентов -> 1553"
	else
		bad "DNS-замок НЕ загружен"
	fi
	if ip6tables -S FORWARD 2>/dev/null | grep -q 'br-+.*REJECT'; then
		ok "IPv6 клиентам закрыт"
	else
		bad "IPv6 клиентам НЕ закрыт"
	fi
	if pgrep miniupnpd >/dev/null 2>&1; then bad "UPnP работает"; else ok "UPnP выключен"; fi
}

protect_status() {
	head1 "Защита (kill switch)"
	_id=$(goodpass_identity)
	info "роль GoodPass: $_id"
	if [ "$_id" = primary ]; then
		info "это нода: kill switch на ноде не нужен, проверки ниже можно не учитывать"
	fi
	check_tunnel
	check_lock1
	check_lock2
	check_dns_ipv6_upnp
	ks_file_report
	legacy_protect_report
}
