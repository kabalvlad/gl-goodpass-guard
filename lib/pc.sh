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
	_pre=$(printf '%s' "$_m" | tr 'a-z' 'A-Z')
	[ -z "$(pc_get "${_pre}_HOST")" ] && [ -n "$(pc_get HUB_HOST)" ] || return 0
	pc_set "${_pre}_HOST" "$(pc_get HUB_HOST)"
	pc_set "${_pre}_SSH_PORT" "$(pc_get HUB_SSH_PORT)"
	[ "$_m" = vps ] && pc_set VPS_ADMIN "$(pc_get HUB_ADMIN)"
	return 0
}

hc() { pc_get "$(printf '%s' "$1" | tr 'a-z' 'A-Z')_$2"; } # hc self|vps HOST|SSH_PORT|ADMIN

pc_hubs() { # active hubs, preferred first
	pc_conf_migrate
	case "$(pc_get HUB_MODE)" in self) echo self ;; vps) echo vps ;; both) echo self vps ;; esac
}
pc_both() { [ "$(pc_get HUB_MODE)" = both ]; }
pc_hub_short() { if [ "$1" = self ]; then printf "$M_pc_1"; else printf 'VPS'; fi; }

pc_hub_desc1() {
	case "$1" in
	self) printf "$M_pc_2" "$(hc self HOST)" "$(hc self SSH_PORT)" ;;
	vps) printf 'VPS %s@%s:%s' "$(hc vps ADMIN)" "$(hc vps HOST)" "$(hc vps SSH_PORT)" ;;
	esac
}
pc_hub_desc() {
	_d=""
	for _h in $(pc_hubs); do _d="${_d:+$_d + }$(pc_hub_desc1 "$_h")"; done
	printf '%s' "${_d:-$(t mn_11)}"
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
	*) die "$(t pc_3)" ;;
	esac
}

# Same, as root and with a terminal (sudo may ask a password). Args are pre-validated (no quotes).
pc_hub_tty() {
	_hub=$1
	shift
	case "$_hub" in
	self) sudo "$HUB_LOCAL" --lang "$GPX_LANG_CUR" "$@" ;;
	vps)
		_cmd="sudo gpx-hub --lang $GPX_LANG_CUR"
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
	set -- -o "HostKeyAlias=gpx-$_n" -o StrictHostKeyChecking=accept-new -p "$_p"
	[ "$_hub" = vps ] && set -- -J "$(pc_vps_target):$(hc vps SSH_PORT)" "$@"
	[ "$_batch" = batch ] && set -- "$@" -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2
	if [ -n "$_cmd" ]; then ssh "$@" root@127.0.0.1 "$_cmd"; else ssh "$@" root@127.0.0.1; fi
}

pc_node_line() { pc_nodes | awk -F'\t' -v n="$1" '$1==n'; }

pc_connect() { # NAME (gpx router) or Host from ~/.ssh/config
	_l=$(pc_node_line "$1")
	if [ -n "$_l" ]; then
		IFS="$PC_TAB" read -r _n _p _s _h <<EOF
$_l
EOF
		[ "$_s" = online ] || warn "$(t pc_4 "$1")"
		pc_both && info "$(t pc_5 "$(pc_hub_short "$_h")")"
		# key missing or lost: offer to put it, or log in with the password
		if [ "$_s" = online ] && [ -t 0 ] && ! pc_key_ok "$_h" "$1" "$_p"; then
			say "$(t key_ask "$1")"
			printf '%s' "$(t key_ask_choice)"
			read -r _c || _c=""
			case "$_c" in 2) ;; *) (pc_send_key "$1") || say "$(t key_use_pass)" ;; esac
		fi
		pc_ssh_to "$_h" "$1" "$_p"
		return
	fi
	pc_direct_hosts | grep -qxF "$1" || die "$(t pc_6 "$1")"
	ssh "$1"
}

# Hosts already set up by hand in ~/.ssh/config (direct links, not gpx tunnels).
pc_direct_hosts() {
	ssh_hosts_taken "$PC_SSH_CONFIG" '# >>> gpx >>>' | grep -v -e '[*?]' -e '^gpx-'
}

pc_link_label() { # STATUS HUB
	if [ "$1" != online ]; then printf '✗ offline'
	elif pc_both; then printf '✓ %s' "$(pc_hub_short "$2")"
	else printf '✓ online'; fi
}

# Router states the hub collects every 5 minutes: name<TAB>age<TAB>ms<TAB>summary<TAB>hub
pc_status_all() {
	for _h in $(pc_hubs); do
		if [ "$_h" = vps ]; then
			# no password prompt on every screen redraw: without a key just no status
			ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$(hc vps SSH_PORT)" "$(pc_vps_target)" "gpx-hub status" </dev/null
		else
			"$HUB_LOCAL" status
		fi 2>/dev/null | tr -d '\r' |
			awk -F'\t' -v OFS='\t' -v h="$_h" '$1 == "@hubver" {print $1, 0, 0, "ver=" $2, h; next}
				NF >= 4 && $2 ~ /^[0-9]+$/ {print $1, $2, $3, $4, h}'
	done
}

# "149.3.7.185/GE" -> "149.3.7.185 GE"; gpx before 0.7.5 sends no exit= at all
exit_label() { case "$1" in "" | -) printf '%s' '-' ;; *) printf '%s' "$1" | tr '/' ' ' ;; esac; }
# lock 3: open = direct to the node, closed = clients cut off, off / older gpx = "-"
mark3() { case "$1" in open) printf '✓' ;; closed) printf '⊘' ;; *) printf '%s' '-' ;; esac; }
mark() { case "$1" in on | up) printf '✓' ;; off | down) printf '✗' ;; partial) printf '!' ;; *) printf '%s' "${1:--}" ;; esac; }

