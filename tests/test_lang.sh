# shellcheck shell=sh
# Languages: every catalog has the same keys and the same number of inserted values.

lang_keys() { sed -n 's/^\(M_[A-Za-z0-9_]*\)=.*/\1/p' "$REPO/lang/$1.sh" | sort; }

# per key: number of printf conversions (%s, %d...), "%%" not counted
lang_fmt_counts() {
	(
		# shellcheck source=/dev/null
		. "$REPO/lang/$1.sh"
		for k in $(lang_keys ru); do
			case "$k" in *_txt_*) continue ;; esac
			eval "v=\${$k-}"
			n=$(printf '%s' "$v" | sed 's/%%//g' | tr -cd '%' | wc -c)
			echo "$k $n"
		done
	)
}

test_catalogs_parse() {
	for l in ru en zh es; do sh -n "$REPO/lang/$l.sh" || fail "syntax: $l"; done
}

test_catalogs_have_the_same_keys() {
	for l in en zh es; do
		d=$(lang_keys ru | diff - "$(lang_keys "$l" >"$SB/k.$l"; echo "$SB/k.$l")")
		[ -z "$d" ] || fail "$l keys differ from ru:
$d"
	done
}

test_catalogs_have_the_same_placeholders() {
	lang_fmt_counts ru >"$SB/f.ru"
	for l in en zh es; do
		lang_fmt_counts "$l" >"$SB/f.$l"
		d=$(diff "$SB/f.ru" "$SB/f.$l")
		[ -z "$d" ] || fail "$l: number of %s differs:
$d"
	done
}

