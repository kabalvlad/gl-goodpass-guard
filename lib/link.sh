# shellcheck shell=sh
# Reverse SSH tunnel router -> jump host, so the router (and other routers)
# can be reached by SSH through a PC with a public IP or a VPS.

LINK_KEY=${LINK_KEY:-$GPG_ROOT/id_dropbear}
LINK_INIT=${LINK_INIT:-$INITD/gpguard-link}
LINK_INIT_SRC=${LINK_INIT_SRC:-$GPG_ROOT/files/gpguard-link.init}
DROPBEAR_AUTH=${DROPBEAR_AUTH:-/etc/dropbear/authorized_keys}
LINK_LOCAL_BASE=10000 # "gpguard link ssh P" uses local port P+10000
LINK_SECS="link link2" # up to two meeting servers (e.g. the user PC and a VPS), one tunnel each

link_pubkey() { dropbearkey -y -f "$LINK_KEY" 2>/dev/null | grep -E '^(ssh-|ecdsa-)'; }

link_key_ensure() {
	[ -f "$LINK_KEY" ] && return 0
	need_root
	run dropbearkey -t ed25519 -f "$LINK_KEY" >/dev/null 2>&1 ||
		run dropbearkey -t rsa -s 2048 -f "$LINK_KEY" >/dev/null || die "$(t ln_1)"
}

link_key() {
	link_key_ensure
	[ "$DRY" = 1 ] && return 0
	say "$(t ln_2)"
	link_pubkey
	_rp=$(gcfg_get link.rport)
	say ""
	say "$(t ln_3)"
	say "$(t ln_4)"
	say "restrict,port-forwarding,permitlisten=\"${_rp:-PORT}\",permitopen=\"127.0.0.1:*\" $(link_pubkey)"
}

# gpguard link setup HOST[:PORT] RPORT [USER]
link_setup() {
	[ -n "$1" ] && [ -n "$2" ] || die "$(t ln_5)"
	_host=${1%%:*}
	_port=22
	case "$1" in *:*) _port=${1##*:} ;; esac
	case "$_port$2" in *[!0-9]*) die "$(t ln_6)" ;; esac
	need_root
	say "$(t ln_7 "$_host" "$_port" "${3:-rtunnel}" "$2")"
	confirm "$(t ln_8)" || return 1
	gcfg_set "link.host=$_host"
	gcfg_set "link.port=$_port"
	gcfg_set "link.rport=$2"
	gcfg_set "link.user=${3:-rtunnel}"
	link_key
	say ""
	say "$(t ln_9)"
}

