# shellcheck shell=sh
# User computer: reach routers through the meeting server (gpx-hub) or directly.
# HUB_MODE: "self" = this PC has a public IP and runs gpx-hub,
#           "vps"  = gpx-hub runs on a VPS, we reach it with our own SSH account,
#           "both" = routers keep a tunnel to each; we use whichever path is online.
# Per-hub settings: SELF_HOST SELF_SSH_PORT, VPS_HOST VPS_SSH_PORT VPS_ADMIN.

PC_CONF=${PC_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/gpx/pc.conf}
PC_SSH_CONFIG=${PC_SSH_CONFIG:-$HOME/.ssh/config}
PC_KEY=${PC_KEY:-$HOME/.ssh/id_ed25519}
HUB_LOCAL=${HUB_LOCAL:-gpx-hub}
GPX_HUB_URL="https://raw.githubusercontent.com/$GPG_REPO/main/hub/gpx-hub"
PC_TAB=$(printf '\t')

pc_get() { sed -n "s/^$1=//p" "$PC_CONF" 2>/dev/null | tail -1; }
pc_set() {
	mkdir -p "$(dirname "$PC_CONF")"
	{ grep -v "^$1=" "$PC_CONF" 2>/dev/null || true; } >"$PC_CONF.tmp"
	printf '%s=%s\n' "$1" "$2" >>"$PC_CONF.tmp"
	mv "$PC_CONF.tmp" "$PC_CONF"
}
safe_host() { case "$1" in "" | *[!A-Za-z0-9.-]* | -*) return 1 ;; esac; }
safe_user() { case "$1" in "" | *[!A-Za-z0-9._-]* | -*) return 1 ;; esac; }

# gpx 0.3-0.4 kept one hub as HUB_HOST/HUB_SSH_PORT/HUB_ADMIN: copy to the per-hub keys once.
pc_conf_migrate() {
	_m=$(pc_get HUB_MODE)
	case "$_m" in self | vps) ;; *) return 0 ;; esac
	_pre=$(printf '%s' "$_m" | tr '[:lower:]' '[:upper:]')
	[ -z "$(pc_get "${_pre}_HOST")" ] && [ -n "$(pc_get HUB_HOST)" ] || return 0
	pc_set "${_pre}_HOST" "$(pc_get HUB_HOST)"
	pc_set "${_pre}_SSH_PORT" "$(pc_get HUB_SSH_PORT)"
	[ "$_m" = vps ] && pc_set VPS_ADMIN "$(pc_get HUB_ADMIN)"
	return 0
}

hc() { pc_get "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')_$2"; } # hc self|vps HOST|SSH_PORT|ADMIN

pc_hubs() { # active hubs, preferred first
	pc_conf_migrate
	case "$(pc_get HUB_MODE)" in self) echo self ;; vps) echo vps ;; both) echo self vps ;; esac
}
pc_both() { [ "$(pc_get HUB_MODE)" = both ]; }
pc_hub_short() { if [ "$1" = self ]; then printf 'ПК'; else printf 'VPS'; fi; }

pc_hub_desc1() {
	case "$1" in
	self) printf 'этот ПК (белый IP %s:%s)' "$(hc self HOST)" "$(hc self SSH_PORT)" ;;
	vps) printf 'VPS %s@%s:%s' "$(hc vps ADMIN)" "$(hc vps HOST)" "$(hc vps SSH_PORT)" ;;
	esac
}
pc_hub_desc() {
	_d=""
	for _h in $(pc_hubs); do _d="${_d:+$_d + }$(pc_hub_desc1 "$_h")"; done
	printf '%s' "${_d:-не настроен}"
}

pc_vps_target() { printf '%s@%s' "$(hc vps ADMIN)" "$(hc vps HOST)"; }

