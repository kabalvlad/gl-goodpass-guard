#!/bin/sh
# Tiny test runner. Usage: sh tests/run.sh   (or: busybox sh tests/run.sh)
# Every test_* function runs in its own subshell with a fresh fake router.

REPO=$(cd "$(dirname "$0")/.." && pwd)
SHELL_UNDER_TEST=${SHELL_UNDER_TEST:-sh}
MOCKS="uci"
GENERIC="setsid nohup ssh nc ssh-keygen sudo useradd sshd systemctl ss iptables ip6tables ip pgrep nslookup ping curl logger dropbearkey dbclient mptun_tools sleep sysupgrade id ps docker"

setup() {
	SB=$(mktemp -d)
	mkdir -p "$SB/bin" "$SB/out" "$SB/init.d" "$SB/config"
	for m in $MOCKS; do cp "$REPO/tests/mocks/$m" "$SB/bin/$m"; chmod +x "$SB/bin/$m"; done
	for g in $GENERIC; do ln -s "$REPO/tests/mocks/generic" "$SB/bin/$g"; done
	for s in firewall network dnsmasq miniupnpd; do ln -s "$REPO/tests/mocks/generic" "$SB/init.d/$s"; done
	chmod +x "$REPO/tests/mocks/generic"
	echo 0 >"$SB/out/id"
	printf '#!/bin/sh\n# custom\nexit 0\n' >"$SB/rc.local"
	: >"$SB/sysupgrade.conf"
	export PATH="$SB/bin:$PATH" FAKE_UCI_DB="$SB/uci.db" MOCK_OUT="$SB/out" MOCK_LOG="$SB/log"
	export GPG_ROOT="$REPO" SYSUPGRADE_CONF="$SB/sysupgrade.conf" RC_LOCAL="$SB/rc.local"
	export INITD="$SB/init.d" UCI_CONF_DIR="$SB/config" KS_FILE="$SB/firewall.killswitch"
	export MPTUN_TOOLS="$SB/mptun_tools" MPTUN_ROM="$SB/rom_mptun_tools" HW_MODEL_FILE="$SB/model"
	export NU_LEGACY_SCRIPT="$SB/noupdate.sh" NU_LEGACY_STATE="$SB/noupdate.state"
	export DROPBEAR_AUTH="$SB/authorized_keys" LINK_KEY="$SB/id_dropbear" GPG_BIN_LINK="$SB/gpguard-link"
	export HUB_UID=0 HUB_DIR="$SB/hub" HUB_KEYS="$SB/rtunnel_keys" HUB_SSHD_MAIN="$SB/sshd_config" HUB_SSHD_D="$SB/sshd_config.d" HUB_BIN="$SB/gpx-hub" HUB_USER_SSH_CONFIG="$SB/hub-user-ssh/config" HUB_ADMIN_KEY="$SB/home/.ssh/id_ed25519" HUB_STATE="$SB/hub-state/status" HUB_TRUST="$SB/hub-state/admin_keys" HUB_CRON="$SB/cron.d/gpx-hub" HUB_BOT_DIR="$SB/gpx-bot" HUB_BOT_UID="$(stat -c %u "$SB")" LOCK_TIMER_PID="$SB/lock-timer.pid" LOCK1_HOTPLUG="$SB/hotplug.d/iface/95-gpguard-lock1" LOCK1_MUTEX="$SB/lock1.mutex" FIREWALL_USER="$SB/firewall.user"
	# never touch the real home, ssh config or network
	mkdir -p "$SB/home/.ssh"
	export HOME="$SB/home" XDG_CONFIG_HOME="$SB/home/.config" GPX_DEVICE_FILE="$SB/device" OPENWRT_RELEASE="$SB/openwrt_release"
	echo router >"$GPX_DEVICE_FILE"
	export GPG_UID=0 GPG_BOOT_DELAY=0 DRY=0 ASSUME_YES=0 FORCE=0
	export GPX_LANG=ru GPX_LANG_FILE="$SB/language" HUB_LANG_INST="$SB/hub-lang"
	: >"$MOCK_LOG"
}

gpg() { $SHELL_UNDER_TEST "$REPO/gpguard" "$@"; }
hub() { $SHELL_UNDER_TEST "$REPO/hub/gpx-hub" "$@"; }
mock_key() {
	_mk=$(printf '%s' "$*" | sed 's/[^A-Za-z0-9.-]/_/g; s/_*$//')
	[ ${#_mk} -le 200 ] || _mk="h$(printf '%s' "$_mk" | cksum | cut -d' ' -f1)"
	printf '%s' "$_mk"
}
uci_get() { uci -q get "$1"; }

fail() { printf '    FAIL: %s\n' "$*"; exit 1; }
skip_on_busybox() { case "$SHELL_UNDER_TEST" in *busybox*) echo "skip: busybox builtin $1"; exit 0 ;; esac; }
assert_eq() { [ "$1" = "$2" ] || fail "${3:-values differ}: expected [$2], got [$1]"; }
assert_contains() { case "$1" in *"$2"*) ;; *) fail "${3:-missing text}: [$2] not in output:
$1" ;; esac; }
assert_not_contains() { case "$1" in *"$2"*) fail "${3:-unexpected text}: [$2]" ;; esac; }
assert_file_has() { grep -qxF "$2" "$1" 2>/dev/null || fail "line [$2] not in $1"; }
assert_file_lacks() { ! grep -qxF "$2" "$1" 2>/dev/null || fail "line [$2] must not be in $1"; }

passed=0
failed=0
for f in "$REPO"/tests/test_*.sh; do
	# shellcheck source=/dev/null
	. "$f"
done
# SHARD=2/6: only every 6th test, starting with the 2nd (run the parts side by side)
SHARD=${SHARD:-1/1}
for t in $(grep -ho '^test_[a-z0-9_]*' "$REPO"/tests/test_*.sh | awk -v i="${SHARD%/*}" -v n="${SHARD#*/}" 'NR % n == i % n'); do
	if (setup && "$t") >"${TMPDIR:-/tmp}/gpg-test.$$" 2>&1; then
		passed=$((passed + 1))
		printf 'ok    %s\n' "$t"
	else
		failed=$((failed + 1))
		printf 'FAIL  %s\n' "$t"
		sed 's/^/      /' "${TMPDIR:-/tmp}/gpg-test.$$"
	fi
done
rm -f "${TMPDIR:-/tmp}/gpg-test.$$"
printf '\n%d passed, %d failed (shell: %s)\n' "$passed" "$failed" "$SHELL_UNDER_TEST"
[ "$failed" = 0 ]