valid_name() { case "$1" in "" | *[!a-z0-9-]* | -*) return 1 ;; esac; [ ${#1} -le 32 ]; }
valid_port() { case "$1" in "" | *[!0-9]*) return 1 ;; esac; [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }

# Step 1: print a one-line request to paste into "gpx-hub add".
# Only the name is needed: the server address comes with its answer (step 2).
# A second argument (server address, gpx 0.3-0.6) is accepted and ignored.
link_join_request() { # NAME
	valid_name "$1" || die "$(t ln_10)"
	need_root
	link_key_ensure
	gcfg_set "link.name=$1"
	# a slot without the server answer is only a leftover of an old step 1
	for _s in $LINK_SECS; do
		[ -n "$(gcfg_get "$_s.rport")" ] && continue
		gcfg_del "$_s.host"
		gcfg_del "$_s.port"
	done
	[ "$DRY" = 1 ] && return 0
	say "$(t ln_13)"
	say ""
	say "GPX-JOIN v1 $1 $(link_pubkey | awk '{print $1, $2}')"
	say ""
	say "$(t ln_14)"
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
		[ "$1" = GPX-OK ] && [ "${2:-}" = v1 ] && [ $# -ge 7 ] || die "$(t ln_15)"
		valid_name "$3" || die "$(t ln_16)"
		safe_hostname "$4" || die "$(t ln_17)"
		valid_port "$5" && valid_port "$7" || die "$(t ln_18)"
		valid_name "$6" || die "$(t ln_19)"
		_cnt=$((_cnt + 1))
		[ "$_cnt" -le 2 ] || die "$(t ln_20)"
		_plan="$_plan$3 $4 $5 $6 $7
"
		shift 7
	done
	_mine=$(gcfg_get link.name)
	_new=$(printf '%s' "$_plan" | awk 'NR==1{print $1}')
	[ -z "$_mine" ] || [ "$_mine" = "$_new" ] || warn "$(t ln_21 "$_new" "$_mine")"
	need_root
	printf '%s' "$_plan" | while read -r _n _h _p _u _r; do
		say "$(t ln_22 "$_h" "$_p" "$_u" "$_n" "$_r")"
	done
	confirm "$(t ln_23)" || return 1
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

# gpx link add 'GPX-OK v1 NAME HOST PORT USER RPORT': one more meeting server (e.g. the
# user's PC next to the VPS). Only the new tunnel starts: procd keeps the running one,
# so a session that came in through it (the PC doing this) is not cut.
link_add_answer() {
	set -f
	# shellcheck disable=SC2086 # split the pasted line into fields on purpose
	set -- $1
	set +f
	[ "$1" = GPX-OK ] && [ "${2:-}" = v1 ] && [ $# = 7 ] || die "$(t ln_15)"
	valid_name "$3" || die "$(t ln_16)"
	safe_hostname "$4" || die "$(t ln_17)"
	valid_port "$5" && valid_port "$7" || die "$(t ln_18)"
	valid_name "$6" || die "$(t ln_19)"
	need_root
	_slot=""
	for _s in $LINK_SECS; do [ "$(gcfg_get "$_s.host")" = "$4" ] && { _slot=$_s; break; }; done
	if [ -z "$_slot" ]; then
		for _s in $LINK_SECS; do [ -z "$(gcfg_get "$_s.rport")" ] && { _slot=$_s; break; }; done
	fi
	[ -n "$_slot" ] || die "$(t ln_full)"
	# tunnels switched off by hand stay off: adding a server must not wake them up
	[ "$(gcfg_get link.enabled)" = 0 ] && [ -n "$(link_slots)" ] && die "$(t ln_add_off)"
	say "$(t ln_22 "$4" "$5" "$6" "$3" "$7")"
	confirm "$(t ln_23)" || return 1
	gcfg_set "$_slot.host=$4"
	gcfg_set "$_slot.port=$5"
	gcfg_set "$_slot.user=$6"
	gcfg_set "$_slot.rport=$7"
	[ -n "$(gcfg_get link.name)" ] || gcfg_set "link.name=$3"
	link_key_ensure
	gcfg_set link.enabled=1
	# a changed init file would restart the running tunnel too: keep the one in place
	[ -f "$LINK_INIT" ] || link_install_init
	run "$LINK_INIT" enable
	run "$LINK_INIT" start
	ok "$(t ln_added "$4")"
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
	cmp -s "$LINK_INIT_SRC" "$LINK_INIT" 2>/dev/null && return 0
	run cp "$LINK_INIT_SRC" "$LINK_INIT"
	run chmod +x "$LINK_INIT"
}

link_on() {
	need_root
	[ -n "$(gcfg_get link.host)" ] || die "$(t ln_24)"
	[ -n "$(gcfg_get link.rport)" ] || die "$(t ln_25)"
	say "$(t ln_26 "$(gcfg_get link.host)")"
	confirm "$(t ln_27)" || return 1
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
	confirm "$(t ln_28)" || return 1
	gcfg_set link.enabled=0
	[ -x "$LINK_INIT" ] || { say "$(t ln_29)"; return 0; }
	run "$LINK_INIT" stop
	run "$LINK_INIT" disable
	say "$(t ln_30)"
}

link_running() { pgrep -f "dbclient.*-i $LINK_KEY" >/dev/null 2>&1; }
link_running_to() { pgrep -f "dbclient.*-i $LINK_KEY.*@$1\$" >/dev/null 2>&1; }

link_status() {
	head1 "$(t ln_31)"
	_nm=$(gcfg_get link.name)
	if [ -z "$(link_slots)" ] && [ -n "$_nm" ]; then
		info "$(t ln_32 "$_nm")"
		warn "$(t ln_step2 "$_nm")"
	elif [ -n "$(link_slots)" ]; then
		info "$(t ln_32 "$_nm")"
		[ "$(gcfg_get link.enabled)" = 1 ] && info "$(t ln_33)" || info "$(t ln_34)"
		for _s in $(link_slots); do
			_h=$(gcfg_get "$_s.host")
			info "$(t ln_35 "$(gcfg_get "$_s.user")" "$_h" "$(gcfg_get "$_s.port")" "$(gcfg_get "$_s.rport")")"
			if link_running_to "$_h"; then ok "$(t ln_36 "$_h")"; else bad "$(t ln_37 "$_h")"; fi
		done
	else
		info "$(t ln_38)"
	fi
	[ -f "$LINK_KEY" ] && info "$(t ln_39 "$LINK_KEY")"
	_n=$(grep -c . "$DROPBEAR_AUTH" 2>/dev/null)
	info "$(t ln_40 "${_n:-0}" "$DROPBEAR_AUTH")"
	link_legacy_report
}

# Tunnels made by hand earlier (e.g. ssh/dbclient -R in rc.local).
link_legacy_report() {
	_p=$(ps w 2>/dev/null | grep -E '(dbclient|ssh|autossh) .*-R ' | grep -v -e grep -e "$LINK_KEY")
	[ -n "$_p" ] && { info "$(t ln_41)"; printf '%s\n' "$_p" | sed 's/^/        /'; }
	for f in "$RC_LOCAL" /etc/crontabs/root "$INITD"/*; do
		[ "$f" = "$LINK_INIT" ] && continue
		grep -qE '(dbclient|ssh|autossh) .*-R ' "$f" 2>/dev/null && info "$(t ln_42 "$f")"
	done
	return 0
}

# Allow a key (PC or another router) to log into this router.
link_authorize() {
	[ -n "$1" ] || die "$(t ln_43)"
	case "$1" in ssh-* | ecdsa-*) ;; *) die "$(t ln_44)" ;; esac
	need_root
	say "$(t ln_45 "$(printf '%s' "$1" | cut -c1-40)")"
	confirm "$(t ln_46)" || return 1
	run mkdir -p "$(dirname "$DROPBEAR_AUTH")"
	ensure_line "$DROPBEAR_AUTH" "$1"
	run chmod 600 "$DROPBEAR_AUTH"
	ok "$(t ln_47 "$DROPBEAR_AUTH")"
}

# From this router, SSH into another router that keeps its tunnel on the same jump host.
link_ssh() {
	[ -n "$1" ] || die "$(t ln_48)"
	case "$1" in "" | *[!0-9]*) die "$(t ln_49)" ;; esac
	[ "$1" -ge 1 ] && [ "$1" -le 55535 ] || die "$(t ln_50)"
	_h=$(gcfg_get link.host)
	[ -n "$_h" ] || die "$(t ln_51)"
	_lp=$(($1 + LINK_LOCAL_BASE)) # own local port per remote router
	dbclient -N -T -y -K 30 -i "$LINK_KEY" -p "$(gcfg_get link.port)" \
		-L "127.0.0.1:$_lp:127.0.0.1:$1" "$(gcfg_get link.user)@$_h" &
	_fw=$!
	trap 'kill "$_fw" 2>/dev/null' EXIT INT TERM
	sleep 4
	dbclient -y -i "$LINK_KEY" -p "$_lp" "${2:-root}@127.0.0.1"
}