# GP L1 L2 UPD PING cells (same as gpx-hub list)
status_cells() { # SUMMARY NAME [noping]
	case "$1" in
	nokey) t st_nokey_pc "$2"; return ;;
	noanswer) t st_noanswer; return ;;
	"") printf '%s' '-'; return ;;
	esac
	_pr=$(sum_get protect "$1") _l1=$(sum_get lock1 "$1") _l2=$(sum_get lock2 "$1")
	[ -n "$_l1" ] || { _l1=$_pr; _l2=$_pr; }
	if [ "$_pr" = node ]; then
		_lk=$(pad "$(t st_node)" 12) # a node needs no locks: one cell over the lock columns
	else
		_lk="$(pad "$(mark "$_l1")" 4)$(pad "$(mark "$_l2")" 4)$(pad "$(mark3 "$(sum_get lock3 "$1")")" 4)"
	fi
	_pg=$(sum_get ping "$1")
	case "$_pg" in "" | -) _pg=- ;; *) _pg=$(t st_ms "$_pg") ;; esac
	_v=$(sum_get ver "$1") # gpx before 0.7.1 does not send its version
	if [ "$3" = noping ]; then
		printf '%s%s%s%s%s' "$(pad "$(mark "$(sum_get gp "$1")")" 4)" "$_lk" \
			"$(pad "$(mark "$(sum_get noupdate "$1")")" 5)" "$(pad "${_v:-<0.7.1}" 8)" \
			"$(exit_label "$(sum_get exit "$1")")"
		return
	fi
	printf '%s%s%s%s%s%s' "$(pad "$(mark "$(sum_get gp "$1")")" 4)" "$_lk" \
		"$(pad "$(mark "$(sum_get noupdate "$1")")" 5)" "$(pad "$_pg" 9)" "$(pad "${_v:-<0.7.1}" 8)" \
		"$(exit_label "$(sum_get exit "$1")")"
}

# cells for NAME from the hub cache (preferred hub first); empty when the hub has none
pc_cells_for() { # NAME STATUS-LINES
	_sl=$(printf '%s\n' "$2" | awk -F'\t' -v n="$1" '$1 == n {print $4; exit}')
	[ -n "$_sl" ] && status_cells "$_sl" "$1"
}

# Short list for the main screen: routers connected through our tunnels.
pc_list() {
	if [ -z "$(pc_hubs)" ]; then
		say "$(t pc_7)"
		return 0
	fi
	_all=$(pc_nodes_all)
	if [ -z "$_all" ]; then
		say "$(t pc_8)"
		return 0
	fi
	_sts=$(pc_status_all)
	pc_versions "$_sts"
	if ! pc_both; then
		pc_has_status "$_sts" && say "  $(pad "" 20)$(pad "" 7)$(pad "" 11)$(t st_head)"
		printf '%s\n' "$_all" | while IFS="$PC_TAB" read -r _n _p _s _h; do
			if [ "$_s" = online ]; then _st="✓ online"; else _st="✗ offline"; fi
			_c=""
			[ "$_s" = online ] && _c=$(pc_cells_for "$_n" "$_sts")
			say "  $(pad "$_n" 20)$(pad "$_p" 7)$(pad "$_st" 11)$_c"
		done
		pc_status_note "$_sts"
		return 0
	fi
	# two paths: one line per router, a column per path with its ping
	say "  $(pad "$(t col_router)" 15)$(pad "$(t pc_1)" 13)$(pad VPS 13)$(t st_head_both)"
	printf '%s\n' "$_all" | cut -f1 | awk '!seen[$0]++' | while read -r _n; do
		_line="  $(pad "$_n" 15)"
		_best=""
		for _h in self vps; do
			_st=$(printf '%s\n' "$_all" | awk -F'\t' -v n="$_n" -v h="$_h" '$1 == n && $4 == h {print $3; exit}')
			_sl=$(printf '%s\n' "$_sts" | awk -F'\t' -v n="$_n" -v h="$_h" '$1 == n && $5 == h {print $4; exit}')
			case "$_st" in
			"") _cell="—" ;;
			online)
				_pg=$(sum_get ping "$_sl")
				_cell="✓"
				case "$_pg" in "" | -) ;; *) _cell="✓ $(t st_ms "$_pg")" ;; esac
				[ -n "$_best" ] || _best=$_sl
				;;
			*) _cell="✗" ;;
			esac
			_line="$_line$(pad "$_cell" 13)"
		done
		[ -n "$_best" ] && _line="$_line$(status_cells "$_best" "$_n" noping)"
		say "$_line"
	done
	pc_status_note "$_sts"
}

# Ask the hub(s) to poll every router now (same as their 5-minute cron run).
pc_poll() {
	_hubs=$(pc_hubs)
	[ -n "$_hubs" ] || die "$(t pc_24)"
	say "$(t st_polling)"
	for _h in $_hubs; do
		if pc_hub "$_h" nosudo poll </dev/null >/dev/null 2>&1; then
			ok "$(pc_hub_short "$_h")"
		else
			warn "$(t st_poll_fail "$(pc_hub_short "$_h")")"
		fi
	done
}