# Run a gpx-hub command on a hub without a terminal. pc_hub self|vps sudo|nosudo ARGS...
pc_hub() {
	_hub=$1 _sudo=$2
	shift 2
	case "$_hub" in
	self) if [ "$_sudo" = sudo ]; then sudo "$HUB_LOCAL" "$@"; else "$HUB_LOCAL" "$@"; fi ;;
	vps)
		_s=""
		[ "$_sudo" = sudo ] && _s="sudo "
		ssh -o ConnectTimeout=10 -p "$(hc vps SSH_PORT)" "$(pc_vps_target)" "${_s}gpx-hub $*"
		;;
	*) die "сервер-посредник не настроен: меню -> 5" ;;
	esac
}

# Same, as root and with a terminal (sudo may ask a password). Args are pre-validated (no quotes).
pc_hub_tty() {
	_hub=$1
	shift
	case "$_hub" in
	self) sudo "$HUB_LOCAL" "$@" ;;
	vps)
		_cmd="sudo gpx-hub"
		for _a in "$@"; do _cmd="$_cmd '$_a'"; done
		ssh -t -o ConnectTimeout=10 -p "$(hc vps SSH_PORT)" "$(pc_vps_target)" "$_cmd"
		;;
	esac
}

# name<TAB>port<TAB>status<TAB>hub — every path to every router
pc_nodes_all() {
	for _h in $(pc_hubs); do
		pc_hub "$_h" nosudo list --raw 2>/dev/null | awk -F'\t' -v OFS='\t' -v h="$_h" 'NF >= 3 {print $1, $2, $3, h}'
	done
}

# one line per router: its best path (online first, then the preferred hub)
pc_nodes() {
	pc_nodes_all | awk -F'\t' '
		!($1 in best) { order[++n] = $1; best[$1] = $0; st[$1] = $3; next }
		st[$1] != "online" && $3 == "online" { best[$1] = $0; st[$1] = $3 }
		END { for (i = 1; i <= n; i++) print best[order[i]] }'
}

# pc_ssh_to HUB NAME PORT [REMOTE_COMMAND] [batch] — options first, then host, then the command.
# "batch" adds non-interactive options (checks, summaries).
pc_ssh_to() {
	_hub=$1 _n=$2 _p=$3 _cmd=${4:-} _batch=${5:-}
	set -- -o "HostKeyAlias=gpx-$_n" -p "$_p"
	[ "$_hub" = vps ] && set -- -J "$(pc_vps_target):$(hc vps SSH_PORT)" "$@"
	[ "$_batch" = batch ] && set -- "$@" -o BatchMode=yes -o ConnectTimeout=8
	if [ -n "$_cmd" ]; then ssh "$@" root@127.0.0.1 "$_cmd"; else ssh "$@" root@127.0.0.1; fi
}

pc_node_line() { pc_nodes | awk -F'\t' -v n="$1" '$1==n'; }

pc_connect() { # NAME (gpx router) or Host from ~/.ssh/config
	_l=$(pc_node_line "$1")
	if [ -n "$_l" ]; then
		IFS="$PC_TAB" read -r _n _p _s _h <<EOF
$_l
EOF
		[ "$_s" = online ] || warn "'$1' сейчас offline — пробую всё равно"
		pc_both && info "путь: через $(pc_hub_short "$_h")"
		pc_ssh_to "$_h" "$1" "$_p"
		return
	fi
	pc_direct_hosts | grep -qxF "$1" || die "нет такого роутера: $1"
	ssh "$1"
}

# Hosts already set up by hand in ~/.ssh/config (direct links, not gpx tunnels).
pc_direct_hosts() {
	awk 'tolower($1)=="host"{for(i=2;i<=NF;i++) print $i}' "$PC_SSH_CONFIG" 2>/dev/null |
		grep -v -e '[*?]' -e '^gpx-'
}

pc_link_label() { # STATUS HUB
	if [ "$1" != online ]; then printf '✗ offline'
	elif pc_both; then printf '✓ %s' "$(pc_hub_short "$2")"
	else printf '✓ online'; fi
}

