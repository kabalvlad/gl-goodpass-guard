# shellcheck shell=sh
# User computer: reach routers through the meeting server (gpx-hub) or directly.
# Hub mode: "self" = this PC has a public IP and runs gpx-hub,
#           "vps"  = gpx-hub runs on a VPS, we reach it with our own SSH account.

PC_CONF=${PC_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/gpx/pc.conf}
PC_SSH_CONFIG=${PC_SSH_CONFIG:-$HOME/.ssh/config}
PC_KEY=${PC_KEY:-$HOME/.ssh/id_ed25519}
HUB_LOCAL=${HUB_LOCAL:-gpx-hub}
GPX_HUB_URL="https://raw.githubusercontent.com/$GPG_REPO/main/hub/gpx-hub"

pc_get() { sed -n "s/^$1=//p" "$PC_CONF" 2>/dev/null | tail -1; }
pc_set() {
	mkdir -p "$(dirname "$PC_CONF")"
	{ grep -v "^$1=" "$PC_CONF" 2>/dev/null || true; } >"$PC_CONF.tmp"
	printf '%s=%s\n' "$1" "$2" >>"$PC_CONF.tmp"
	mv "$PC_CONF.tmp" "$PC_CONF"
}
safe_host() { case "$1" in "" | *[!A-Za-z0-9.-]*) return 1 ;; esac; }
safe_user() { case "$1" in "" | *[!A-Za-z0-9._-]* | -*) return 1 ;; esac; }

pc_hub_desc() {
	case "$(pc_get HUB_MODE)" in
	self) printf 'этот ПК (белый IP %s:%s)' "$(pc_get HUB_HOST)" "$(pc_get HUB_SSH_PORT)" ;;
	vps) printf 'VPS %s@%s:%s' "$(pc_get HUB_ADMIN)" "$(pc_get HUB_HOST)" "$(pc_get HUB_SSH_PORT)" ;;
	*) printf 'не настроен' ;;
	esac
}

pc_vps_target() { printf '%s@%s' "$(pc_get HUB_ADMIN)" "$(pc_get HUB_HOST)"; }

# Run a gpx-hub command on the hub (here or on the VPS). $1 = sudo|nosudo, rest = args.
pc_hub() {
	_sudo=$1
	shift
	case "$(pc_get HUB_MODE)" in
	self) if [ "$_sudo" = sudo ]; then sudo "$HUB_LOCAL" "$@"; else "$HUB_LOCAL" "$@"; fi ;;
	vps)
		_s=""
		[ "$_sudo" = sudo ] && _s="sudo "
		ssh -o ConnectTimeout=10 -p "$(pc_get HUB_SSH_PORT)" "$(pc_vps_target)" "${_s}gpx-hub $*"
		;;
	*) die "сервер-посредник не настроен: меню -> 5" ;;
	esac
}

# name<TAB>port<TAB>status
pc_nodes() { pc_hub nosudo list --raw 2>/dev/null; }

# pc_ssh_to NAME PORT [REMOTE_COMMAND] [batch] — options first, then host, then the command.
# "batch" adds non-interactive options (checks, summaries).
pc_ssh_to() {
	_n=$1 _p=$2 _cmd=${3:-} _batch=${4:-}
	set -- -o "HostKeyAlias=gpx-$_n" -p "$_p"
	[ "$(pc_get HUB_MODE)" = vps ] && set -- -J "$(pc_vps_target):$(pc_get HUB_SSH_PORT)" "$@"
	[ "$_batch" = batch ] && set -- "$@" -o BatchMode=yes -o ConnectTimeout=8
	if [ -n "$_cmd" ]; then ssh "$@" root@127.0.0.1 "$_cmd"; else ssh "$@" root@127.0.0.1; fi
}

pc_node_port() { pc_nodes | awk -F'\t' -v n="$1" '$1==n{print $2}'; }

pc_connect() { # NAME (gpx router) or Host from ~/.ssh/config
	_p=$(pc_node_port "$1")
	if [ -n "$_p" ]; then pc_ssh_to "$1" "$_p"; return; fi
	pc_direct_hosts | grep -qxF "$1" || die "нет такого роутера: $1"
	ssh "$1"
}