# "Versions: this PC gpx X · PC server gpx-hub Y · VPS gpx-hub Z"
pc_versions() { # STATUS-LINES
	_v=""
	for _h in $(pc_hubs); do
		_hv=$(printf '%s\n' "$1" | awk -F'\t' -v h="$_h" '$1 == "@hubver" && $5 == h {sub(/^ver=/, "", $4); print $4; exit}')
		_v="$_v · $(t pv_hub "$(pc_hub_short "$_h")" "${_hv:-?}")"
	done
	say "$(t pv_line "$GPG_VERSION" "$_v")"
}

pc_has_status() { printf '%s\n' "$1" | grep -q '^[^@]'; } # any router line (not only @hubver)

pc_status_note() { # STATUS-LINES: how old the hub data is
	pc_has_status "$1" || { say "$(t st_none_pc)"; return 0; }
	_age=$(printf '%s\n' "$1" | awk -F'\t' '$1 != "@hubver" && (!n++ || $2 < m) {m = $2} END {print m + 0}')
	say "$(t st_age "$_age")"
}

# Full table: asks every online router for its state (gpx summary) over SSH.
pc_table() {
	[ -n "$(pc_hubs)" ] || { say "$(t pc_10)"; return 0; }
	_nodes=$(pc_nodes)
	[ -n "$_nodes" ] || { say "$(t pc_11)"; return 0; }
	say "$(pad "#" 4)$(pad "$(t col_router)" 17)$(pad "$(t col_link)" 11)$(pad "$(t st_head)" 59)$(pad "$(t col_role)" 9)$(pad "$(t col_fw)" 10)$(t col_wan)"
	_i=0
	printf '%s\n' "$_nodes" | while IFS="$PC_TAB" read -r _n _p _s _h; do
		_i=$((_i + 1))
		_lk=$(pc_link_label "$_s" "$_h")
		if [ "$_s" != online ]; then
			say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "$_lk" 11)-"
			continue
		fi
		_ph=$(hc "$_h" HOST)
		safe_host "$_ph" || _ph=""
		_sum=$(pc_ssh_to "$_h" "$_n" "$_p" "gpx summary${_ph:+ --ping $_ph}" batch </dev/null 2>/dev/null | tr -d '\r' | grep '^model=' | tail -1)
		if [ -z "$_sum" ]; then
			say "$(t pc_13 "$(pad "$_i" 4)" "$(pad "$_n" 17)" "$(pad "$_lk" 11)")"
			continue
		fi
		say "$(pad "$_i" 4)$(pad "$_n" 17)$(pad "$_lk" 11)$(pad "$(status_cells "$_sum" "$_n")" 59)$(pad "$(sum_label role "$(sum_get role "$_sum")")" 9)$(pad "$(sum_get fw "$_sum")" 10)$(exit_label "$(sum_get wan "$_sum")")"
	done
}

# pad TEXT WIDTH: left-align by terminal columns (Cyrillic/✓ = 1 column, CJK = 2)
pad() {
	# CJK (UTF-8 lead bytes E3-E9, fullwidth forms EF) take two terminal columns
	# "\n": an empty text is one empty line for awk, not no input (then it pads too)
	printf '%s\n' "$1" | LC_ALL=C awk -v w="$2" '{ t = $0; gsub(/[\200-\277]/, "", t); u = $0
		n = w - length(t) - gsub(/[\343-\351\357]/, "", u); if (n < 1) n = 1
		s = $0; for (i = 0; i < n; i++) s = s " "; printf "%s", s }'
}

sum_get() { printf '%s\n' "$2" | tr ' ' '\n' | sed -n "s/^$1=//p" | head -1; }
sum_label() {
	case "$1:$2" in
	protect:on) printf "$M_pc_14" ;;
	protect:off) printf "$M_pc_15" ;;
	protect:partial) printf "$M_pc_16" ;;
	protect:node) printf "$M_pc_17" ;;
	noupdate:on) printf "$M_pc_18" ;;
	noupdate:off) printf "$M_pc_19" ;;
	role:primary) printf "$M_pc_17" ;;
	role:secondary) printf "$M_mn_9" ;;
	*) printf '%s' "${2:--}" ;;
	esac
}

# Other hosts set up by hand in ~/.ssh/config (not gpx tunnels).
pc_direct_list() {
	_d=$(pc_direct_hosts)
	if [ -z "$_d" ]; then say "$(t pc_20)"; return 0; fi
	say "$(t pc_21)"
	printf '%s\n' "$_d" | awk '{printf "  %d) %s\n", NR, $0}'
	printf "$M_pc_22"
	read -r _c || return 0
	case "$_c" in "" | *[!0-9]*) return 0 ;; esac
	_h=$(printf '%s\n' "$_d" | sed -n "${_c}p")
	[ -n "$_h" ] && ssh "$_h"
}

# both hubs: ask which one; one hub: that one
pc_ask_hub() {
	if ! pc_both; then pc_hubs; return; fi
	printf "$M_pc_23" >&2
	read -r _c || return 1
	case "$_c" in 1) echo self ;; 2) echo vps ;; *) return 1 ;; esac
}

# Give a name to a live tunnel without a name (shown as port-NNNN).
pc_import() {
	[ -n "$(pc_hubs)" ] || die "$(t pc_24)"
	printf "$M_pc_25"; read -r _p || _p=""
	printf "$M_pc_26"; read -r _n || _n=""
	valid_port "$_p" && valid_name "$_n" || die "$(t pc_27)"
	_h=$(pc_ask_hub) || die "$(t pc_28)"
	pc_hub_tty "$_h" import "$_n" "$_p"
}