# Short list for the main screen: routers connected through our tunnels.
pc_list() {
	if [ -z "$(pc_hubs)" ]; then
		say "  Сервер-посредник не настроен — пункт 5. Роутеров через туннели пока нет."
		return 0
	fi
	_all=$(pc_nodes_all)
	if [ -z "$_all" ]; then
		say "  Роутеров нет (или сервер недоступен: пункт 3)."
		return 0
	fi
	if ! pc_both; then
		printf '%s\n' "$_all" | while IFS="$PC_TAB" read -r _n _p _s _h; do
			if [ "$_s" = online ]; then _st="✓ online"; else _st="✗ offline"; fi
			say "  $(pad "$_n" 20) порт $(pad "$_p" 6) $_st"
		done
		return 0
	fi
	printf '%s\n' "$_all" | cut -f1 | awk '!seen[$0]++' | while read -r _n; do
		_paths=$(printf '%s\n' "$_all" | awk -F'\t' -v n="$_n" '$1 == n {
			printf "%s%s %s (порт %s)", sep, ($4 == "self" ? "через ПК" : "через VPS"), ($3 == "online" ? "✓" : "✗"), $2; sep = "   " }')
		say "  $(pad "$_n" 20) $_paths"
	done
}

# Full table: asks every online router for its state (gpx summary) over SSH.
pc_table() {
	[ -n "$(pc_hubs)" ] || { say "Сервер-посредник не настроен — пункт 5."; return 0; }
	_nodes=$(pc_nodes)
	[ -n "$_nodes" ] || { say "Роутеров нет (или сервер недоступен)."; return 0; }
	say "$(pad "#" 4)$(pad РОУТЕР 17)$(pad СВЯЗЬ 11)$(pad ЗАЩИТА 14)$(pad ОБНОВЛЕНИЯ 13)$(pad РОЛЬ 9)ПРОШИВКА"
	_i=0
	printf '%s\n' "$_nodes" | while IFS="$PC_TAB" read -r _n _p _s _h; do
		_i=$((_i + 1))
		_lk=$(pc_link_label "$_s" "$_h")
		if [ "$_s" != online ]; then
			say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "$_lk" 11)-"
			continue
		fi
		_sum=$(pc_ssh_to "$_h" "$_n" "$_p" 'gpx summary' batch </dev/null 2>/dev/null)
		if [ -z "$_sum" ]; then
			say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "$_lk" 11)? нет входа по ключу (пункт 4) или gpx не установлен"
			continue
		fi
		say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "$_lk" 11)$(pad "$(sum_label protect "$(sum_get protect "$_sum")")" 14)$(pad "$(sum_label noupdate "$(sum_get noupdate "$_sum")")" 13)$(pad "$(sum_label role "$(sum_get role "$_sum")")" 9)$(sum_get fw "$_sum")"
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

# both hubs: ask which one; one hub: that one
pc_ask_hub() {
	if ! pc_both; then pc_hubs; return; fi
	printf 'На каком сервере? 1) этот ПК  2) VPS: ' >&2
	read -r _c || return 1
	case "$_c" in 1) echo self ;; 2) echo vps ;; *) return 1 ;; esac
}

# Give a name to a live tunnel without a name (shown as port-NNNN).
pc_import() {
	[ -n "$(pc_hubs)" ] || die "сервер-посредник не настроен: пункт 5"
	printf 'Порт туннеля без имени (например 2223): '; read -r _p || _p=""
	printf 'Имя для него (например router2): '; read -r _n || _n=""
	valid_port "$_p" && valid_name "$_n" || die "порт — число, имя — латиница, цифры, '-'"
	_h=$(pc_ask_hub) || die "нужно выбрать 1 или 2"
	pc_hub_tty "$_h" import "$_n" "$_p"
}

pc_check_hub() { # HUB
	head1 "Сервер-посредник: $(pc_hub_desc1 "$1")"
	_hh=$(hc "$1" HOST) _hp=$(hc "$1" SSH_PORT)
	[ -n "$_hh" ] || { info "не настроен"; return 0; }
	if ping -c 3 -W 2 "$_hh" >/dev/null 2>&1; then ok "ping $_hh"; else warn "ping $_hh не проходит (ICMP может быть закрыт)"; fi
	if nc -z -w 5 "$_hh" "$_hp" 2>/dev/null; then ok "порт SSH $_hh:$_hp открыт"; else bad "порт SSH $_hh:$_hp недоступен"; fi
	if [ "$1" = vps ]; then
		if ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$_hp" "$(pc_vps_target)" true 2>/dev/null; then
			ok "вход на VPS по ключу"; else bad "нет входа на VPS по ключу ($(pc_vps_target))"; fi
	fi
	[ "$1" = self ] && pc_check_forward "$_hh" "$_hp"
	return 0
}