# Hosts already set up by hand in ~/.ssh/config (direct links, e.g. router, router2).
pc_direct_hosts() {
	awk 'tolower($1)=="host"{for(i=2;i<=NF;i++) print $i}' "$PC_SSH_CONFIG" 2>/dev/null |
		grep -v -e '[*?]' -e '^gpx-'
}

# Short list for the main screen: routers connected through our tunnels.
pc_list() {
	if [ -z "$(pc_get HUB_MODE)" ]; then
		say "  Сервер-посредник не настроен — пункт 5. Роутеров через туннели пока нет."
		return 0
	fi
	_nodes=$(pc_nodes)
	if [ -z "$_nodes" ]; then
		say "  Роутеров нет (или сервер недоступен: пункт 3)."
		return 0
	fi
	printf '%s\n' "$_nodes" | while IFS="$(printf '\t')" read -r _n _p _s; do
		if [ "$_s" = online ]; then _st="✓ online"; else _st="✗ offline"; fi
		say "  $(pad "$_n" 20) порт $(pad "$_p" 6) $_st"
	done
}

# Full table: asks every online router for its state (gpx summary) over SSH.
pc_table() {
	[ -n "$(pc_get HUB_MODE)" ] || { say "Сервер-посредник не настроен — пункт 5."; return 0; }
	_nodes=$(pc_nodes)
	[ -n "$_nodes" ] || { say "Роутеров нет (или сервер недоступен)."; return 0; }
	say "$(pad "#" 4)$(pad РОУТЕР 17)$(pad СВЯЗЬ 11)$(pad ЗАЩИТА 14)$(pad ОБНОВЛЕНИЯ 13)$(pad РОЛЬ 9)ПРОШИВКА"
	_i=0
	printf '%s\n' "$_nodes" | while IFS="$(printf '\t')" read -r _n _p _s; do
		_i=$((_i + 1))
		if [ "$_s" != online ]; then
			say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "✗ offline" 11)-"
			continue
		fi
		_sum=$(pc_ssh_to "$_n" "$_p" 'gpx summary' batch </dev/null 2>/dev/null)
		if [ -z "$_sum" ]; then
			say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "✓ online" 11)? нет входа по ключу (пункт 4) или gpx не установлен"
			continue
		fi
		say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "✓ online" 11)$(pad "$(sum_label protect "$(sum_get protect "$_sum")")" 14)$(pad "$(sum_label noupdate "$(sum_get noupdate "$_sum")")" 13)$(pad "$(sum_label role "$(sum_get role "$_sum")")" 9)$(sum_get fw "$_sum")"
	done
}

# pad TEXT WIDTH: left-align by visible characters (Cyrillic/✓ take 1 column, not 2-3 bytes)
pad() {
	printf '%s' "$1" | LC_ALL=C awk -v w="$2" '{ t = $0; gsub(/[\200-\277]/, "", t)
		n = w - length(t); if (n < 1) n = 1; s = $0; for (i = 0; i < n; i++) s = s " "; printf "%s", s }'
}

sum_get() { printf '%s\n' "$2" | tr ' ' '\n' | sed -n "s/^$1=//p" | head -1; }
sum_label() {
	case "$1:$2" in
	protect:on) printf '✓ включена' ;;
	protect:off) printf '✗ выключена' ;;
	protect:partial) printf '! частично' ;;
	protect:node) printf 'нода' ;;
	noupdate:on) printf '✓ запрет' ;;
	noupdate:off) printf 'разрешены' ;;
	role:primary) printf 'нода' ;;
	role:secondary) printf 'клиент' ;;
	*) printf '%s' "${2:--}" ;;
	esac
}

# Other hosts set up by hand in ~/.ssh/config (not gpx tunnels).
pc_direct_list() {
	_d=$(pc_direct_hosts)
	if [ -z "$_d" ]; then say "В ~/.ssh/config других подключений нет."; return 0; fi
	say "Подключения из ~/.ssh/config (напрямую, не через gpx):"
	printf '%s\n' "$_d" | awk '{printf "  %d) %s\n", NR, $0}'
	printf '\nНомер для подключения (Enter — назад): '
	read -r _c || return 0
	case "$_c" in "" | *[!0-9]*) return 0 ;; esac
	_h=$(printf '%s\n' "$_d" | sed -n "${_c}p")
	[ -n "$_h" ] && ssh "$_h"
}

