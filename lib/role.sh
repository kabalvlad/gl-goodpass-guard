# shellcheck shell=sh
# GoodPass role: firmware hardcodes which models may be a node (primary).
# Patch /usr/bin/mptun_tools to change it, keep a backup, allow rollback.

MPTUN_TOOLS=${MPTUN_TOOLS:-/usr/bin/mptun_tools}
MPTUN_ROM=${MPTUN_ROM:-/rom/usr/bin/mptun_tools}
HW_MODEL_FILE=${HW_MODEL_FILE:-/proc/gl-hw-info/model}
ROLE_ANCHOR='mt6000|be9300' # known part of the primary list (fw 4.11.1)

role_model() {
	_mm=$(tr -d '[:space:]' <"$HW_MODEL_FILE" 2>/dev/null)
	case "$_mm" in "" | *[!a-z0-9_-]*) echo unknown ;; *) echo "$_mm" ;; esac
}

# Is the model a whole item of the "a|b|c)" node list?
role_in_list() { grep -qE "(^|[^a-z0-9])$1\|" "$MPTUN_TOOLS"; }

role_patched() {
	[ -f "$MPTUN_ROM" ] || return 1
	! cmp -s "$MPTUN_TOOLS" "$MPTUN_ROM"
}

role_status() {
	head1 "$(t rl_1)"
	info "$(t rl_2 "$(role_model)" "$(cat /etc/glversion 2>/dev/null || echo ?)")"
	info "$(t rl_3 "$(goodpass_identity)")"
	if [ ! -f "$MPTUN_TOOLS" ]; then
		info "$(t rl_4 "$MPTUN_TOOLS")"
		return 0
	fi
	if role_patched; then ok "$(t rl_5)"; else info "$(t rl_6)"; fi
	[ -f "$MPTUN_TOOLS.bak" ] && info "$(t rl_7 "$MPTUN_TOOLS")"
	_cfg=$(uci -q show mptun 2>/dev/null | grep -E 'service_mode|IPRB' | head -3)
	[ -n "$_cfg" ] && printf '%s\n' "$_cfg" | sed 's/^/      /'
	return 0
}

role_backup() {
	[ -f "$MPTUN_TOOLS.bak" ] || run cp -p "$MPTUN_TOOLS" "$MPTUN_TOOLS.bak"
}

role_node() {
	need_root
	_m=$(role_model)
	[ "$_m" != unknown ] || die "$(t rl_8 "$HW_MODEL_FILE")"
	[ -f "$MPTUN_TOOLS" ] || die "$(t rl_9 "$MPTUN_TOOLS")"
	grep -q "$ROLE_ANCHOR" "$MPTUN_TOOLS" || die "$(t rl_10 "$ROLE_ANCHOR")"
	if role_in_list "$_m" || grep -q "$_m|$ROLE_ANCHOR" "$MPTUN_TOOLS"; then
		say "$(t rl_11 "$_m")"
	else
		say "$(t rl_12 "$_m" "$MPTUN_TOOLS")"
		warn "$(t rl_13)"
		confirm "$(t rl_14)" || return 1
		role_backup
		run sed -i "s/$ROLE_ANCHOR/$_m|$ROLE_ANCHOR/" "$MPTUN_TOOLS"
	fi
	say "$(t rl_15)"
	role_status
}

role_client() {
	need_root
	_m=$(role_model)
	[ "$_m" != unknown ] || die "$(t rl_8 "$HW_MODEL_FILE")"
	[ -f "$MPTUN_TOOLS" ] || die "$(t rl_9 "$MPTUN_TOOLS")"
	role_in_list "$_m" || { say "$(t rl_16 "$_m")"; return 0; }
	say "$(t rl_17 "$_m" "$MPTUN_TOOLS")"
	confirm "$(t rl_18)" || return 1
	role_backup
	run sed -i -E "s/(^|[^a-z0-9])$_m\|/\1/" "$MPTUN_TOOLS"
	role_status
}

role_restore() {
	need_root
	if [ -f "$MPTUN_TOOLS.bak" ]; then
		_src="$MPTUN_TOOLS.bak"
	elif [ -f "$MPTUN_ROM" ]; then
		_src="$MPTUN_ROM"
	else
		die "$(t rl_19 "$MPTUN_TOOLS" "$MPTUN_ROM")"
	fi
	say "$(t rl_20 "$MPTUN_TOOLS" "$_src")"
	confirm "$(t rl_21)" || return 1
	run cp -p "$_src" "$MPTUN_TOOLS"
	role_status
}
