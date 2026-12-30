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
	lock1_hook_install
}

# Re-open only what was open before gpguard (all, if unknown: old manual setup).
lock1_open() {
	_list=$(gcfg_get protect.reopen)
	[ -n "$_list" ] || _list=$(wan_forwardings)
	[ "$_list" = none ] && _list=""
	for s in $_list; do run uci set "firewall.$s.enabled=1"; done
	run uci commit firewall
	gcfg_set "protect.reopen="
	lock1_hook_remove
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

# gpx update: gpx before 0.9.4 installed the same rules without "-w". Replace only that exact file,
# without a firewall reload: the rules in force stay, the next reload uses the new file.
ks_refresh() {
	base_present || return 0
	cmp -s "$KS_SRC" "$KS_FILE" && return 0
	[ "$(sed 's/ -w 10//g; /^# -w: /d' "$KS_SRC")" = "$(cat "$KS_FILE")" ] || return 0
	backup_file "$KS_FILE"
	run cp "$KS_SRC" "$KS_FILE.new" && run chmod +x "$KS_FILE.new" && run mv "$KS_FILE.new" "$KS_FILE"
}

protect_on() {
	need_root
	if [ "$(goodpass_identity)" = primary ] && [ "$FORCE" != 1 ]; then
		die "$(t pr_1)"
	fi
	tunnel_up || warn "$(t pr_2)"
	say "$(t pr_3 "$KS_FILE")"
	confirm "$(t pr_4)" || return 1
	gcfg_set protect.lock2=1
	gcfg_del protect.lock1_until
	gcfg_del protect.lock2_until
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
	say "$(t pr_5)"
	warn "$(t pr_6)"
	confirm "$(t pr_7)" || return 1
	lock1_open
	base_remove
	gcfg_del protect.lock2
	gcfg_del protect.lock1_until
	gcfg_del protect.lock2_until
	run "$INITD/firewall" restart
	legacy_protect_report
}

# Older setups keep the same rules in other files: report, never touch.
legacy_protect_report() {
	if [ -f /etc/firewall.dns_lock ]; then
		info "$(t pr_8)"
	fi
	if grep -qE 'KS_FWD|mptun0' /etc/firewall.user 2>/dev/null; then
		info "$(t pr_9)"
	fi
}

ks_file_report() {
	if [ ! -f "$KS_FILE" ]; then
		bad "$(t pr_10 "$KS_FILE")"
	elif cmp -s "$KS_SRC" "$KS_FILE"; then
		ok "$(t pr_11 "$KS_FILE")"
	elif grep -q 'KS_FWD' "$KS_FILE" && ! grep -q 'gpguard.protect.lock2' "$KS_FILE"; then
		info "$(t pr_old "$KS_FILE")" # gpguard before 0.7: same rules, lock 2 not switchable yet
	else
		warn "$(t pr_12 "$KS_FILE")"
	fi
	if [ "$(uci -q get firewall.killswitch.path)" = "$KS_FILE" ]; then
		ok "$(t pr_13 "$KS_FILE")"
	else
		bad "$(t pr_14)"
	fi
}
