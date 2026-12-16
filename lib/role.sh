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
	head1 "Роль GoodPass"
	info "модель: $(role_model), прошивка: $(cat /etc/glversion 2>/dev/null || echo ?)"
	info "роль сейчас: $(goodpass_identity)  (primary = нода, secondary = клиент)"
	if [ ! -f "$MPTUN_TOOLS" ]; then
		info "$MPTUN_TOOLS нет: GoodPass на этой прошивке не установлен"
		return 0
	fi
	if role_patched; then ok "mptun_tools изменён (правка gpguard или ручная)"; else info "mptun_tools заводской"; fi
	[ -f "$MPTUN_TOOLS.bak" ] && info "резервная копия: $MPTUN_TOOLS.bak"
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
	[ "$_m" != unknown ] || die "не удалось определить модель роутера ($HW_MODEL_FILE)"
	[ -f "$MPTUN_TOOLS" ] || die "$MPTUN_TOOLS не найден"
	grep -q "$ROLE_ANCHOR" "$MPTUN_TOOLS" || die "в mptun_tools нет списка '$ROLE_ANCHOR': прошивка изменилась, править вслепую не буду"
	if role_in_list "$_m" || grep -q "$_m|$ROLE_ANCHOR" "$MPTUN_TOOLS"; then
		say "модель $_m уже в списке нод"
	else
		say "Будет: модель $_m добавлена в список нод GoodPass (копия: $MPTUN_TOOLS.bak)."
		warn "делается только ДО настройки GoodPass. Не копируйте net_id с другой ноды."
		confirm "Сделать роутер нодой?" || return 1
		role_backup
		run sed -i "s/$ROLE_ANCHOR/$_m|$ROLE_ANCHOR/" "$MPTUN_TOOLS"
	fi
	say "Теперь: GUI -> GoodPass, пройти настройку заново. Ожидается роль primary:"
	role_status
}

role_client() {
	need_root
	_m=$(role_model)
	[ "$_m" != unknown ] || die "не удалось определить модель роутера ($HW_MODEL_FILE)"
	[ -f "$MPTUN_TOOLS" ] || die "$MPTUN_TOOLS не найден"
	role_in_list "$_m" || { say "модели $_m нет в списке нод: роль клиента и так по умолчанию"; return 0; }
	say "Будет: модель $_m убрана из списка нод (копия: $MPTUN_TOOLS.bak). На железе этот вариант не проверялся."
	confirm "Сделать роутер клиентом?" || return 1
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
		die "нет ни $MPTUN_TOOLS.bak, ни $MPTUN_ROM"
	fi
	say "Будет: $MPTUN_TOOLS восстановлен из $_src."
	confirm "Восстановить?" || return 1
	run cp -p "$_src" "$MPTUN_TOOLS"
	role_status
}
