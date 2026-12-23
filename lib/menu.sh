# shellcheck shell=sh
# Interactive numbered menu (runs when gpx is started without arguments).

ui_init() {
	C_G="" C_R="" C_Y="" C_B="" C_0=""
	if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
		C_G=$(printf '\033[32m') C_R=$(printf '\033[31m') C_Y=$(printf '\033[33m')
		C_B=$(printf '\033[1m') C_0=$(printf '\033[0m')
	fi
}
st_on()   { printf '%s✓ %s%s' "$C_G" "$1" "$C_0"; }
st_off()  { printf '%s✗ %s%s' "$C_R" "$1" "$C_0"; }
st_warn() { printf '%s! %s%s' "$C_Y" "$1" "$C_0"; }
ui_clear() { [ -t 1 ] && printf '\033[H\033[2J'; return 0; }
ui_line()  { say "─────────────────────────────────────────────"; }
ui_title() { ui_clear; printf '%s %s%s\n' "$C_B" "$1" "$C_0"; ui_line; }
ui_read()  { printf '\n%s ' "${1:-$(t ui_choice)}"; read -r UI_IN || UI_IN=q; }
ui_pause() { printf "$M_mn_1"; read -r _ui_x || true; }
ui_do()    { say ""; ( "$@" ); ui_pause; } # subshell: "die" must not close the menu

# ---- one-line states for the main screen (fast, no network) ----

qs_protect() {
	case "$(protect_state)" in
	node) printf "$M_mn_2" ;;
	on) st_on "$(t mn_3)" ;;
	off) st_off "$(t mn_4)" ;;
	only1) st_warn "$(t lk_only 1)" ;;
	only2) st_warn "$(t lk_only 2)" ;;
	*) st_warn "$(t mn_5)" ;;
	esac
}

qs_lock() { # N
	if [ "$(lock_state "$1")" = on ]; then st_on "$(t lk_on)"; return; fi
	_l=$(lock_left "$1")
	if [ -n "$_l" ]; then st_warn "$(t lk_off_for "$_l")"; else st_off "$(t lk_off)"; fi
}
qs_tunnel() { if tunnel_up; then st_on "$(t lk_up)"; else st_off "$(t lk_down)"; fi; }
qs_base() { if base_present; then st_on "$(t lk_on)"; else st_off "$(t lk_off)"; fi; }

# Plain state of the kill switch: on | off | only1 | only2 | partial | node
protect_state() {
	[ "$(goodpass_identity)" = primary ] && { echo node; return; }
	_ks=$(lock2_state) _l1=$(lock1_state) _closed=0
	for s in $(wan_forwardings); do
		[ "$(uci -q get "firewall.$s.enabled")" = 0 ] && _closed=1
	done
	case "$_l1:$_ks" in
	on:on) echo on ;;
	on:off) echo only1 ;;
	off:on) if [ "$_closed" = 1 ]; then echo partial; else echo only2; fi ;;
	*) if [ "$_closed" = 1 ]; then echo partial; else echo off; fi ;;
	esac
}

# Round trip in ms from the router to its meeting server (asked by gpx-hub / the PC).
summary_ping() { # HOST [INTERFACE]
	case "$1" in "" | *[!A-Za-z0-9.:-]* | -*) echo -; return ;; esac
	ping -c 3 -W 2 ${2:+-I "$2"} "$1" 2>/dev/null | LC_ALL=C awk '/min\/avg/ {split($0, a, "= "); split(a[2], b, "/"); printf "%d", b[2] + 0.5; f = 1} END {if (!f) print "-"}'
}

# Public IP and country as the internet sees it: IP/CC, or "-".
# Cloudflare trace: no key, no DNS needed (IP literal), answers ip= and loc=.
EXIT_TRACE_URL=${EXIT_TRACE_URL:-https://1.1.1.1/cdn-cgi/trace}
summary_ipcc() { # [CURL-OPTIONS...]
	curl -s -m 6 "$@" "$EXIT_TRACE_URL" 2>/dev/null | tr -d '\r' | awk -F= '
		$1 == "ip" && $2 ~ /^[0-9a-fA-F.:]+$/ { ip = $2 }
		$1 == "loc" && $2 ~ /^[A-Z][A-Z]$/ { cc = $2 }
		END { if (ip == "") print "-"; else print ip "/" (cc == "" ? "?" : cc) }'
}

# Exit of the GoodPass bridge: node = its own WAN (its clients leave there);
# client = what goes through mptun0 (the router's own traffic bypasses the tunnel).
summary_exit() { # ROLE WAN
	case "$1" in
	primary) echo "$2" ;;
	secondary) if tunnel_up; then summary_ipcc --interface mptun0; else echo -; fi ;;
	*) echo - ;;
	esac
}

