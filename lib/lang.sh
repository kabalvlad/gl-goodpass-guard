# shellcheck shell=sh
# UI language: ru (source), en, zh, es. Strings live in $GPG_ROOT/lang/<code>.sh as M_<key>.
# Loading order ru -> en -> chosen, so a string missing in a translation falls back to English.
# Chosen on first run (before the device type), remembered, can be changed from the menu.

lang_valid() { case "$1" in ru | en | zh | es) return 0 ;; esac; return 1; }

lang_file() {
	if [ -n "$GPX_LANG_FILE" ]; then echo "$GPX_LANG_FILE"; else echo "$(dirname "$(dev_file)")/language"; fi
}

lang_saved() { cat "$(lang_file)" 2>/dev/null; }

# from the system locale; routers usually have none -> English
lang_guess() {
	case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in
	ru* | be* | uk*) echo ru ;;
	zh*) echo zh ;;
	es*) echo es ;;
	*) echo en ;;
	esac
}

lang_cur() {
	_lc=${GPX_LANG:-$(lang_saved)}
	lang_valid "$_lc" || _lc=$(lang_guess)
	echo "$_lc"
}

lang_load() {
	_ll=${1:-$(lang_cur)}
	# shellcheck source=/dev/null
	. "$GPG_ROOT/lang/ru.sh"
	# shellcheck source=/dev/null
	[ "$_ll" = ru ] || . "$GPG_ROOT/lang/en.sh"
	case "$_ll" in
	zh | es)
		# shellcheck source=/dev/null
		. "$GPG_ROOT/lang/$_ll.sh"
		;;
	esac
	GPX_LANG_CUR=$_ll
}

# t KEY [ARGS...]: print the string KEY of the current language (a printf format).
t() {
	eval "_tf=\${M_$1-}"
	shift
	# shellcheck disable=SC2059 # the catalog value IS the format
	printf "$_tf" "$@"
}

lang_name() {
	case "$1" in ru) printf 'Русский' ;; en) printf 'English' ;; zh) printf '中文' ;; es) printf 'Español' ;; esac
}

lang_set() {
	lang_valid "$1" || die "language: ru, en, zh, es"
	mkdir -p "$(dirname "$(lang_file)")"
	echo "$1" >"$(lang_file)"
	lang_load "$1"
	say "$(t lang_now "$(lang_name "$1")")"
}

# The question itself is in all four languages: nothing is chosen yet.
lang_choose() {
	ui_init
	_lg=$(lang_guess)
	ui_title "gpx $GPG_VERSION — Язык / Language / 语言 / Idioma"
	say "  1) Русский"
	say "  2) English"
	say "  3) 中文"
	say "  4) Español"
	say ""
	say "  Enter = $(lang_name "$_lg")"
	ui_read "[1/2/3/4]:"
	case "$UI_IN" in
	1) lang_set ru ;;
	2) lang_set en ;;
	3) lang_set zh ;;
	4) lang_set es ;;
	"") lang_set "$_lg" ;;
	*) return 1 ;;
	esac
}

cmd_lang() {
	if [ -z "$1" ]; then
		say "$(t lang_now "$(lang_name "$(lang_cur)")")"
		return 0
	fi
	lang_set "$1"
}