test_code_uses_only_known_keys() {
	grep -ohE '\$\(t [a-z_0-9]+|\$M_[a-z_0-9]+|t [a-z]+_[a-z0-9_]+ ' "$REPO/gpguard" "$REPO"/lib/*.sh "$REPO/hub/gpx-hub" |
		sed 's/^\$(t //; s/^\$M_//; s/^t //; s/ $//' | sort -u >"$SB/used"
	lang_keys ru | sed 's/^M_//' >"$SB/known"
	missing=$(comm -23 "$SB/used" "$SB/known")
	[ -z "$missing" ] || fail "keys used in code but not in lang/ru.sh: $missing"
}

test_first_run_asks_language_then_device() {
	unset GPX_LANG
	rm -f "$GPX_DEVICE_FILE" "$GPX_LANG_FILE"
	out=$(printf '2\n2\nq\n' | gpg)
	assert_contains "$out" "Язык / Language / 语言 / Idioma"
	assert_contains "$out" "what is this device?"
	assert_contains "$out" "user computer"
	assert_eq "$(cat "$GPX_LANG_FILE")" en
	assert_eq "$(cat "$GPX_DEVICE_FILE")" pc
	out=$(printf 'q\n' | gpg)
	assert_not_contains "$out" "Idioma"
	assert_contains "$out" "Meeting server"
}

test_each_language_shows_its_menu() {
	unset GPX_LANG
	echo pc >"$GPX_DEVICE_FILE"
	for pair in "ru:Подключиться к роутеру" "en:Connect to a router" "zh:SSH" "es:Conectarse a un router"; do
		echo "${pair%%:*}" >"$GPX_LANG_FILE"
		out=$(printf 'q\n' | gpg)
		assert_contains "$out" "${pair#*:}" "language ${pair%%:*}"
	done
}

test_change_language_from_menu_and_cli() {
	unset GPX_LANG
	echo pc >"$GPX_DEVICE_FILE"
	echo ru >"$GPX_LANG_FILE"
	printf 'l\n4\nq\n' | gpg >/dev/null
	assert_eq "$(cat "$GPX_LANG_FILE")" es
	gpg lang zh >/dev/null
	assert_eq "$(cat "$GPX_LANG_FILE")" zh
	gpg lang xx >/dev/null 2>&1 && fail "bad language accepted"
	return 0
}

test_hub_speaks_the_chosen_language() {
	hub_seed
	assert_contains "$(hub --lang en list)" "(empty: add a router)"
	assert_contains "$(hub --lang ru list)" "(пусто: добавьте роутер)"
}

test_hub_init_asks_and_remembers_language() {
	unset GPX_LANG
	printf 'Port 22\n' >"$HUB_SSHD_MAIN"
	out=$(printf '1\nhub.example.org\n22\n' | hub init 2>&1)
	assert_contains "$out" "Язык / Language / 语言 / Idioma"
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_LANG=ru"
	# no flag, English locale: the remembered language wins
	assert_contains "$(LANG=en_US.UTF-8 hub list)" "(пусто: добавьте роутер)"
	# re-running init keeps the language and does not ask again
	out=$(printf 'hub.example.org\n22\n' | hub init 2>&1)
	assert_not_contains "$out" "Idioma"
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_LANG=ru"
}

test_hub_init_takes_language_from_gpx() {
	unset GPX_LANG
	printf 'Port 22\n' >"$HUB_SSHD_MAIN"
	out=$(printf 'hub.example.org\n22\n' | hub --lang es init 2>&1)
	assert_not_contains "$out" "Idioma"
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_LANG=es"
}

test_hub_lang_command_and_menu() {
	unset GPX_LANG
	hub_seed
	hub lang zh >/dev/null
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_LANG=zh"
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_HOST=hub.example.org"
	assert_contains "$(hub list)" "（空：请添加路由器）"
	printf '7\n2\nq\n' | hub >/dev/null 2>&1
	assert_contains "$(cat "$HUB_DIR/hub.conf")" "HUB_LANG=en"
	hub lang xx >/dev/null 2>&1 && fail "bad language accepted"
	return 0
}

test_update_refreshes_old_hub_copy() {
	printf '#!/bin/sh\nHUB_VERSION="0.1.0"\n' >"$SB/bin/gpx-hub"
	chmod +x "$SB/bin/gpx-hub"
	out=$(gpg update 2>&1)
	assert_contains "$out" "Обновляю gpx-hub этого сервера: 0.1.0 ->"
	grep -q "^sudo sh $REPO/hub/gpx-hub --lang ru install" "$MOCK_LOG" || fail "hub copy not refreshed"
}

test_update_leaves_current_hub_alone() {
	cp "$REPO/hub/gpx-hub" "$SB/bin/gpx-hub"
	chmod +x "$SB/bin/gpx-hub"
	gpg update >/dev/null 2>&1
	grep -q "^sudo sh .*gpx-hub.* install" "$MOCK_LOG" && fail "refreshed a current hub"
	return 0
}

test_update_refreshes_another_build_with_the_same_version() {
	sed -n '1,10p' "$REPO/hub/gpx-hub" >"$SB/bin/gpx-hub" # same HUB_VERSION, other file
	chmod +x "$SB/bin/gpx-hub"
	gpg update >/dev/null 2>&1
	grep -q "^sudo sh .*gpx-hub.* install" "$MOCK_LOG" || fail "a test build was left in place"
}

test_update_refreshes_a_changed_telegram_bot() {
	echo server >"$GPX_DEVICE_FILE"
	echo 'exit 0' >"$MOCK_OUT/curl"
	cp "$REPO/hub/gpx-hub" "$SB/bin/gpx-hub"
	chmod +x "$SB/bin/gpx-hub"
	mkdir -p "$HUB_BOT_DIR"
	cp "$REPO/hub/gpx-bot" "$HUB_BOT_DIR/gpx-bot"
	gpg update </dev/null >/dev/null 2>&1
	grep -q "^sudo sh .*gpx-hub.* install" "$MOCK_LOG" && fail "refreshed a current bot"
	echo "# old build" >>"$HUB_BOT_DIR/gpx-bot"
	gpg update </dev/null >/dev/null 2>&1
	grep -q "^sudo sh .*gpx-hub.* install" "$MOCK_LOG" || fail "an old bot was left in place"
}
