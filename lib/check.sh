# shellcheck shell=sh
# Read-only checks of the kill switch, based on what is really loaded.

check_tunnel() {
	if tunnel_up; then
		ok "$(t ck_1)"
		_exit=$(curl -s -m 10 --interface mptun0 https://ifconfig.me 2>/dev/null)
		info "$(t ck_2 "${_exit:-$(t ck_unknown)}")"
	else
		bad "$(t ck_3)"
	fi
}

check_lock1() {
	_n=0
	for s in $(wan_forwardings); do
		_n=$((_n + 1))
		if [ "$(uci -q get "firewall.$s.enabled")" = 0 ]; then
			ok "$(t ck_4 "$s")"
		else
			bad "$(t ck_5 "$s")"
		fi
	done
	[ "$_n" -gt 0 ] || ok "$(t ck_6)"
}

check_lock2() {
	if iptables -S KS_FWD 2>/dev/null | grep -q REJECT; then
		ok "$(t ck_7)"
	else
		bad "$(t ck_8)"
	fi
	if [ "$(iptables -S FORWARD 2>/dev/null | grep -c KS_FWD)" -ge 2 ]; then
		ok "$(t ck_9)"
	else
		bad "$(t ck_10)"
	fi
}

check_dns_ipv6_upnp() {
	if [ "$(iptables -t nat -S PREROUTING 2>/dev/null | grep -c 'to-ports 1553')" -ge 4 ]; then
		ok "$(t ck_11)"
	else
		bad "$(t ck_12)"
	fi
	if ip6tables -S FORWARD 2>/dev/null | grep -q 'br-+.*REJECT'; then
		ok "$(t ck_13)"
	else
		bad "$(t ck_14)"
	fi
	if pgrep miniupnpd >/dev/null 2>&1; then bad "$(t ck_15)"; else ok "$(t ck_16)"; fi
}

# lock 3 is optional: only checked when switched on
check_lock3() {
	if [ "$(lock3_state)" = off ]; then
		info "$(t lk_is_off 3)"
		check_lock_note 3
		return 0
	fi
	if iptables -S FORWARD 2>/dev/null | grep -q KS_DIR; then ok "$(t l3_fw_ok)"; else bad "$(t l3_fw_bad)"; fi
	if [ -f "$DIRECT_INIT" ]; then ok "$(t l3_svc_ok)"; else bad "$(t l3_svc_bad)"; fi
	if [ "$(direct_runtime)" = open ]; then ok "$(direct_now_text)"; else warn "$(direct_now_text)"; fi
}

# a lock switched off on purpose: say so (and when it comes back)
check_lock_note() {
	[ "$(lock_state "$1")" = off ] || return 0
	_l=$(lock_left "$1")
	if [ -n "$_l" ]; then info "$(t lk_is_off_for "$1" "$_l")"
	elif [ "$1" = 2 ] && [ "$(gcfg_get protect.lock2)" = 0 ]; then info "$(t lk_off_by_user 2)"; fi
	return 0
}

protect_status() {
	head1 "$(t ck_17)"
	_id=$(goodpass_identity)
	info "$(t ck_18 "$_id")"
	if [ "$_id" = primary ]; then
		info "$(t ck_19)"
	fi
	check_tunnel
	check_lock1
	check_lock_note 1
	check_lock2
	check_lock_note 2
	check_lock3
	check_dns_ipv6_upnp
	ks_file_report
	legacy_protect_report
}