pc_check_hub() { # HUB
	head1 "$(t pc_29 "$(pc_hub_desc1 "$1")")"
	_hh=$(hc "$1" HOST) _hp=$(hc "$1" SSH_PORT)
	[ -n "$_hh" ] || { info "$(t mn_11)"; return 0; }
	if ping -c 3 -W 2 "$_hh" >/dev/null 2>&1; then ok "ping $_hh"; else warn "$(t pc_30 "$_hh")"; fi
	if nc -z -w 5 "$_hh" "$_hp" 2>/dev/null; then ok "$(t pc_31 "$_hh" "$_hp")"; else bad "$(t pc_32 "$_hh" "$_hp")"; fi
	if [ "$1" = vps ]; then
		if ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$_hp" "$(pc_vps_target)" true 2>/dev/null; then
			ok "$(t pc_33)"; else bad "$(t pc_34 "$(pc_vps_target)")"; fi
	fi
	[ "$1" = self ] && pc_check_forward "$_hh" "$_hp"
	return 0
}

# Is the port forward to this PC reachable from the internet? Only a host outside
# the home network can tell, so ask the VPS when there is one.
pc_check_forward() { # HOST PORT
	if [ -z "$(hc vps HOST)" ]; then
		info "$(t pc_35)"
		return 0
	fi
	if ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$(hc vps SSH_PORT)" "$(pc_vps_target)" "nc -z -w 5 $1 $2" </dev/null 2>/dev/null; then
		ok "$(t pc_36 "$1" "$2")"
	else
		bad "$(t pc_37 "$1" "$2")"
		pc_forward_hint "$2"
	fi
}

pc_check() {
	_hubs=$(pc_hubs)
	[ -n "$_hubs" ] || { head1 "$(t pc_38)"; info "$(t pc_39)"; }
	for _h in $_hubs; do pc_check_hub "$_h"; done
	head1 "$(t pc_40)"
	pc_nodes_all | while IFS="$PC_TAB" read -r _n _p _s _h; do
		_t=$_n
		pc_both && _t="$(t pc_41 "$_n" "$(pc_hub_short "$_h")")"
		if [ "$_s" != online ]; then bad "$(t pc_42 "$_t")"; continue; fi
		if pc_ssh_to "$_h" "$_n" "$_p" true batch </dev/null 2>/dev/null; then
			ok "$(t pc_43 "$_t")"
		else
			warn "$(t pc_44 "$_t")"
		fi
	done
	for d in $(pc_direct_hosts); do
		if ssh -o BatchMode=yes -o ConnectTimeout=6 "$d" true </dev/null 2>/dev/null; then ok "$(t pc_45 "$d")"
		else info "$(t pc_46 "$d")"; fi
	done
	return 0
}

pc_key_ensure() {
	[ -f "$PC_KEY.pub" ] && return 0
	say "$(t pc_47 "$PC_KEY")"
	ssh-keygen -q -t ed25519 -N "" -f "$PC_KEY" || die "ssh-keygen"
}

# Router side of "put keys" (same as gpx-hub): keys from stdin, each added once.
PC_KEY_REMOTE='umask 077
if [ -d /etc/dropbear ]; then f=/etc/dropbear/authorized_keys; else mkdir -p ~/.ssh; f=~/.ssh/authorized_keys; fi
touch "$f"; [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ] && echo >>"$f"
n=0; while read -r k; do case "$k" in ssh-*|ecdsa-*) ;; *) continue ;; esac
b=${k#* }; b=${b%% *}; grep -qF "$b" "$f" || { printf "%s\n" "$k" >>"$f"; n=$((n + 1)); }; done
chmod 600 "$f"; echo "GPXK $n"'

# keep only plain public keys (type body comment); options like command=... never pass
pc_clean_keys() {
	awk '$1 ~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$/ && $2 ~ /^[A-Za-z0-9+\/=]+$/ && !seen[$2]++ {
		c = $3; gsub(/[^A-Za-z0-9@._-]/, "", c); print $1, $2, (c == "" ? "gpx" : c) }'
}

pc_key_ok() { pc_ssh_to "$1" "$2" "$3" true batch </dev/null >/dev/null 2>&1; } # HUB NAME PORT

# Put this PC's public key on a router (asks the router root password once).
pc_send_key() { # NAME | all
	if [ -z "$1" ] || [ "$1" = all ]; then
		_rc=0
		for _r in $(pc_nodes | cut -f1); do say "== $_r =="; (pc_send_key "$_r") || _rc=1; done
		return $_rc
	fi
	_l=$(pc_node_line "$1")
	[ -n "$_l" ] || die "$(t pc_48 "$1")"
	IFS="$PC_TAB" read -r _n _p _s _h <<EOF
$_l
EOF
	[ "$_s" = online ] || { warn "$(t pc_4 "$1")"; return 1; }
	if pc_key_ok "$_h" "$1" "$_p"; then ok "$(t key_already "$1")"; return 0; fi
	pc_key_ensure
	say "$(t pc_50 "$1")"
	pc_ssh_to "$_h" "$1" "$_p" "$PC_KEY_REMOTE" <"$PC_KEY.pub" || { bad "$(t key_fail "$1")"; return 1; }
	if pc_key_ok "$_h" "$1" "$_p"; then ok "$(t pc_51 "$1")"; else bad "$(t key_fail "$1")"; return 1; fi
}