# Ping of the devices behind a client router: router -> tunnel -> node -> internet (ms or "-").
TUNNEL_PING_HOST=${TUNNEL_PING_HOST:-1.1.1.1}
summary_tping() { # ROLE
	if [ "$1" = secondary ] && tunnel_up; then summary_ping "$TUNNEL_PING_HOST" mptun0; else echo -; fi
}

# One line for the user computer's / server's router table (gpx summary [--ping HOST]).
# Older readers take the first fields only: new ones are added at the end.
router_summary() {
	_ph=""
	[ "$1" = --ping ] && _ph=$2
	if nu_all_listed; then _nu=on; else _nu=off; fi
	if tunnel_up; then _gp=up; else _gp=down; fi
	_role=$(goodpass_identity)
	_wan=$(summary_ipcc)
	printf 'model=%s fw=%s role=%s protect=%s noupdate=%s gp=%s lock1=%s lock2=%s ping=%s ver=%s exit=%s wan=%s tping=%s\n' \
		"$(tr -d ' \t\r\n' <"$HW_MODEL_FILE" 2>/dev/null || echo ?)" \
		"$(tr -d ' \t\r\n' </etc/glversion 2>/dev/null || echo ?)" \
		"$_role" "$(protect_state)" "$_nu" "$_gp" "$(lock1_state)" "$(lock2_state)" \
		"$(if [ -n "$_ph" ]; then summary_ping "$_ph"; else echo -; fi)" "$GPG_VERSION" \
		"$(summary_exit "$_role" "$_wan")" "$_wan" \
		"$(if [ -n "$_ph" ]; then summary_tping "$_role"; else echo -; fi)"
}

qs_noupdate() { if nu_all_listed; then st_on "$(t mn_6)"; else st_off "$(t mn_7)"; fi; }

qs_role() {
	case "$(goodpass_identity)" in
	primary) printf "$M_mn_8" ;;
	secondary) printf "$M_mn_9" ;;
	*) printf "$M_mn_10" ;;
	esac
}

qs_link() {
	if [ -z "$(link_slots)" ]; then
		_nm=$(gcfg_get link.name)
		if [ -n "$_nm" ]; then st_warn "$(t mn_step2 "$_nm")"; else printf "$M_mn_11"; fi
	else
		_all=0 _up=0
		for _s in $(link_slots); do
			_all=$((_all + 1))
			link_running_to "$(gcfg_get "$_s.host")" && _up=$((_up + 1))
		done
		if [ "$_all" -le 1 ] && [ "$_up" = 1 ]; then st_on "$(t mn_12 "$(gcfg_get link.name)" "$(gcfg_get link.rport)")"
		elif [ "$_all" -gt 1 ] && [ "$_up" = "$_all" ]; then st_on "$(t mn_13 "$(gcfg_get link.name)")"
		elif [ "$_up" -gt 0 ]; then st_warn "$(t mn_14 "$(gcfg_get link.name)" "$_up" "$_all")"
		else st_off "$(t mn_15 "$(gcfg_get link.name)")"; fi
	fi
}

menu_main() {
	ui_init
	while :; do
		ui_title "$(t mn_16 "$GPG_VERSION" "$(cat "$HW_MODEL_FILE" 2>/dev/null || hostname)" "$(cat /etc/glversion 2>/dev/null || echo ?)")"
		say "$(t mn_17 "$(qs_protect)")"
		say "$(t mn_18 "$(qs_noupdate)")"
		say "$(t mn_19 "$(qs_role)")"
		say "$(t mn_20 "$(qs_link)")"
		say "$(t mn_21)"
		say "$(t mn_22)"
		say "$(t mn_23)"
		say "$(t lang_item 8)"
		say ""
		say "$(t mn_24)"
		ui_read
		case "$UI_IN" in
		1) menu_protect ;;
		2) menu_noupdate ;;
		3) menu_role ;;
		4) menu_link ;;
		5) ui_do cmd_status ;;
		6) ui_do cmd_update ;;
		7) menu_switch_device; [ "$GPX_SWITCH" = 1 ] && break ;;
		8) lang_choose ;;
		h | H | '?') ui_do help_full ;;
		q | Q | 0 | exit) break ;;
		esac
	done
	ui_clear
}

