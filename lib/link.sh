# shellcheck shell=sh
# Reverse SSH tunnel router -> jump host, so the router (and other routers)
# can be reached by SSH through a PC with a public IP or a VPS.

LINK_KEY=${LINK_KEY:-$GPG_ROOT/id_dropbear}
LINK_INIT="$INITD/gpguard-link"
DROPBEAR_AUTH=${DROPBEAR_AUTH:-/etc/dropbear/authorized_keys}
LINK_LOCAL_BASE=10000 # "gpguard link ssh P" uses local port P+10000
LINK_SECS="link link2" # up to two meeting servers (e.g. the user PC and a VPS), one tunnel each

link_pubkey() { dropbearkey -y -f "$LINK_KEY" 2>/dev/null | grep -E '^(ssh-|ecdsa-)'; }

link_key_ensure() {
	[ -f "$LINK_KEY" ] && return 0
	need_root
	run dropbearkey -t ed25519 -f "$LINK_KEY" >/dev/null 2>&1 ||
		run dropbearkey -t rsa -s 2048 -f "$LINK_KEY" >/dev/null || die "не удалось создать ключ"
}

link_key() {
	link_key_ensure
	[ "$DRY" = 1 ] && return 0
	say "Публичный ключ этого роутера:"
	link_pubkey
	_rp=$(gcfg_get link.rport)
	say ""
	say "На точку встречи (ПК/VPS) добавьте строку ниже в файл ключей туннеля (по умолчанию /etc/ssh/rtunnel_keys)."
	say "Префикс разрешает этому ключу держать туннель только на своём порту:"
	say "restrict,port-forwarding,permitlisten=\"${_rp:-ПОРТ}\",permitopen=\"127.0.0.1:*\" $(link_pubkey)"
}

# gpguard link setup HOST[:PORT] RPORT [USER]
link_setup() {
	[ -n "$1" ] && [ -n "$2" ] || die "использование: gpguard link setup ХОСТ[:ПОРТ] УДАЛЁННЫЙ_ПОРТ [ПОЛЬЗОВАТЕЛЬ]"
	_host=${1%%:*}
	_port=22
	case "$1" in *:*) _port=${1##*:} ;; esac
	case "$_port$2" in *[!0-9]*) die "порты должны быть числами" ;; esac
	need_root
	say "Будет: туннель к $_host:$_port (пользователь ${3:-rtunnel}), на точке встречи порт $2."
	confirm "Сохранить настройку?" || return 1
	gcfg_set "link.host=$_host"
	gcfg_set "link.port=$_port"
	gcfg_set "link.rport=$2"
	gcfg_set "link.user=${3:-rtunnel}"
	link_key
	say ""
	say "Дальше: добавьте ключ на сервер, затем gpx link on"
}

