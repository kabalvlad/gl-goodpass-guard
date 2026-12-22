#!/bin/sh
# gpx installer / updater — one line on ANY device (GL.iNet router, user PC, VPS):
#   sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
# A fixed version (git tag):
#   sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)" - v0.8.0
# Installs the tool only. It does NOT turn any protection on or off.
# Then it starts gpx, which asks once: language, then router / user computer / server.

REPO=${GPG_REPO:-kabalvlad/gl-goodpass-guard}
REF=${1:-main}

fail() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
# The language is chosen in gpx after installing; here: Russian for a Russian locale, else English.
case "${GPX_LANG:-${LC_ALL:-${LANG:-}}}" in ru*) IL=ru ;; *) IL=en ;; esac
m() { if [ "$IL" = ru ]; then printf '%s' "$1"; else printf '%s' "$2"; fi; }
command -v curl >/dev/null || fail "$(m 'нет curl' 'curl not found')"

if [ -f /etc/openwrt_release ]; then
	[ "$(id -u)" = 0 ] || fail "$(m 'на роутере запускайте под root' 'on the router run as root')"
	DEST=${GPG_DEST:-/etc/gpguard}
	BINDIR=/usr/bin
elif [ "$(id -u)" = 0 ]; then
	DEST=${GPG_DEST:-/opt/gpx}
	BINDIR=/usr/local/bin
else
	DEST=${GPG_DEST:-$HOME/.local/share/gpx}
	BINDIR=$HOME/.local/bin
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/gpx.XXXXXX") || fail "mktemp"
trap 'rm -rf "$tmp"' EXIT INT TERM

echo "$(m 'Скачиваю' 'Downloading') $REPO ($REF)..."
curl -fsSL -m 60 "https://codeload.github.com/$REPO/tar.gz/$REF" -o "$tmp/src.tgz" ||
	fail "$(m "не скачалось. Есть интернет? Правильная версия '$REF'?" "download failed. Internet up? Is '$REF' a valid version?")"
tar -xzf "$tmp/src.tgz" -C "$tmp" || fail "$(m 'архив повреждён' 'archive is damaged')"
src=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
[ -f "$src/gpguard" ] && [ -d "$src/lib" ] || fail "$(m 'в архиве нет gpx' 'no gpx in the archive')"
for f in "$src/gpguard" "$src"/lib/*.sh "$src"/lang/*.sh "$src/hub/gpx-hub"; do sh -n "$f" || fail "$(m 'синтаксическая ошибка в' 'syntax error in') $f"; done

# Stage, then swap: a full disk cannot leave a half-copied install. Data files in $DEST stay.
mkdir -p "$DEST" "$BINDIR" || fail "$(m 'нет доступа к' 'no access to') $DEST"
stage="$DEST/.new"
rm -rf "${stage:?}"
mkdir -p "$stage" &&
	cp -R "$src/lib" "$src/lang" "$src/files" "$src/hub" "$stage/" &&
	cp "$src/gpguard" "$stage/gpguard" ||
	{ rm -rf "${stage:?}"; fail "$(m 'не хватило места, старая версия не тронута' 'not enough space, the old version is untouched')"; }
chmod +x "$stage/gpguard" "$stage/hub/gpx-hub"
rm -rf "${DEST:?}/lib" "${DEST:?}/lang" "${DEST:?}/files" "${DEST:?}/hub"
mv "$stage/lib" "$stage/lang" "$stage/files" "$stage/hub" "$DEST/"
mv "$stage/gpguard" "$DEST/gpguard"
rm -rf "${stage:?}"
ln -sf "$DEST/gpguard" "$BINDIR/gpx"

if [ -f /etc/openwrt_release ]; then
	ln -sf "$DEST/gpguard" /usr/bin/gpguard
	[ -f /etc/config/gpguard ] || : >/etc/config/gpguard
	GPG_ROOT=$DEST
	# shellcheck source=lib/common.sh
	. "$DEST/lib/common.sh"
	keep_on_upgrade "$DEST/"
	keep_on_upgrade "$RC_LOCAL"
	rc_hook_install
fi

echo ""
echo "$(m 'Установлено' 'Installed'): $("$DEST/gpguard" version) -> $BINDIR/gpx"
case ":$PATH:" in *":$BINDIR:"*) ;; *)
	echo "$BINDIR $(m 'нет в PATH. Добавьте' 'is not in PATH. Add it'):  echo 'export PATH=\"$BINDIR:\$PATH\"' >> ~/.profile"
	echo "$(m 'или запускайте полным путём' 'or run with the full path'): $BINDIR/gpx" ;;
esac

# Start the menu right away (first run asks: router / computer / server).
if [ -t 0 ] && [ -t 1 ] && [ -z "$GPX_NO_START" ]; then
	exec "$DEST/gpguard"
fi
echo "$(m 'Запуск: gpx        Справка: gpx help' 'Start: gpx        Help: gpx help')"