# Router side of "update gpx" (same as gpx-hub).
PC_UPD_REMOTE='v1=$(gpx version 2>/dev/null); gpx update "$REF" >/tmp/gpx-update.log 2>&1; rc=$?
echo "GPXV ${v1#gpx } -> $(gpx version 2>/dev/null | sed "s/^gpx //")"
[ "$rc" = 0 ] || tail -3 /tmp/gpx-update.log | tr -d "\000-\010\013-\037\177"; exit "$rc"'

# Run "gpx update" on every (or one) router through its tunnel, with this PC's key.
pc_update_routers() { # [NAME|all] [-y] in any order
	_who=""
	for _x in "$@"; do if [ "$_x" = -y ]; then ASSUME_YES=1; else _who=$_x; fi; done
	set -- "$_who"
	_nodes=$(pc_nodes)
	[ -n "$_nodes" ] || { say "$(t pc_11)"; return 0; }
	if [ -n "$1" ] && [ "$1" != all ]; then
		_nodes=$(printf '%s\n' "$_nodes" | awk -F'\t' -v n="$1" '$1 == n')
		[ -n "$_nodes" ] || die "$(t pc_48 "$1")"
	fi
	_cnt=$(printf '%s\n' "$_nodes" | grep -c .)
	if [ -t 0 ]; then confirm "$(t up_confirm "$_cnt")" || return 1; fi
	_ok=0
	_tmp=$(mktemp) || die "mktemp"
	printf '%s\n' "$_nodes" >"$_tmp"
	while IFS="$PC_TAB" read -r _n _p _s _h; do
		if [ "$_s" != online ]; then say "$(t key_offline "$_n")"; continue; fi
		if ! pc_key_ok "$_h" "$_n" "$_p"; then say "$(t up_nokey_pc "$_n")"; continue; fi
		say "$(t up_run "$_n")"
		_out=$(pc_ssh_to "$_h" "$_n" "$_p" "REF=v$GPG_VERSION; $PC_UPD_REMOTE" batch </dev/null 2>&1)
		_rc=$?
		_vl=$(printf '%s\n' "$_out" | sed -n 's/^GPXV //p' | tail -1)
		if [ "$_rc" = 0 ]; then
			say "$(t up_ok "$_n" "${_vl:-?}")"
			_ok=$((_ok + 1))
		else
			say "$(t up_fail "$_n")"
			printf '%s\n' "$_out" | grep -v '^GPXV ' | sed 's/^/      /'
		fi
	done <"$_tmp"
	rm -f "$_tmp"
	say ""
	say "$(t up_done "$_ok" "$_cnt")"
	# the hub refreshes its status table now instead of in up to 5 minutes
	for _h in $(pc_hubs); do pc_hub "$_h" nosudo poll </dev/null >/dev/null 2>&1; done
	return 0
}

# Sync with the meeting server(s): the PC key goes to the server's list, the server's keys
# come here, the server spreads them to its routers, this PC adds them where only it has a
# key, and ~/.ssh/config gets every router. Private keys never leave their device.
pc_sync() {
	_hubs=$(pc_hubs)
	[ -n "$_hubs" ] || die "$(t pc_24)"
	pc_key_ensure
	_all=$(mktemp) || die "mktemp"
	cat "$PC_KEY.pub" >"$_all"
	_hk=$(mktemp) || die "mktemp"
	for _h in $_hubs; do
		head1 "$(pc_hub_desc1 "$_h")"
		if ! pc_hub "$_h" nosudo keys </dev/null 2>/dev/null | tr -d '\r' | pc_clean_keys >"$_hk"; then
			warn "$(t sy_old_hub)"
			continue
		fi
		# whoever is on the server list gets root on every router: show it, ask once
		say "$(t sy_list)"
		{ cat "$PC_KEY.pub"; cat "$_hk"; } | pc_clean_keys | awk '{printf "        %s  %s...\n", $3, substr($2, 1, 24)}'
		confirm "$(t sy_confirm)" || { rm -f "$_all" "$_hk"; return 1; }
		pc_hub "$_h" nosudo trust - <"$PC_KEY.pub" 2>&1 | tr -d '\r'
		cat "$_hk" >>"$_all"
		pc_hub "$_h" nosudo sync </dev/null 2>&1 | tr -d '\r'
	done
	rm -f "$_hk"
	head1 "$(t sy_from_pc)"
	_nodes=$(pc_nodes)
	printf '%s\n' "$_nodes" | while IFS="$PC_TAB" read -r _n _p _s _h; do
		[ -n "$_n" ] && [ "$_s" = online ] || continue
		if ! pc_key_ok "$_h" "$_n" "$_p"; then say "$(t up_nokey_pc "$_n")"; continue; fi
		_r=$(pc_clean_keys <"$_all" | pc_ssh_to "$_h" "$_n" "$_p" "$PC_KEY_REMOTE" batch 2>/dev/null | sed -n 's/^GPXK //p' | tail -1)
		if [ -n "$_r" ]; then say "$(t sy_pushed "$_n" "$_r")"; else say "$(t sy_fail "$_n")"; fi
	done
	rm -f "$_all"
	head1 "~/.ssh/config"
	pc_sshconfig_update
}

# Reboot routers through their tunnels (key login). The tunnels come back by themselves.
PC_REBOOT_REMOTE='(sleep 2; reboot) </dev/null >/dev/null 2>&1 & echo GPXR'

