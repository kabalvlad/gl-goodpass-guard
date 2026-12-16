# shellcheck shell=sh
# Helpers: idempotent file edits, boot hook, CLI basics.

test_ensure_line_is_idempotent() {
	. "$REPO/lib/common.sh"
	ensure_line "$SB/f" "/etc/a"
	ensure_line "$SB/f" "/etc/a"
	assert_eq "$(grep -c . "$SB/f")" 1 "line added twice"
}

test_remove_line_removes_only_exact_match() {
	. "$REPO/lib/common.sh"
	printf '/etc/a\n/etc/ab\n' >"$SB/f"
	remove_line "$SB/f" "/etc/a"
	assert_file_lacks "$SB/f" "/etc/a"
	assert_file_has "$SB/f" "/etc/ab"
}

test_rc_hook_goes_before_exit_0_once() {
	. "$REPO/lib/common.sh"
	rc_hook_install
	rc_hook_install
	assert_eq "$(grep -cxF "$RC_HOOK" "$RC_LOCAL")" 1 "hook count"
	assert_eq "$(tail -1 "$RC_LOCAL")" "exit 0" "exit 0 must stay last"
	assert_file_has "$RC_LOCAL" "# custom"
}

test_rc_hook_appended_when_no_exit_0() {
	. "$REPO/lib/common.sh"
	printf '#!/bin/sh\n' >"$RC_LOCAL"
	rc_hook_install
	assert_eq "$(tail -1 "$RC_LOCAL")" "$RC_HOOK"
}

test_dry_run_does_not_touch_files() {
	. "$REPO/lib/common.sh"
	DRY=1
	out=$(ensure_line "$SB/f" "x"; rc_hook_install)
	[ ! -e "$SB/f" ] || fail "file created in dry-run"
	assert_contains "$out" "DRY"
	assert_file_lacks "$RC_LOCAL" "$RC_HOOK"
}

test_cli_help_and_unknown_command() {
	out=$(gpg help) || fail "help must exit 0"
	assert_contains "$out" "gpx noupdate on|off|status"
	gpg nonsense >/dev/null 2>&1 && fail "unknown command must fail"
	gpg protect bogus >/dev/null 2>&1 && fail "unknown action must fail"
	assert_eq "$(gpg version)" "gpx 0.6.4"
}

test_status_runs_on_empty_router() {
	out=$(gpg status) || fail "status must exit 0"
	assert_contains "$out" "=== Защита (kill switch) ==="
	assert_contains "$out" "=== Запрет обновлений ==="
	assert_contains "$out" "=== Роль GoodPass ==="
	assert_contains "$out" "=== SSH-связь (обратный туннель) ==="
}

# OpenWrt busybox is built without character classes: tr -d '[:space:]' deletes
# the letters s,p,a,c,e (secondary -> ondry). Keep classes out of the code.
test_no_character_classes_for_busybox() {
	hits=$(grep -n '\[:[a-z]*:\]' "$REPO/gpguard" "$REPO"/lib/*.sh "$REPO/hub/gpx-hub" "$REPO"/files/* "$REPO/install.sh")
	[ -z "$hits" ] || fail "character class found (breaks on OpenWrt busybox): $hits"
}

test_role_secondary_is_read_whole() {
	printf 'secondary\n' >"$MOCK_OUT/mptun_tools"
	assert_contains "$(gpg status 2>&1)" "secondary"
}