menu_protect() {
	while :; do
		ui_title "$(t mn_25 "$(qs_protect)")"
		say "$(t lk_row_t "$(qs_tunnel)")"
		say "$(t lk_row_1 "$(qs_lock 1)")"
		say "$(t lk_row_2 "$(qs_lock 2)")"
		say "$(t lk_row_b "$(qs_base)")"
		ui_line
		say "$(t lk_m1)"
		say "$(t lk_m2)"
		say "$(t lk_m3)"
		say "$(t lk_m4)"
		say "$(t lk_m5)"
		say "$(t lk_m6)"
		say "$(t lk_m7)"
		say "$(t lk_m8)"
		say ""
		say "$(t mn_32)"
		ui_read
		case "$UI_IN" in
		1) ui_do protect_status ;;
		2) menu_lock_toggle 1 ;;
		3) menu_lock_toggle 2 ;;
		4) ui_do protect_on ;;
		5) ui_do protect_off ;;
		6) ui_do kst_up_run ;;
		7) ui_do kst_down ;;
		8) ui_do kst_clients 60 ;;
		0 | q | Q) return ;;
		esac
	done
}

# on -> ask for how long to switch it off (Enter = 10 min, 0 = until switched on by hand)
menu_lock_toggle() {
	if [ "$(lock_state "$1")" = off ]; then
		ui_do lock_set "$1" on
		return
	fi
	printf "$M_lk_ask_min" "$1"
	read -r _m || _m=""
	_m=${_m:-10}
	case "$_m" in *[!0-9]*) return ;; esac
	ui_do lock_set "$1" off "$_m"
}

menu_noupdate() {
	while :; do
		ui_title "$(t mn_33 "$(qs_noupdate)")"
		say "$(t mn_34)"
		say "$(t mn_35)"
		say "$(t mn_36)"
		say "$(t mn_37)"
		say ""
		say "$(t mn_32)"
		ui_read
		case "$UI_IN" in
		1) ui_do noupdate_status ;;
		2) ui_do noupdate_set on ;;
		3) ui_do noupdate_set off ;;
		4) ui_do noupdate_migrate ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_role() {
	while :; do
		ui_title "$(t mn_38 "$(qs_role)")"
		say "$(t mn_39)"
		say "$(t mn_40)"
		say "$(t mn_41)"
		say "$(t mn_42)"
		say ""
		say "$(t mn_32)"
		ui_read
		case "$UI_IN" in
		1) ui_do role_status ;;
		2) ui_do role_node ;;
		3) ui_do role_client ;;
		4) ui_do role_restore ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_link() {
	while :; do
		ui_title "$(t mn_43 "$(qs_link)")"
		say "$(t mn_44)"
		say "$(t mn_45)"
		say "$(t mn_46)"
		say ""
		say "$(t mn_47)"
		say "$(t mn_48)"
		say "$(t mn_49)"
		say "$(t mn_50)"
		say "$(t mn_51)"
		say ""
		say "$(t mn_32)"
		ui_read
		case "$UI_IN" in
		1) menu_link_request ;;
		2) menu_link_answer ;;
		3) ui_do link_status ;;
		4) ui_do link_on ;;
		5) ui_do link_off ;;
		6) printf "$M_mn_52"; read -r _k || _k=""; ui_do link_authorize "$_k" ;;
		7) printf "$M_mn_53"; read -r _p || _p=""; ui_do link_ssh "$_p" ;;
		0 | q | Q) return ;;
		esac
	done
}

menu_link_request() {
	_dn=$(gcfg_get link.name)
	[ -n "$_dn" ] || _dn=$(hostname | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9-')
	printf "$M_mn_54" "$_dn"
	read -r _n || _n=""
	[ -n "$_n" ] || _n=$_dn
	ui_do link_join_request "$_n"
}

menu_link_answer() {
	say "$(t mn_56)"
	read -r _a || _a=""
	ui_do link_join_answer "$_a"
}

kst_up_run() {
	ip netns list 2>/dev/null | grep -q "^$KST_NS" || kst_up
	kst_run
}