# Is the port forward to this PC reachable from the internet? Only a host outside
# the home network can tell, so ask the VPS when there is one.
pc_check_forward() { # HOST PORT
	if [ -z "$(hc vps HOST)" ]; then
		info "проброс порта снаружи не проверить без VPS (изнутри сети он может выглядеть открытым или закрытым неверно)"
		return 0
	fi
	if ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$(hc vps SSH_PORT)" "$(pc_vps_target)" "nc -z -w 5 $1 $2" </dev/null 2>/dev/null; then
		ok "снаружи (с VPS) порт $1:$2 открыт — проброс на этот ПК работает"
	else
		bad "снаружи (с VPS) порт $1:$2 закрыт — проверьте проброс порта и резервирование IP на домашнем роутере"
		pc_forward_hint "$2"
	fi
}

pc_check() {
	_hubs=$(pc_hubs)
	[ -n "$_hubs" ] || { head1 "Сервер-посредник"; info "не настроен — пункт 5"; }
	for _h in $_hubs; do pc_check_hub "$_h"; done
	head1 "Роутеры"
	pc_nodes_all | while IFS="$PC_TAB" read -r _n _p _s _h; do
		_t=$_n
		pc_both && _t="$_n (через $(pc_hub_short "$_h"))"
		if [ "$_s" != online ]; then bad "$_t: offline (туннель роутера не поднят)"; continue; fi
		if pc_ssh_to "$_h" "$_n" "$_p" true batch </dev/null 2>/dev/null; then
			ok "$_t: online, вход по ключу работает"
		else
			warn "$_t: online, но вход только по паролю (пункт 4 — отправить ключ)"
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
	_l=$(pc_node_line "$1")
	[ -n "$_l" ] || die "нет роутера '$1' на сервере"
	IFS="$PC_TAB" read -r _n _p _s _h <<EOF
$_l
EOF
	pc_key_ensure
	_k=$(cat "$PC_KEY.pub")
	case "$_k" in *"'"*) die "в ключе есть кавычка" ;; esac
	say "Введите пароль root роутера '$1' (один раз):"
	pc_ssh_to "$_h" "$1" "$_p" "umask 077; mkdir -p /etc/dropbear; f=/etc/dropbear/authorized_keys; touch \$f; grep -qxF '$_k' \$f || echo '$_k' >> \$f" &&
		ok "ключ добавлен: теперь вход на '$1' без пароля"
}

# Register a router on every active hub and print ONE line for the router to paste.
pc_add_router() {
	_hubs=$(pc_hubs)
	[ -n "$_hubs" ] || die "сервер-посредник не настроен: пункт 5"
	say "Вставьте строку с роутера (gpx -> 4 -> 1), она начинается с GPX-JOIN:"
	read -r _j || _j=""
	case "$_j" in GPX-JOIN\ *) ;; *) die "это не строка GPX-JOIN" ;; esac
	case "$_j" in *[!A-Za-z0-9+/=.\ -]*) die "в строке лишние символы (скопируйте заново)" ;; esac
	_name=$(printf '%s\n' "$_j" | awk '{print $3}')
	valid_name "$_name" || die "неверное имя роутера в строке"
	_answer=""
	_tmp=$(mktemp) || die "mktemp"
	for _h in $_hubs; do
		say ""
		say "== $(pc_hub_desc1 "$_h") =="
		_ok=$(pc_hub "$_h" nosudo show "$_name" 2>/dev/null | tr -d '\r' | grep '^GPX-OK ' | tail -1)
		if [ -n "$_ok" ]; then
			info "роутер '$_name' уже есть на этом сервере — беру его ответ"
		else
			pc_hub_tty "$_h" add "$_j" 2>&1 | tee "$_tmp"
			_ok=$(tr -d '\r' <"$_tmp" | grep '^GPX-OK ' | tail -1)
		fi
		if [ -n "$_ok" ]; then _answer="${_answer:+$_answer }$_ok"; else bad "на этом сервере роутер не добавлен"; fi
	done
	rm -f "$_tmp"
	[ -n "$_answer" ] || die "роутер не добавлен ни на один сервер"
	say ""
	say "================================================================"
	say "Вставьте на роутере (gpx -> 4 -> 2) эту строку ЦЕЛИКОМ:"
	say ""
	say "$_answer"
	say "================================================================"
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
	pc_set VPS_HOST "$_h"; pc_set VPS_SSH_PORT "$_p"; pc_set VPS_ADMIN "$_u"
	if ssh -p "$_p" "$_u@$_h" 'command -v gpx-hub' >/dev/null 2>&1; then
		ok "на VPS уже есть gpx-hub"
	else
		say "На VPS нет gpx-hub. Ставлю (понадобится пароль sudo на VPS)..."
		ssh -t -p "$_p" "$_u@$_h" "sudo sh -c \"\$(curl -fsSL $GPX_HUB_URL)\" gpx-hub install" || die "установка gpx-hub на VPS не удалась"
	fi
}