# Give a name to a live tunnel without a name (shown as port-NNNN).
pc_import() {
	printf 'Порт туннеля без имени (например 2223): '; read -r _p || _p=""
	printf 'Имя для него (например router2): '; read -r _n || _n=""
	valid_port "$_p" && valid_name "$_n" || die "порт — число, имя — латиница, цифры, '-'"
	case "$(pc_get HUB_MODE)" in
	self) sudo "$HUB_LOCAL" import "$_n" "$_p" ;;
	vps) ssh -t -o ConnectTimeout=10 -p "$(pc_get HUB_SSH_PORT)" "$(pc_vps_target)" "sudo gpx-hub import $_n $_p" ;;
	*) die "сервер-посредник не настроен: пункт 5" ;;
	esac
}

pc_check() {
	head1 "Сервер-посредник: $(pc_hub_desc)"
	_h=$(pc_get HUB_HOST) _hp=$(pc_get HUB_SSH_PORT)
	if [ -z "$_h" ]; then info "не настроен"; else
		if ping -c 3 -W 2 "$_h" >/dev/null 2>&1; then ok "ping $_h"; else warn "ping $_h не проходит (ICMP может быть закрыт)"; fi
		if nc -z -w 5 "$_h" "$_hp" 2>/dev/null; then ok "порт SSH $_h:$_hp открыт"; else bad "порт SSH $_h:$_hp недоступен"; fi
		if [ "$(pc_get HUB_MODE)" = vps ]; then
			if ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$_hp" "$(pc_vps_target)" true 2>/dev/null; then
				ok "вход на VPS по ключу"; else bad "нет входа на VPS по ключу ($(pc_vps_target))"; fi
		fi
	fi
	head1 "Роутеры"
	pc_nodes | while IFS="$(printf '\t')" read -r _n _p _s; do
		if [ "$_s" != online ]; then bad "$_n: offline (туннель роутера не поднят)"; continue; fi
		if pc_ssh_to "$_n" "$_p" true batch </dev/null 2>/dev/null; then
			ok "$_n: online, вход по ключу работает"
		else
			warn "$_n: online, но вход только по паролю (пункт 4 — отправить ключ)"
		fi
	done
	for d in $(pc_direct_hosts); do
		if ssh -o BatchMode=yes -o ConnectTimeout=6 "$d" true </dev/null 2>/dev/null; then ok "$d (напрямую): вход работает"
		else info "$d (напрямую): нет ответа или нужен пароль"; fi
	done
	return 0
}

pc_key_ensure() {
	[ -f "$PC_KEY.pub" ] && return 0
	say "Создаю SSH-ключ этого ПК: $PC_KEY"
	ssh-keygen -q -t ed25519 -N "" -f "$PC_KEY" || die "ssh-keygen"
}

# Put this PC's public key on a router (asks the router root password once).
pc_send_key() {
	_p=$(pc_node_port "$1")
	[ -n "$_p" ] || die "нет роутера '$1' на сервере"
	pc_key_ensure
	_k=$(cat "$PC_KEY.pub")
	case "$_k" in *"'"*) die "в ключе есть кавычка" ;; esac
	say "Введите пароль root роутера '$1' (один раз):"
	pc_ssh_to "$1" "$_p" "umask 077; mkdir -p /etc/dropbear; f=/etc/dropbear/authorized_keys; touch \$f; grep -qxF '$_k' \$f || echo '$_k' >> \$f" &&
		ok "ключ добавлен: теперь вход на '$1' без пароля"
}

pc_add_router() {
	say "Вставьте строку с роутера (gpx -> 4 -> 1), она начинается с GPX-JOIN:"
	read -r _j || _j=""
	case "$_j" in GPX-JOIN\ *) ;; *) die "это не строка GPX-JOIN" ;; esac
	case "$_j" in *[!A-Za-z0-9+/=.\ -]*) die "в строке лишние символы (скопируйте заново)" ;; esac
	case "$(pc_get HUB_MODE)" in
	self) sudo "$HUB_LOCAL" add "$_j" ;;
	vps) ssh -t -o ConnectTimeout=10 -p "$(pc_get HUB_SSH_PORT)" "$(pc_vps_target)" "sudo gpx-hub add '$_j'" ;;
	*) die "сервер-посредник не настроен: пункт 5" ;;
	esac
}