pc_reboot_routers() { # [NAME|all] [-y] in any order
	_who=""
	for _x in "$@"; do if [ "$_x" = -y ]; then ASSUME_YES=1; else _who=$_x; fi; done
	set -- "$_who"
	_nodes=$(pc_nodes)
	[ -n "$_nodes" ] || { say "$(t pc_11)"; return 0; }
	if [ -n "$1" ] && [ "$1" != all ]; then
		_nodes=$(printf '%s\n' "$_nodes" | awk -F'\t' -v n="$1" '$1 == n')
		[ -n "$_nodes" ] || die "$(t pc_48 "$1")"
	fi
	say "$(t rb_warn "$(printf '%s\n' "$_nodes" | grep -c .)")"
	confirm "$(t rb_confirm)" || return 1
	_tmp=$(mktemp) || die "mktemp"
	printf '%s\n' "$_nodes" >"$_tmp"
	while IFS="$PC_TAB" read -r _n _p _s _h; do
		if [ "$_s" != online ]; then say "$(t key_offline "$_n")"; continue; fi
		if ! pc_key_ok "$_h" "$_n" "$_p"; then say "$(t up_nokey_pc "$_n")"; continue; fi
		if pc_ssh_to "$_h" "$_n" "$_p" "$PC_REBOOT_REMOTE" batch </dev/null 2>/dev/null | grep -q GPXR; then
			say "$(t rb_ok "$_n")"
		else
			say "$(t rb_fail "$_n")"
		fi
	done <"$_tmp"
	rm -f "$_tmp"
}

# Direct path PC <-> router without the VPS: register routers that only have a VPS
# tunnel on this PC's own gpx-hub too and give them the answer over the VPS path.
# The router starts a second tunnel (gpx link add); the VPS one is not restarted.
pc_add_direct() { # NAME | all
	case " $(pc_hubs) " in *" self "*) ;; *) die "$(t dp_need_self)" ;; esac
	_all=$(pc_nodes_all)
	_want=$(printf '%s\n' "$_all" | awk -F'\t' -v only="$1" '
		$4 == "self" {self[$1] = 1} $4 == "vps" && $3 == "online" {vps[$1] = $2; order[++n] = $1}
		END {for (i = 1; i <= n; i++) { r = order[i]; if (!(r in self) && (only == "all" || only == "" || only == r)) print r "\t" vps[r] }}')
	[ -n "$_want" ] || { say "$(t dp_none)"; return 0; }
	confirm "$(t dp_confirm "$(printf '%s\n' "$_want" | grep -c .)" "$(hc self HOST):$(hc self SSH_PORT)")" || return 1
	_tmp=$(mktemp) || die "mktemp"
	_done=""
	# a for loop: the steps below may ask (sudo) and must not eat a loop's stdin
	for _n in $(printf '%s\n' "$_want" | cut -f1); do
		_p=$(printf '%s\n' "$_want" | awk -F'\t' -v n="$_n" '$1 == n {print $2; exit}')
		if ! pc_key_ok vps "$_n" "$_p"; then say "$(t up_nokey_pc "$_n")"; continue; fi
		_can=$(pc_ssh_to vps "$_n" "$_p" 'grep -q link_add_answer /etc/gpguard/lib/link.sh && echo yes' batch </dev/null 2>/dev/null)
		[ "$_can" = yes ] || { say "$(t dp_old "$_n")"; continue; }
		_pk=$(pc_ssh_to vps "$_n" "$_p" "dropbearkey -y -f /etc/gpguard/id_dropbear 2>/dev/null | grep -E '^(ssh-|ecdsa-)'" batch </dev/null 2>/dev/null |
			awk 'NR == 1 {print $1, $2}')
		case "$_pk" in ssh-*" "* | ecdsa-*" "*) ;; *) say "$(t dp_fail "$_n")"; continue ;; esac
		_ok=$(pc_hub self nosudo show "$_n" </dev/null 2>/dev/null | tr -d '\r' | grep '^GPX-OK ' | tail -1)
		if [ -z "$_ok" ]; then
			pc_hub_tty self add "GPX-JOIN v1 $_n $_pk" 2>&1 | tee "$_tmp"
			_ok=$(tr -d '\r' <"$_tmp" | grep '^GPX-OK ' | tail -1)
		fi
		case "$_ok" in "GPX-OK v1 $_n "*) ;; *) say "$(t dp_fail "$_n")"; continue ;; esac
		case "$_ok" in *[!A-Za-z0-9.\ -]*) say "$(t dp_fail "$_n")"; continue ;; esac
		if pc_ssh_to vps "$_n" "$_p" "gpx -y link add '$_ok'" batch </dev/null 2>/dev/null | grep -q '^OK '; then
			say "$(t dp_added "$_n" "$(printf '%s' "$_ok" | awk '{print $7}')")"
			_done="$_done $_n"
		else
			say "$(t dp_fail "$_n")"
		fi
	done
	rm -f "$_tmp"
	[ -n "$_done" ] || return 0
	say ""
	say "$(t dp_wait)"
	sleep 20
	_live=$(pc_hub self nosudo list --raw </dev/null 2>/dev/null)
	for _n in $_done; do
		if printf '%s\n' "$_live" | awk -F'\t' -v n="$_n" '$1 == n && $3 == "online" {f = 1} END {exit !f}'; then
			say "$(t dp_up "$_n")"
		else
			say "$(t dp_down "$_n")"
		fi
	done
	pc_sshconfig_update
}