# This PC in the home network: "LAN_IP DEV GATEWAY MAC" (empty fields when unknown)
pc_lan_info() {
	ip route get 1.1.1.1 2>/dev/null | awk '{
		for (i = 1; i < NF; i++) { if ($i == "src") s = $(i+1); if ($i == "dev") d = $(i+1); if ($i == "via") g = $(i+1) }
	} END { printf "%s %s %s", s, d, g }' | {
		read -r _ip _dev _gw
		_mac=$(cat "/sys/class/net/$_dev/address" 2>/dev/null)
		printf '%s %s %s %s\n' "${_ip:--}" "${_dev:--}" "${_gw:--}" "${_mac:--}"
	}
}

# The public IP belongs to the provider's router, not to this PC: without a port
# forward the router gets the packets and drops them.
pc_forward_hint() { # PORT
	read -r _ip _dev _gw _mac <<EOF
$(pc_lan_info)
EOF
	say ""
	say "ВАЖНО: белый IP принадлежит роутеру провайдера, а не этому ПК. Без проброса порта"
	say "пакеты от роутеров придут на него и он не будет знать, кому их отдать."
	say "Зайдите в веб-интерфейс домашнего роутера (обычно http://$([ "$_gw" = - ] && echo 192.168.1.1 || echo "$_gw")) и сделайте две вещи:"
	say ""
	say "  1) Закрепите за этим ПК постоянный адрес (DHCP -> резервирование / Static lease / Address reservation):"
	say "       MAC этого ПК:   $_mac   (интерфейс $_dev)"
	say "       IP этого ПК:    $_ip"
	say "     Иначе после перезагрузки ПК может получить другой адрес, и проброс перестанет работать."
	say ""
	say "  2) Проброс порта (Port Forwarding / Virtual Server / NAT):"
	say "       внешний порт $1, протокол TCP  ->  $_ip, внутренний порт $1"
	say ""
	say "Если домашний роутер сам стоит за другим роутером или провайдер даёт «серый» IP (CGNAT),"
	say "проброс не поможет — тогда выберите VPS (пункт 5 -> 1) или оба пути (5 -> 3)."
	say "Проверить проброс изнутри своей сети нельзя: проверка идёт снаружи через VPS (пункт 3, если VPS настроен)."
}

pc_setup_self() {
	say "Этот ПК станет сервером-посредником. Нужен белый IP на домашнем роутере и проброс порта на этот ПК."
	sudo sh "$GPG_ROOT/hub/gpx-hub" install || die "установка gpx-hub не удалась"
	_hc=$(sed -n 's/^HUB_HOST=//p' /etc/gpx-hub/hub.conf 2>/dev/null)
	_hp=$(sed -n 's/^HUB_SSH_PORT=//p' /etc/gpx-hub/hub.conf 2>/dev/null)
	[ -n "$_hc" ] || die "gpx-hub не сохранил адрес (/etc/gpx-hub/hub.conf)"
	pc_set SELF_HOST "$_hc"; pc_set SELF_SSH_PORT "${_hp:-22}"
	pc_forward_hint "${_hp:-22}"
}