pc_setup_vps() {
	printf 'Адрес VPS: '; read -r _h || _h=""
	safe_host "$_h" || die "адрес: буквы, цифры, точки, '-'"
	printf 'Порт SSH на VPS [22]: '; read -r _p || _p=""
	_p=${_p:-22}
	valid_port "$_p" || die "порт — число"
	printf 'Ваш пользователь на VPS [%s]: ' "$(id -un)"; read -r _u || _u=""
	_u=${_u:-$(id -un)}
	safe_user "$_u" || die "неверное имя пользователя"
	ssh -o ConnectTimeout=10 -p "$_p" "$_u@$_h" true || die "не удалось войти на $_u@$_h:$_p"
	pc_set HUB_MODE vps; pc_set HUB_HOST "$_h"; pc_set HUB_SSH_PORT "$_p"; pc_set HUB_ADMIN "$_u"
	if ssh -p "$_p" "$_u@$_h" 'command -v gpx-hub' >/dev/null 2>&1; then
		ok "на VPS уже есть gpx-hub"
	else
		say "На VPS нет gpx-hub. Ставлю (понадобится пароль sudo на VPS)..."
		ssh -t -p "$_p" "$_u@$_h" "sudo sh -c \"\$(curl -fsSL $GPX_HUB_URL)\" gpx-hub install"
	fi
}

pc_setup_self() {
	say "Этот ПК станет сервером-посредником. Нужен белый IP (или проброс порта на роутере провайдера на этот ПК)."
	sudo sh "$GPG_ROOT/hub/gpx-hub" install || die "установка gpx-hub не удалась"
	_hc=$(sed -n 's/^HUB_HOST=//p' /etc/gpx-hub/hub.conf 2>/dev/null)
	_hp=$(sed -n 's/^HUB_SSH_PORT=//p' /etc/gpx-hub/hub.conf 2>/dev/null)
	pc_set HUB_MODE self; pc_set HUB_HOST "$_hc"; pc_set HUB_SSH_PORT "${_hp:-22}"
}

# Managed block in ~/.ssh/config: then "ssh gpx-NAME" works from any terminal.
pc_sshconfig_update() {
	mkdir -p "$(dirname "$PC_SSH_CONFIG")"
	touch "$PC_SSH_CONFIG"
	_blk=$(pc_sshconfig_block)
	awk '/^# >>> gpx >>>/{skip=1} !skip{print} /^# <<< gpx <<</{skip=0}' "$PC_SSH_CONFIG" >"$PC_SSH_CONFIG.tmp"
	printf '%s\n' "$_blk" >>"$PC_SSH_CONFIG.tmp"
	mv "$PC_SSH_CONFIG.tmp" "$PC_SSH_CONFIG"
	chmod 600 "$PC_SSH_CONFIG"
	ok "$PC_SSH_CONFIG обновлён: ssh gpx-ИМЯ"
}

pc_sshconfig_block() {
	say "# >>> gpx >>> (managed by gpx, do not edit inside)"
	if [ "$(pc_get HUB_MODE)" = vps ]; then
		printf 'Host gpx-hub\n    HostName %s\n    Port %s\n    User %s\n' "$(pc_get HUB_HOST)" "$(pc_get HUB_SSH_PORT)" "$(pc_get HUB_ADMIN)"
	fi
	pc_nodes | while IFS="$(printf '\t')" read -r _n _p _s; do
		printf 'Host gpx-%s\n    HostName 127.0.0.1\n    Port %s\n    User root\n    HostKeyAlias gpx-%s\n' "$_n" "$_p" "$_n"
		[ "$(pc_get HUB_MODE)" = vps ] && printf '    ProxyJump gpx-hub\n'
	done
	say "# <<< gpx <<<"
}

pc_pick_router() { # prints chosen name (gpx routers only)
	_names=$(pc_nodes | cut -f1 | grep .)
	[ -n "$_names" ] || { say "нет роутеров" >&2; return 1; }
	printf '%s\n' "$_names" | awk '{printf "  %d) %s\n", NR, $0}' >&2
	printf 'Номер или имя: ' >&2
	read -r _c || return 1
	case "$_c" in *[!0-9]*) echo "$_c" ;; *) printf '%s\n' "$_names" | sed -n "${_c}p" ;; esac
}