# Register a router on every active hub and print ONE line for the router to paste.
pc_add_router() {
	_hubs=$(pc_hubs)
	[ -n "$_hubs" ] || die "$(t pc_24)"
	say "$(t pc_52)"
	read -r _j || _j=""
	case "$_j" in GPX-JOIN\ *) ;; *) die "$(t pc_53)" ;; esac
	case "$_j" in *[!A-Za-z0-9+/=.\ -]*) die "$(t pc_54)" ;; esac
	_name=$(printf '%s\n' "$_j" | awk '{print $3}')
	valid_name "$_name" || die "$(t pc_55)"
	_answer=""
	_tmp=$(mktemp) || die "mktemp"
	for _h in $_hubs; do
		say ""
		say "== $(pc_hub_desc1 "$_h") =="
		_ok=$(pc_hub "$_h" nosudo show "$_name" 2>/dev/null | tr -d '\r' | grep '^GPX-OK ' | tail -1)
		if [ -n "$_ok" ]; then
			info "$(t pc_56 "$_name")"
		else
			pc_hub_tty "$_h" add "$_j" 2>&1 | tee "$_tmp"
			_ok=$(tr -d '\r' <"$_tmp" | grep '^GPX-OK ' | tail -1)
		fi
		if [ -n "$_ok" ]; then _answer="${_answer:+$_answer }$_ok"; else bad "$(t pc_57)"; fi
	done
	rm -f "$_tmp"
	[ -n "$_answer" ] || die "$(t pc_58)"
	say ""
	say "================================================================"
	say "$(t pc_59)"
	say ""
	say "$_answer"
	say "================================================================"
}

pc_setup_vps() {
	printf "$M_pc_60"; read -r _h || _h=""
	safe_host "$_h" || die "$(t pc_61)"
	printf "$M_pc_62"; read -r _p || _p=""
	_p=${_p:-22}
	valid_port "$_p" || die "$(t pc_63)"
	printf "$M_pc_64" "$(id -un)"; read -r _u || _u=""
	_u=${_u:-$(id -un)}
	safe_user "$_u" || die "$(t pc_65)"
	ssh -o ConnectTimeout=10 -p "$_p" "$_u@$_h" true || die "$(t pc_66 "$_u" "$_h" "$_p")"
	pc_set VPS_HOST "$_h"; pc_set VPS_SSH_PORT "$_p"; pc_set VPS_ADMIN "$_u"
	if ssh -p "$_p" "$_u@$_h" 'command -v gpx-hub' >/dev/null 2>&1; then
		ok "$(t pc_67)"
	else
		say "$(t pc_68)"
		ssh -t -p "$_p" "$_u@$_h" "sudo sh -c \"\$(curl -fsSL $GPX_HUB_URL)\" gpx-hub --lang $GPX_LANG_CUR install" || die "$(t pc_69)"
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
	say "$(t pc_70)"
	say "$(t pc_71)"
	say "$(t pc_72 "$([ "$_gw" = - ] && echo 192.168.1.1 || echo "$_gw")")"
	say ""
	say "$(t pc_73)"
	say "$(t pc_74 "$_mac" "$_dev")"
	say "$(t pc_75 "$_ip")"
	say "$(t pc_76)"
	say ""
	say "$(t pc_77)"
	say "$(t pc_78 "$1" "$_ip" "$1")"
	say ""
	say "$(t pc_79)"
	say "$(t pc_80)"
	say "$(t pc_81)"
}

pc_setup_self() {
	say "$(t pc_82)"
	sudo sh "$GPG_ROOT/hub/gpx-hub" --lang "$GPX_LANG_CUR" install || die "$(t pc_83)"
	_hc=$(sed -n 's/^HUB_HOST=//p' /etc/gpx-hub/hub.conf 2>/dev/null)
	_hp=$(sed -n 's/^HUB_SSH_PORT=//p' /etc/gpx-hub/hub.conf 2>/dev/null)
	[ -n "$_hc" ] || die "$(t pc_84)"
	pc_set SELF_HOST "$_hc"; pc_set SELF_SSH_PORT "${_hp:-22}"
	pc_forward_hint "${_hp:-22}"
}

pc_use_hub() { # self | vps | both
	pc_conf_migrate
	case "$1" in
	self) pc_setup_self || return 1 ;;
	vps) pc_setup_vps || return 1 ;;
	both)
		if [ -n "$(hc self HOST)" ]; then ok "$(t pc_85 "$(pc_hub_desc1 self)")"; else pc_setup_self || return 1; fi
		if [ -n "$(hc vps HOST)" ]; then ok "$(t pc_86 "$(pc_hub_desc1 vps)")"; else pc_setup_vps || return 1; fi
		;;
	esac
	pc_set HUB_MODE "$1"
	ok "$(t pc_87 "$(pc_hub_desc)")"
	# take over what the server already has: routers, keys, ~/.ssh/config
	(pc_sync) || true
	[ "$1" = both ] && say "$(t pc_88)"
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
	ok "$(t pc_89 "$PC_SSH_CONFIG")"
}

# Host names the user already has outside the gpx block: never shadow them.
ssh_hosts_taken() { # FILE BEGIN-MARK
	[ -f "$1" ] || return 0
	awk -v b="$2" 'index($0, b) == 1 {skip = 1} !skip && tolower($1) == "host" {for (i = 2; i <= NF; i++) print $i}
		/^# <<< gpx/ {skip = 0}' "$1"
}

