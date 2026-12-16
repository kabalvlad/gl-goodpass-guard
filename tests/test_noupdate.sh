# shellcheck shell=sh
# Update block: on/off, boot restore, legacy /etc/noupdate.sh takeover.

test_noupdate_on_blocks_both_servers_and_saves_state() {
	gpg -y noupdate on >/dev/null
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "/fw.gl-inet.com/ /dl.gl-inet.com/"
	assert_eq "$(uci_get gpguard.noupdate.enabled)" 1
	grep -q "dnsmasq restart" "$MOCK_LOG" || fail "dnsmasq not restarted"
}

test_noupdate_on_twice_does_not_duplicate() {
	gpg -y noupdate on >/dev/null
	gpg -y noupdate on >/dev/null
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "/fw.gl-inet.com/ /dl.gl-inet.com/"
}

test_noupdate_off_keeps_foreign_entries() {
	uci add_list 'dhcp.@dnsmasq[0].address=/ads.example/'
	gpg -y noupdate on >/dev/null
	gpg -y noupdate off >/dev/null
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "/ads.example/"
	assert_eq "$(uci_get gpguard.noupdate.enabled)" 0
}

test_noupdate_status_reports_blocked_when_unreachable() {
	echo 1 >"$MOCK_OUT/curl.rc"
	echo 1 >"$MOCK_OUT/ping.rc"
	out=$(gpg noupdate status)
	assert_contains "$out" "обновления ЗАПРЕЩЕНЫ"
	assert_contains "$out" "no-address"
}

test_noupdate_status_reports_allowed_when_reachable() {
	skip_on_busybox nslookup
	printf 'Server: 127.0.0.1\nName: fw.gl-inet.com\nAddress: 1.2.3.4\n' >"$MOCK_OUT/nslookup"
	out=$(gpg noupdate status)
	assert_contains "$out" "обновления РАЗРЕШЕНЫ"
	assert_contains "$out" "resolves"
}

test_boot_does_nothing_on_fresh_install() {
	gpg boot
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "" "fresh install must not block"
}

test_boot_restores_block_when_wanted() {
	gpg -y noupdate on >/dev/null
	uci -q delete 'dhcp.@dnsmasq[0].address'
	gpg boot
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "/fw.gl-inet.com/ /dl.gl-inet.com/"
	case "$SHELL_UNDER_TEST" in *busybox*) return 0 ;; esac # builtin logger
	grep -q "logger -t gpguard" "$MOCK_LOG" || fail "boot restore not logged"
}

test_boot_respects_off() {
	gpg -y noupdate off >/dev/null
	gpg boot
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" ""
}

test_legacy_state_is_honoured_at_boot() {
	echo on >"$NU_LEGACY_STATE"
	gpg boot
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" "/fw.gl-inet.com/ /dl.gl-inet.com/"
}

test_migrate_takes_over_legacy_setup() {
	echo '#!/bin/sh' >"$NU_LEGACY_SCRIPT"
	echo off >"$NU_LEGACY_STATE"
	printf '#!/bin/sh\n(sleep 30; sh /etc/noupdate.sh boot) &\nexit 0\n' >"$RC_LOCAL"
	printf '%s\n%s\n' "$NU_LEGACY_SCRIPT" "$NU_LEGACY_STATE" >"$SYSUPGRADE_CONF"
	GPG_ROOT_COPY="$SB/root"
	mkdir -p "$GPG_ROOT_COPY" && cp -R "$REPO/gpguard" "$REPO/lib" "$REPO/files" "$REPO/lang" "$GPG_ROOT_COPY/"
	GPG_ROOT="$GPG_ROOT_COPY" $SHELL_UNDER_TEST "$GPG_ROOT_COPY/gpguard" -y migrate >/dev/null
	assert_eq "$(uci_get gpguard.noupdate.enabled)" 0
	assert_file_lacks "$RC_LOCAL" '(sleep 30; sh /etc/noupdate.sh boot) &'
	[ -f "$GPG_ROOT_COPY/legacy/noupdate.state" ] || fail "legacy state not moved"
	[ ! -f "$NU_LEGACY_SCRIPT" ] || fail "legacy script still in place"
	[ -s "$SYSUPGRADE_CONF" ] && fail "legacy files still in sysupgrade.conf"
	return 0
}

test_noupdate_dry_run_changes_nothing() {
	gpg -n noupdate on >/dev/null
	assert_eq "$(uci_get 'dhcp.@dnsmasq[0].address')" ""
	assert_eq "$(uci_get gpguard.noupdate.enabled)" ""
}

test_legacy_without_state_file_keeps_real_block() {
	echo '#!/bin/sh' >"$NU_LEGACY_SCRIPT"
	uci add_list 'dhcp.@dnsmasq[0].address=/fw.gl-inet.com/'
	uci add_list 'dhcp.@dnsmasq[0].address=/dl.gl-inet.com/'
	out=$(gpg noupdate status)
	assert_contains "$out" "после перезагрузки: запрещено"
}