valid_name() { case "$1" in "" | *[!a-z0-9-]* | -*) return 1 ;; esac; [ ${#1} -le 32 ]; }
valid_port() { case "$1" in "" | *[!0-9]*) return 1 ;; esac; [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }

# Step 1: print a one-line request to paste into "gpx-hub add".
link_join_request() { # NAME HOST[:PORT]
	valid_name "$1" || die "имя: латинские буквы, цифры и '-', до 32 символов (например tbilisi)"
	[ -n "$2" ] || die "нужен адрес сервера gpx-hub"
	_hp=22
	case "$2" in *:*) _hp=${2##*:} ;; esac
	valid_port "$_hp" || die "порт ssh сервера должен быть числом"
	need_root
	link_key_ensure
	gcfg_set "link.name=$1"
	gcfg_set "link.host=${2%%:*}"
	gcfg_set "link.port=$_hp"
	[ "$DRY" = 1 ] && return 0
	say "Скопируйте строку ниже ЦЕЛИКОМ и вставьте на сервере: gpx-hub -> «Добавить роутер»"
	say ""
	say "GPX-JOIN v1 $1 $(link_pubkey | awk '{print $1, $2}')"
	say ""
	say "Сервер выдаст ответ GPX-OK ... — вставьте его здесь (меню 4 -> шаг 2 или: gpx link answer 'GPX-OK ...')."
}

# Step 2: one or two answers on one line (two when the PC registered the router on
# both its own hub and the VPS): GPX-OK v1 NAME HOST PORT USER RPORT [GPX-OK v1 ...]
link_join_answer() {
	set -f
	# shellcheck disable=SC2086 # split the pasted line into fields on purpose
	set -- $1
	set +f
	_plan="" _cnt=0
	while [ $# -gt 0 ]; do
		[ "$1" = GPX-OK ] && [ "${2:-}" = v1 ] && [ $# -ge 7 ] || die "это не ответ сервера (нужна строка: GPX-OK v1 ...)"
		valid_name "$3" || die "в ответе неверное имя"
		safe_hostname "$4" || die "в ответе неверный адрес сервера"
		valid_port "$5" && valid_port "$7" || die "в ответе неверный порт"
		valid_name "$6" || die "в ответе неверный пользователь"
		_cnt=$((_cnt + 1))
		[ "$_cnt" -le 2 ] || die "больше двух серверов не поддерживается"
		_plan="$_plan$3 $4 $5 $6 $7
"
		shift 7
	done
	_mine=$(gcfg_get link.name)
	_new=$(printf '%s' "$_plan" | awk 'NR==1{print $1}')
	[ -z "$_mine" ] || [ "$_mine" = "$_new" ] || warn "ответ для '$_new', а этот роутер назван '$_mine'"
	need_root
	printf '%s' "$_plan" | while read -r _n _h _p _u _r; do
		say "Будет: постоянный туннель к $_h:$_p (пользователь $_u), там этот роутер = '$_n', порт $_r."
	done
	confirm "Сохранить и включить?" || return 1
	_first=1
	printf '%s' "$_plan" | {
		while read -r _n _h _p _u _r; do
			# _slot, not _sec: gcfg_set uses _sec itself
			if [ "$_cnt" = 2 ]; then
				if [ "$_first" = 1 ]; then _slot="link"; else _slot="link2"; fi
			else
				_slot=$(link_slot_for "$_h")
			fi
			_first=0
			gcfg_set "$_slot.host=$_h"
			gcfg_set "$_slot.port=$_p"
			gcfg_set "$_slot.user=$_u"
			gcfg_set "$_slot.rport=$_r"
			gcfg_set "link.name=$_n"
		done
	}
	link_start
}

safe_hostname() { case "$1" in "" | *[!A-Za-z0-9.-]* | -*) return 1 ;; esac; }

# Where to store an answer for HOST: the slot that already has this host,
# else a free one, else the second slot (the first stays as it was).
link_slot_for() {
	for _s in $LINK_SECS; do [ "$(gcfg_get "$_s.host")" = "$1" ] && { echo "$_s"; return; }; done
	for _s in $LINK_SECS; do [ -z "$(gcfg_get "$_s.rport")" ] && { echo "$_s"; return; }; done
	echo link2
}

# configured slots (host and remote port known)
link_slots() { for _s in $LINK_SECS; do [ -n "$(gcfg_get "$_s.host")" ] && [ -n "$(gcfg_get "$_s.rport")" ] && echo "$_s"; done; }

link_install_init() {
	cmp -s "$GPG_ROOT/files/gpguard-link.init" "$LINK_INIT" 2>/dev/null && return 0
	run cp "$GPG_ROOT/files/gpguard-link.init" "$LINK_INIT"
	run chmod +x "$LINK_INIT"
}

link_on() {
	need_root
	[ -n "$(gcfg_get link.host)" ] || die "сначала: gpguard link setup ХОСТ[:ПОРТ] УДАЛЁННЫЙ_ПОРТ"
	[ -n "$(gcfg_get link.rport)" ] || die "нет порта на сервере: сначала шаг 2 (ответ сервера)"
	say "Будет: постоянный туннель к $(gcfg_get link.host), запуск при загрузке."
	confirm "Включить туннель?" || return 1
	link_start
}

link_start() {
	link_key_ensure
	gcfg_set link.enabled=1
	link_install_init
	run "$LINK_INIT" enable
	run "$LINK_INIT" restart
	[ "$DRY" = 1 ] || sleep 5
	link_status
}

link_off() {
	need_root
	confirm "Остановить туннель gpguard? (если вы сейчас зашли через него, связь оборвётся)" || return 1
	gcfg_set link.enabled=0
	[ -x "$LINK_INIT" ] || { say "туннель gpguard не установлен"; return 0; }
	run "$LINK_INIT" stop
	run "$LINK_INIT" disable
	say "туннель gpguard остановлен"
}

link_running() { pgrep -f "dbclient.*-i $LINK_KEY" >/dev/null 2>&1; }
link_running_to() { pgrep -f "dbclient.*-i $LINK_KEY.*@$1\$" >/dev/null 2>&1; }

link_status() {
	head1 "SSH-связь (обратный туннель)"
	_h=$(gcfg_get link.host)
	if [ -n "$_h" ]; then
		info "имя на сервере: $(gcfg_get link.name)"
		[ "$(gcfg_get link.enabled)" = 1 ] && info "автозапуск: включён" || info "автозапуск: выключен"
		for _s in $LINK_SECS; do
			_h=$(gcfg_get "$_s.host")
			[ -n "$_h" ] || continue
			info "сервер: $(gcfg_get "$_s.user")@$_h:$(gcfg_get "$_s.port"), порт роутера на нём: $(gcfg_get "$_s.rport")"
			if link_running_to "$_h"; then ok "туннель к $_h работает"; else bad "туннель к $_h не запущен"; fi
		done
	else
		info "туннель gpguard не настроен"
	fi
	[ -f "$LINK_KEY" ] && info "ключ роутера: $LINK_KEY"
	_n=$(grep -c . "$DROPBEAR_AUTH" 2>/dev/null)
	info "ключей с правом входа на роутер: ${_n:-0} ($DROPBEAR_AUTH)"
	link_legacy_report
}

# Tunnels made by hand earlier (e.g. ssh/dbclient -R in rc.local).
link_legacy_report() {
	_p=$(ps w 2>/dev/null | grep -E '(dbclient|ssh|autossh) .*-R ' | grep -v -e grep -e "$LINK_KEY")
	[ -n "$_p" ] && { info "работает другой обратный туннель (не gpguard):"; printf '%s\n' "$_p" | sed 's/^/        /'; }
	for f in "$RC_LOCAL" /etc/crontabs/root "$INITD"/*; do
		[ "$f" = "$LINK_INIT" ] && continue
		grep -qE '(dbclient|ssh|autossh) .*-R ' "$f" 2>/dev/null && info "обратный туннель прописан в: $f"
	done
	return 0
}

# Allow a key (PC or another router) to log into this router.
link_authorize() {
	[ -n "$1" ] || die "использование: gpguard link authorize 'ssh-ed25519 AAAA... комментарий'"
	case "$1" in ssh-* | ecdsa-*) ;; *) die "это не похоже на публичный ключ SSH" ;; esac
	need_root
	say "Будет: ключ '$(printf '%s' "$1" | cut -c1-40)...' получит вход на роутер под root без пароля."
	confirm "Разрешить?" || return 1
	run mkdir -p "$(dirname "$DROPBEAR_AUTH")"
	ensure_line "$DROPBEAR_AUTH" "$1"
	run chmod 600 "$DROPBEAR_AUTH"
	ok "ключ добавлен в $DROPBEAR_AUTH"
}

# From this router, SSH into another router that keeps its tunnel on the same jump host.
link_ssh() {
	[ -n "$1" ] || die "использование: gpguard link ssh УДАЛЁННЫЙ_ПОРТ_ДРУГОГО_РОУТЕРА [ПОЛЬЗОВАТЕЛЬ]"
	case "$1" in "" | *[!0-9]*) die "порт должен быть числом" ;; esac
	[ "$1" -ge 1 ] && [ "$1" -le 55535 ] || die "порт вне диапазона 1..55535"
	_h=$(gcfg_get link.host)
	[ -n "$_h" ] || die "сначала: gpguard link setup"
	_lp=$(($1 + LINK_LOCAL_BASE)) # own local port per remote router
	dbclient -N -T -y -K 30 -i "$LINK_KEY" -p "$(gcfg_get link.port)" \
		-L "127.0.0.1:$_lp:127.0.0.1:$1" "$(gcfg_get link.user)@$_h" &
	_fw=$!
	trap 'kill "$_fw" 2>/dev/null' EXIT INT TERM
	sleep 4
	dbclient -y -i "$LINK_KEY" -p "$_lp" "${2:-root}@127.0.0.1"
}