pc_sshconfig_block() {
	_taken=" $(ssh_hosts_taken "$PC_SSH_CONFIG" '# >>> gpx >>>' | tr '\n' ' ') "
	say "# >>> gpx >>> (managed by gpx, do not edit inside)"
	if [ -n "$(hc vps HOST)" ] && pc_hubs | grep -q vps; then
		printf 'Host gpx-hub\n    HostName %s\n    Port %s\n    User %s\n' "$(hc vps HOST)" "$(hc vps SSH_PORT)" "$(hc vps ADMIN)"
	fi
	# gpx-NAME = preferred path; with two hubs also gpx-NAME-vps
	# main name = the path that is online now (this PC first), the other one gets -HUB
	pc_nodes_all | awk -F'\t' '{ line[NR] = $0; name[NR] = $1
			if (!($1 in main) || (st[$1] != "online" && $3 == "online")) { main[$1] = NR; st[$1] = $3 } }
		END { for (i = 1; i <= NR; i++) print line[i] "\t" (main[name[i]] == i ? "main" : "alt") }' |
		while IFS="$PC_TAB" read -r _n _p _s _h _kind; do
			_alias="gpx-$_n-$_h"
			[ "$_kind" = main ] && _alias="gpx-$_n $_alias"
			pc_both || _alias="gpx-$_n" # one hub: one path, no suffix
			# plain "ssh NAME" too, when that name is free
			[ "$_kind" = main ] && case "$_taken" in *" $_n "*) ;; *) _alias="$_alias $_n" ;; esac
			printf 'Host %s\n    HostName 127.0.0.1\n    Port %s\n    User root\n    HostKeyAlias gpx-%s\n' "$_alias" "$_p" "$_n"
			[ "$_h" = vps ] && printf '    ProxyJump gpx-hub\n'
		done
	say "# <<< gpx <<<"
}

pc_pick_router() { # prints chosen name (gpx routers only)
	_names=$(pc_nodes | cut -f1 | grep .)
	[ -n "$_names" ] || { say "$(t pc_90)" >&2; return 1; }
	printf '%s\n' "$_names" | awk '{printf "  %d) %s\n", NR, $0}' >&2
	printf "$M_pc_91" >&2
	read -r _c || return 1
	case "$_c" in *[!0-9]*) echo "$_c" ;; *) printf '%s\n' "$_names" | sed -n "${_c}p" ;; esac
}

menu_pc() {
	ui_init
	while :; do
		ui_title "$(t pc_92 "$GPG_VERSION")"
		say "$(t pc_93 "$(pc_hub_desc)")"
		say "$(t pc_94)"
		pc_list
		ui_line
		say "$(t pc_95)"
		say "$(t pc_96)"
		say "$(t pc_97)"
		say "$(t pc_98)"
		say "$(t pc_99)"
		say "$(t pc_100)"
		say "$(t pc_101)"
		say "$(t pc_102)"
		say "$(t pc_103)"
		say "$(t up_item)"
		say "$(t sy_item_pc)"
		say "$(t dp_item)"
		say "$(t rb_item)"
		say "$(t st_item_pc)"
		say "$(t pc_104)"
		say "$(t lang_item l)"
		say ""
		say "$(t mn_24)"
		ui_read
		case "$UI_IN" in
		1) _r=$(pc_pick_router) && [ -n "$_r" ] && (pc_connect "$_r"); ui_pause ;;
		2) ui_do pc_table ;;
		3) ui_do pc_check ;;
		4) printf '%s' "$(t key_which_pc)"; read -r _r || _r=""; (pc_send_key "${_r:-all}"); ui_pause ;;
		5) menu_pc_hub ;;
		6) ui_do pc_add_router ;;
		7) ui_do pc_import ;;
		8) ui_do pc_sshconfig_update ;;
		9) (pc_direct_list); ui_pause ;;
		s | S) ui_do pc_sync ;;
		p | P) printf '%s' "$(t key_which_pc)"; read -r _r || _r=""; ui_do pc_add_direct "${_r:-all}" ;;
		r | R) printf '%s' "$(t key_which_pc)"; read -r _r || _r=""; ui_do pc_reboot_routers "${_r:-all}" ;;
		u | U) printf '%s' "$(t key_which_pc)"; read -r _r || _r=""; ui_do pc_update_routers "${_r:-all}" ;;
		o | O) ui_do pc_poll ;;
		d | D) menu_switch_device; [ "$GPX_SWITCH" = 1 ] && return 0 ;;
		l | L) lang_choose ;;
		h | H | '?') ui_do help_pc ;;
		q | Q | 0) return 0 ;;
		esac
	done
}

menu_pc_hub() {
	ui_title "$(t pc_29 "$(pc_hub_desc)")"
	say "$(t pc_105)"
	say "$(t pc_106)"
	say "$(t pc_107)"
	say "$(t pc_108)"
	say "$(t mn_32)"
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
		ui_title "$(t pc_109 "$GPG_VERSION")"
		say "$(t pc_110)"
		say "$(t pc_111)"
		say "$(t pc_112)"
		say "$(t lang_item 4)"
		say "$(t pc_113)"
		ui_read
		case "$UI_IN" in
		1) if command -v gpx-hub >/dev/null 2>&1; then sudo gpx-hub --lang "$GPX_LANG_CUR"; else say "$(t pc_114)"; ui_pause; fi ;;
		2) ui_do sudo sh "$GPG_ROOT/hub/gpx-hub" --lang "$GPX_LANG_CUR" install ;;
		3) menu_switch_device; [ "$GPX_SWITCH" = 1 ] && return 0 ;;
		4) lang_choose ;;
		q | Q | 0) return 0 ;;
		esac
	done
}

help_pc() {
	printf '%s\n' "$M_pc_txt_1"
}
