#!/bin/sh
# gpx installer / updater — one line on ANY device (GL.iNet router, user PC, VPS):
#   sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
# A fixed version (git tag):
#   sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)" - v0.3.0
# Installs the tool only. It does NOT turn any protection on or off.
# Then it starts gpx, which asks once: router / user computer / server.

REPO=${GPG_REPO:-kabalvlad/gl-goodpass-guard}
REF=${1:-main}

fail() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
command -v curl >/dev/null || fail "нет curl"

if [ -f /etc/openwrt_release ]; then
	[ "$(id -u)" = 0 ] || fail "на роутере запускайте под root"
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

echo "Скачиваю $REPO ($REF)..."
curl -fsSL -m 60 "https://codeload.github.com/$REPO/tar.gz/$REF" -o "$tmp/src.tgz" ||
	fail "не скачалось. Есть интернет? Правильная версия '$REF'?"
tar -xzf "$tmp/src.tgz" -C "$tmp" || fail "архив повреждён"
src=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
[ -f "$src/gpguard" ] && [ -d "$src/lib" ] || fail "в архиве нет gpx"
for f in "$src/gpguard" "$src"/lib/*.sh "$src/hub/gpx-hub"; do sh -n "$f" || fail "синтаксическая ошибка в $f"; done

# Stage, then swap: a full disk cannot leave a half-copied install. Data files in $DEST stay.
mkdir -p "$DEST" "$BINDIR" || fail "нет доступа к $DEST"
stage="$DEST/.new"
rm -rf "${stage:?}"
mkdir -p "$stage" &&
	cp -R "$src/lib" "$src/files" "$src/hub" "$stage/" &&
	cp "$src/gpguard" "$stage/gpguard" ||
	{ rm -rf "${stage:?}"; fail "не хватило места, старая версия не тронута"; }
chmod +x "$stage/gpguard" "$stage/hub/gpx-hub"
rm -rf "${DEST:?}/lib" "${DEST:?}/files" "${DEST:?}/hub"
mv "$stage/lib" "$stage/files" "$stage/hub" "$DEST/"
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
echo "Установлено: $("$DEST/gpguard" version) -> $BINDIR/gpx"
case ":$PATH:" in *":$BINDIR:"*) ;; *)
	echo "Папки $BINDIR нет в PATH. Добавьте:  echo 'export PATH=\"$BINDIR:\$PATH\"' >> ~/.profile"
	echo "или запускайте полным путём: $BINDIR/gpx" ;;
esac

# Start the menu right away (first run asks: router / computer / server).
if [ -t 0 ] && [ -t 1 ] && [ -z "$GPX_NO_START" ]; then
	exec "$DEST/gpguard"
fi
echo "Запуск: gpx        Справка: gpx help"