menu_pc() {
	ui_init
	while :; do
		ui_title "gpx $GPG_VERSION — компьютер пользователя"
		say "  Сервер-посредник: $(pc_hub_desc)"
		say "  Роутеры через туннели gpx:"
		pc_list
		ui_line
		say "  1) Подключиться к роутеру по SSH"
		say "  2) Роутеры подробно: защита, обновления, роль, прошивка"
		say "  3) Проверить связь: пинг сервера, порт SSH, вход на роутеры"
		say "  4) Отправить мой ключ на роутер (вход без пароля)"
		say "  5) Настроить сервер-посредник (VPS или этот ПК с белым IP)"
		say "  6) Добавить роутер (вставить GPX-JOIN)"
		say "  7) Дать имя туннелю без имени (port-NNNN)"
		say "  8) Обновить ~/.ssh/config (ssh gpx-ИМЯ)"
		say "  9) Другие подключения из ~/.ssh/config"
		say "  d) Сменить тип устройства"
		say ""
		say "  h) Справка   q) Выход"
		ui_read
		case "$UI_IN" in
		1) _r=$(pc_pick_router) && [ -n "$_r" ] && (pc_connect "$_r"); ui_pause ;;
		2) ui_do pc_table ;;
		3) ui_do pc_check ;;
		4) _r=$(pc_pick_router) && [ -n "$_r" ] && (pc_send_key "$_r"); ui_pause ;;
		5) menu_pc_hub ;;
		6) ui_do pc_add_router ;;
		7) ui_do pc_import ;;
		8) ui_do pc_sshconfig_update ;;
		9) (pc_direct_list); ui_pause ;;
		d | D) menu_switch_device; [ "$GPX_SWITCH" = 1 ] && return 0 ;;
		h | H | '?') ui_do help_pc ;;
		q | Q | 0) return 0 ;;
		esac
	done
}

menu_pc_hub() {
	ui_title "Сервер-посредник: $(pc_hub_desc)"
	say "  1) Мой VPS (у этого ПК нет белого IP)"
	say "  2) Этот ПК (есть белый IP или проброс порта на него)"
	say "  0) Назад"
	ui_read
	case "$UI_IN" in
	1) ui_do pc_setup_vps ;;
	2) ui_do pc_setup_self ;;
	esac
}

menu_server() {
	ui_init
	while :; do
		ui_title "gpx $GPG_VERSION — сервер-посредник"
		say "  1) Меню сервера (список роутеров, добавить, удалить, подключиться)"
		say "  2) Установить / настроить сервер заново"
		say "  3) Сменить тип устройства"
		say "  q) Выход"
		ui_read
		case "$UI_IN" in
		1) if command -v gpx-hub >/dev/null 2>&1; then sudo gpx-hub; else say "сначала пункт 2"; ui_pause; fi ;;
		2) ui_do sudo sh "$GPG_ROOT/hub/gpx-hub" install ;;
		3) menu_switch_device; [ "$GPX_SWITCH" = 1 ] && return 0 ;;
		q | Q | 0) return 0 ;;
		esac
	done
}

help_pc() {
	cat <<'EOF'
Компьютер пользователя

Как связываются устройства:
  роутер ══туннель══► сервер-посредник ◄══ssh══ этот ПК
  Оба подключаются к серверу САМИ (исходящее соединение), поэтому NAT на любой стороне не мешает.
  Сервер — VPS или ПК с белым IP (на роутере провайдера проброшен порт на него).

Первый раз:
  5 -> выбрать VPS или «этот ПК»           (gpx-hub ставится автоматически)
  на роутере: gpx -> 4 -> 1                (получить строку GPX-JOIN)
  здесь: 6 -> вставить строку              (получить ответ GPX-OK)
  на роутере: gpx -> 4 -> 2 -> вставить ответ
  здесь: 4 -> отправить ключ (вход без пароля), 8 -> ssh gpx-ИМЯ из любого терминала
  здесь: 2 -> таблица всех роутеров: защита, обновления, роль, прошивка

Подключения из ~/.ssh/config (например router, router2): пункт 9 и проверка в пункте 3.
Туннель без имени (подключён вручную до gpx) виден как port-NNNN: пункт 7 даёт ему имя.

Команды: gpx connect ИМЯ | gpx routers | gpx routers --full | gpx net-check | gpx device [router|pc|server]
EOF
}
