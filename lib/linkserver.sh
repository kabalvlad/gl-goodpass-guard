# shellcheck shell=sh
# Print setup commands for the jump host (Linux PC with a public IP, or a VPS).

# gpguard link server-config PORT [PORT...]   (env: LINK_SRV_USER, LINK_SRV_KEYS)
link_server_config() {
	[ -n "$1" ] || die "использование: gpguard link server-config ПОРТ_РОУТЕРА_1 [ПОРТ_РОУТЕРА_2 ...]"
	for p in "$@"; do case "$p" in *[!0-9]*) die "порт '$p' не число" ;; esac; done
	_u=${LINK_SRV_USER:-rtunnel}
	_k=${LINK_SRV_KEYS:-/etc/ssh/rtunnel_keys}
	_listen=""
	_open=""
	for p in "$@"; do
		_listen="$_listen $p"
		_open="$_open 127.0.0.1:$p localhost:$p"
	done
	cat <<EOF
# ---- run on the jump host (PC/VPS, Linux + OpenSSH 8.2+) ----
# 1) user that can only hold tunnels: no shell, no password
sudo useradd -r -m -s /usr/sbin/nologin $_u 2>/dev/null || true
sudo touch $_k && sudo chmod 644 $_k

# 2) sshd rules for this user only (other users are not affected)
grep -qiE '^Include /etc/ssh/sshd_config.d/' /etc/ssh/sshd_config ||
  echo 'Include /etc/ssh/sshd_config.d/*.conf' | sudo sed -i '1r /dev/stdin' /etc/ssh/sshd_config
sudo mkdir -p /etc/ssh/sshd_config.d
sudo tee /etc/ssh/sshd_config.d/50-gpguard-$_u.conf >/dev/null <<'CONF'
Match User $_u
    AuthorizedKeysFile $_k
    PasswordAuthentication no
    ChallengeResponseAuthentication no
    AllowTcpForwarding yes
    PermitListen$_listen
    PermitOpen$_open
    PermitTTY no
    X11Forwarding no
    AllowAgentForwarding no
    ForceCommand /usr/sbin/nologin
    ClientAliveInterval 30
    ClientAliveCountMax 3
CONF
if sudo sshd -t; then sudo systemctl reload ssh 2>/dev/null || sudo systemctl reload sshd
else echo "sshd config error: nothing reloaded"; fi

# 3) for every router: paste the LAST line printed by "gpguard link key"
#    (restrict,port-forwarding,permitlisten=... ssh-ed25519 AAAA...)
echo 'restrict,port-forwarding,permitlisten="PORT",permitopen="127.0.0.1:*" ssh-ed25519 AAAA...' | sudo tee -a $_k

# ---- connect to a router ----
# from the jump host itself:     ssh -p <router port> root@127.0.0.1
# from another PC via the VPS:   ssh -J <your user>@<vps> -p <router port> root@127.0.0.1
# from another router:           gpguard link ssh <router port>
EOF
	say ""
	say "Если точка встречи — ПК за роутером провайдера: на роутере провайдера пробросьте внешний порт на порт 22 этого ПК."
	say "Уже есть /etc/ssh/sshd_config.d/50-rtunnel.conf? Тогда достаточно дописать новые порты в его PermitListen."
}
