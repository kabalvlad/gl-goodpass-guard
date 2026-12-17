# shellcheck shell=sh
# Common helpers for gpguard. POSIX sh / busybox ash.

GPG_VERSION="0.7.2"

# Paths are overridable so tests can run against a fake root.
GPG_ROOT=${GPG_ROOT:-/etc/gpguard}
GPG_BIN_LINK=${GPG_BIN_LINK:-/usr/bin/gpguard}
SYSUPGRADE_CONF=${SYSUPGRADE_CONF:-/etc/sysupgrade.conf}
RC_LOCAL=${RC_LOCAL:-/etc/rc.local}
INITD=${INITD:-/etc/init.d}
UCI_CONF_DIR=${UCI_CONF_DIR:-/etc/config}

DRY=${DRY:-0}
ASSUME_YES=${ASSUME_YES:-0}
FORCE=${FORCE:-0}
GPG_FAILS=0

RC_HOOK='[ -x /etc/gpguard/gpguard ] && /etc/gpguard/gpguard boot >/dev/null 2>&1 &'

say()  { printf '%s\n' "$*"; }
head1() { printf '\n=== %s ===\n' "$*"; }
ok()   { printf 'OK    %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; GPG_FAILS=$((GPG_FAILS + 1)); }
info() { printf '      %s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*"; }
die()  { printf 'ERROR %s\n' "$*" >&2; exit 1; }

# Run a command, or only print it in --dry-run mode.
run() {
	if [ "$DRY" = 1 ]; then
		printf 'DRY   %s\n' "$*"
		return 0
	fi
	"$@"
}

# Ask y/N. Auto-yes with -y; in --dry-run nothing is changed anyway.
confirm() {
	[ "$ASSUME_YES" = 1 ] && return 0
	[ "$DRY" = 1 ] && return 0
	printf '%s [y/N] ' "$1"
	answer=""
	read -r answer || answer="" # no input -> cancel
	case "$answer" in y | Y | yes | YES | д | Д | да | Да | s | S | sí | si | Sí | 是 | 好) return 0 ;; esac
	say "$(t cm_1)"
	return 1
}

need_root() {
	[ "$DRY" = 1 ] && return 0
	# GPG_UID: test hook (busybox may run its builtin "id" instead of a mock)
	[ "${GPG_UID:-$(id -u 2>/dev/null)}" = 0 ] || die "$(t cm_2)"
}

have() { command -v "$1" >/dev/null 2>&1; }

# Append a line to a file once (idempotent).
ensure_line() {
	_file=$1
	_line=$2
	grep -qxF "$_line" "$_file" 2>/dev/null && return 0
	if [ "$DRY" = 1 ]; then
		printf 'DRY   add to %s: %s\n' "$_file" "$_line"
		return 0
	fi
	printf '%s\n' "$_line" >>"$_file"
}

# Remove every exact occurrence of a line from a file.
remove_line() {
	_file=$1
	_line=$2
	grep -qxF "$_line" "$_file" 2>/dev/null || return 0
	if [ "$DRY" = 1 ]; then
		printf 'DRY   remove from %s: %s\n' "$_file" "$_line"
		return 0
	fi
	grep -vxF "$_line" "$_file" >"$_file.gpg.tmp"
	cat "$_file.gpg.tmp" >"$_file"
	rm -f "$_file.gpg.tmp"
}

# Make a file survive a firmware upgrade with "keep settings".
keep_on_upgrade() { ensure_line "$SYSUPGRADE_CONF" "$1"; }

# Insert the boot hook into rc.local before "exit 0".
rc_hook_install() {
	grep -qxF "$RC_HOOK" "$RC_LOCAL" 2>/dev/null && return 0
	if [ "$DRY" = 1 ]; then
		printf 'DRY   add boot hook to %s\n' "$RC_LOCAL"
		return 0
	fi
	[ -f "$RC_LOCAL" ] || printf '#!/bin/sh\nexit 0\n' >"$RC_LOCAL"
	if grep -q '^exit 0' "$RC_LOCAL"; then
		awk -v hook="$RC_HOOK" '/^exit 0/ && !done { print hook; done = 1 } { print }' \
			"$RC_LOCAL" >"$RC_LOCAL.gpg.tmp"
		cat "$RC_LOCAL.gpg.tmp" >"$RC_LOCAL"
		rm -f "$RC_LOCAL.gpg.tmp"
	else
		printf '%s\n' "$RC_HOOK" >>"$RC_LOCAL"
	fi
}

rc_hook_present() { grep -qxF "$RC_HOOK" "$RC_LOCAL" 2>/dev/null; }

# Backup a file once per day: FILE.gpg-YYYYMMDD
backup_file() {
	[ -f "$1" ] || return 0
	_bak="$1.gpg-$(date +%Y%m%d)"
	[ -f "$_bak" ] && return 0
	run cp -p "$1" "$_bak"
}

# gpguard's own uci config (/etc/config/gpguard).
gcfg_get() { uci -q get "gpguard.$1" 2>/dev/null; }
gcfg_set() {
	[ "$DRY" = 1 ] && { printf 'DRY   uci set gpguard.%s\n' "$1"; return 0; }
	[ -f "$UCI_CONF_DIR/gpguard" ] || : >"$UCI_CONF_DIR/gpguard"
	_sec=${1%%.*}
	uci -q get "gpguard.$_sec" >/dev/null || uci set "gpguard.$_sec=module"
	uci set "gpguard.$1"
	uci commit gpguard
}

gcfg_del() {
	[ "$DRY" = 1 ] && { printf 'DRY   uci delete gpguard.%s\n' "$1"; return 0; }
	uci -q delete "gpguard.$1" && uci commit gpguard
	return 0
}

tunnel_up() { ip link show mptun0 2>/dev/null | grep -q '[<,]UP[,>]'; }

goodpass_identity() {
	have mptun_tools || { echo "unknown"; return 0; }
	mptun_tools get_IPRB_identity 2>/dev/null | tr -d ' \t\r\n' | grep . || echo "unknown"
}