pc_use_hub() { # self | vps | both
	pc_conf_migrate
	case "$1" in
	self) pc_setup_self || return 1 ;;
	vps) pc_setup_vps || return 1 ;;
	both)
		if [ -n "$(hc self HOST)" ]; then ok "этот ПК уже настроен: $(pc_hub_desc1 self)"; else pc_setup_self || return 1; fi
		if [ -n "$(hc vps HOST)" ]; then ok "VPS уже настроен: $(pc_hub_desc1 vps)"; else pc_setup_vps || return 1; fi
		;;
	esac
	pc_set HUB_MODE "$1"
	ok "сервер-посредник: $(pc_hub_desc)"
	[ "$1" = both ] && say "Роутеры, добавленные раньше на один сервер: пункт 6 ещё раз с их GPX-JOIN — второй путь добавится."
	return 0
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
	if [ -n "$(hc vps HOST)" ] && pc_hubs | grep -q vps; then
		printf 'Host gpx-hub\n    HostName %s\n    Port %s\n    User %s\n' "$(hc vps HOST)" "$(hc vps SSH_PORT)" "$(hc vps ADMIN)"
	fi
	# gpx-NAME = preferred path; with two hubs also gpx-NAME-vps
	pc_nodes_all | awk -F'\t' '!seen[$1]++ {print $0 "\tmain"; next} {print $0 "\talt"}' |
		while IFS="$PC_TAB" read -r _n _p _s _h _kind; do
			_alias="gpx-$_n"
			[ "$_kind" = alt ] && _alias="gpx-$_n-$_h"
			printf 'Host %s\n    HostName 127.0.0.1\n    Port %s\n    User root\n    HostKeyAlias gpx-%s\n' "$_alias" "$_p" "$_n"
			[ "$_h" = vps ] && printf '    ProxyJump gpx-hub\n'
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
		say "  5) Настроить сервер-посредник (VPS, этот ПК или оба)"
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
	say "  3) Оба: этот ПК и VPS — два пути, если один не работает, вход через другой"
	say "  4) Как настроить проброс порта на домашнем роутере (для «этот ПК»)"
	say "  0) Назад"
	ui_read
	case "$UI_IN" in
	4) ui_do pc_forward_hint "$(hc self SSH_PORT)" ;;
	1) ui_do pc_use_hub vps ;;
	2) ui_do pc_use_hub self ;;
	3) ui_do pc_use_hub both ;;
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
  Сервер — VPS или ПК с белым IP. Белый IP — у домашнего роутера, поэтому на нём нужен
  проброс порта на этот ПК и закреплённый за ПК адрес (пункт 5 -> 4 покажет, что прописать).
  Можно оба сразу (пункт 5 -> 3): роутер держит два туннеля, gpx сам берёт рабочий путь.
  Роутер вставляет GPX-JOIN один раз, ответ GPX-OK приходит одной строкой на оба сервера.

Первый раз:
  5 -> выбрать VPS или «этот ПК»           (gpx-hub ставится автоматически)
  на роутере: gpx -> 4 -> 1                (получить строку GPX-JOIN)
  здесь: 6 -> вставить строку              (получить ответ GPX-OK)
  на роутере: gpx -> 4 -> 2 -> вставить ответ
  здесь: 4 -> отправить ключ (вход без пароля), 8 -> ssh gpx-ИМЯ из любого терминала
          (при двух путях есть ещё ssh gpx-ИМЯ-vps — запасной путь через VPS)
  здесь: 2 -> таблица всех роутеров: защита, обновления, роль, прошивка

Подключения из ~/.ssh/config (например router, router2): пункт 9 и проверка в пункте 3.
Туннель без имени (подключён вручную до gpx) виден как port-NNNN: пункт 7 даёт ему имя.

Команды: gpx connect ИМЯ | gpx routers | gpx routers --full | gpx net-check | gpx device [router|pc|server]
EOF
}
