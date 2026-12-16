#!/bin/sh
# gpx installer / updater. One line in the router terminal (root):
#   sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
# A fixed version (git tag):
#   sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)" - v0.2.0
# Installs the tool only. It does NOT turn any protection on or off.

REPO=${GPG_REPO:-kabalvlad/gl-goodpass-guard}
REF=${1:-main}
DEST=${GPG_DEST:-/etc/gpguard}

fail() { printf 'ERROR %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || fail "запустите под root на роутере"
command -v curl >/dev/null || fail "нет curl"

tmp=$(mktemp -d /tmp/gpguard.XXXXXX) || fail "mktemp"
trap 'rm -rf "$tmp"' EXIT INT TERM

echo "Скачиваю $REPO ($REF)..."
curl -fsSL -m 60 "https://codeload.github.com/$REPO/tar.gz/$REF" -o "$tmp/src.tgz" ||
	fail "не скачалось. Есть интернет у роутера? Правильная версия '$REF'?"
tar -xzf "$tmp/src.tgz" -C "$tmp" || fail "архив повреждён"
src=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
[ -f "$src/gpguard" ] && [ -d "$src/lib" ] || fail "в архиве нет gpguard"
for f in "$src/gpguard" "$src"/lib/*.sh; do sh -n "$f" || fail "синтаксическая ошибка в $f"; done

# Stage the new version next to the old one, then swap: a full flash
# cannot leave a half-copied install. Router data (key, legacy) stays in $DEST.
mkdir -p "$DEST"
stage="$DEST/.new"
rm -rf "${stage:?}"
mkdir -p "$stage" &&
	cp -R "$src/lib" "$src/files" "$stage/" &&
	cp "$src/gpguard" "$stage/gpguard" ||
	{ rm -rf "${stage:?}"; fail "не хватило места во флеше, старая версия не тронута"; }
chmod +x "$stage/gpguard"
rm -rf "${DEST:?}/lib" "${DEST:?}/files"
mv "$stage/lib" "$stage/files" "$DEST/"
mv "$stage/gpguard" "$DEST/gpguard"
rm -rf "${stage:?}"
ln -sf "$DEST/gpguard" /usr/bin/gpguard
ln -sf "$DEST/gpguard" /usr/bin/gpx
[ -f /etc/config/gpguard ] || : >/etc/config/gpguard

GPG_ROOT=$DEST
# shellcheck source=lib/common.sh
. "$DEST/lib/common.sh"
keep_on_upgrade "$DEST/"
keep_on_upgrade "$RC_LOCAL"
rc_hook_install

echo ""
echo "Установлено: $("$DEST/gpguard" version)."
echo "Запуск меню:  gpx        Справка:  gpx help"
