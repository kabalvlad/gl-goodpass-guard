# shellcheck shell=sh
# Live kill switch test: a virtual LAN client (netns + veth on br-lan).

KST_NS=kstest
KST_IF=br-lan

kst_addr() {
	KST_CIDR=$(ip -4 -o addr show "$KST_IF" | awk '{print $4; exit}')
	[ -n "$KST_CIDR" ] || die "нет адреса на $KST_IF"
	KST_GW=${KST_CIDR%/*}
	KST_PFX=${KST_CIDR#*/}
	KST_VIP=${KST_GW%.*}.250
}

kst_up() {
	need_root
	kst_addr
	run ip netns add "$KST_NS" || die "не удалось создать namespace (уже есть? gpguard test down)"
	if ! run ip link add ks0 type veth peer name ks1; then
		run ip netns del "$KST_NS"
		die "veth не поддерживается: opkg update && opkg install kmod-veth"
	fi
	run ip link set ks1 netns "$KST_NS"
	run ip link set ks0 master "$KST_IF" up
	run ip netns exec "$KST_NS" ip link set lo up
	run ip netns exec "$KST_NS" ip addr add "$KST_VIP/$KST_PFX" dev ks1
	run ip netns exec "$KST_NS" ip link set ks1 up
	run ip netns exec "$KST_NS" ip route add default via "$KST_GW"
	run mkdir -p "/etc/netns/$KST_NS"
	[ "$DRY" = 1 ] || echo "nameserver $KST_GW" >"/etc/netns/$KST_NS/resolv.conf"
	say "виртуальный клиент $KST_VIP поднят (шлюз $KST_GW)"
}

kst_run() {
	ip netns list 2>/dev/null | grep -q "^$KST_NS" || die "виртуальный клиент не создан: сначала gpguard test up"
	kst_addr
	say "== виртуальный клиент $KST_VIP =="
	printf 'IP выхода (без DNS): '
	ip netns exec "$KST_NS" curl -s -m 8 https://1.1.1.1/cdn-cgi/trace |
		awk -F= '/^ip=/{printf "%s ",$2} /^loc=/{print $2}' | grep . || echo "НЕТ ИНТЕРНЕТА"
	printf 'IP выхода (с DNS) : '
	if ip netns exec "$KST_NS" curl -s -m 8 https://ifconfig.me; then echo; else echo "НЕТ ИНТЕРНЕТА"; fi
	say "== счётчики KS_FWD =="
	iptables -vnL KS_FWD | tail -4
	say "GoodPass включён -> IP ноды. GoodPass выключен -> НЕТ ИНТЕРНЕТА, счётчик REJECT растёт."
}

kst_clients() {
	need_root
	_wait=${1:-60}
	_ips=$(awk '{print $3}' /tmp/dhcp.leases 2>/dev/null)
	[ -n "$_ips" ] || { say "нет DHCP-клиентов"; return 0; }
	iptables -N KS_CNT 2>/dev/null
	iptables -F KS_CNT
	iptables -C FORWARD -j KS_CNT 2>/dev/null || iptables -I FORWARD 1 -j KS_CNT
	for ip in $_ips; do
		iptables -A KS_CNT -s "$ip" -o mptun0
		iptables -A KS_CNT -s "$ip" ! -o mptun0
	done
	say "считаю $_wait с, пользуйтесь устройствами (сайты, видео)..."
	sleep "$_wait"
	printf '%-16s %10s %10s  %s\n' CLIENT TUNNEL BYPASS NAME
	for ip in $_ips; do
		_t=$(iptables -vnxL KS_CNT | awk -v ip="$ip" '$0 ~ " "ip" " && / mptun0 /{print $1; exit}')
		_b=$(iptables -vnxL KS_CNT | awk -v ip="$ip" '$0 ~ " "ip" " && /!mptun0/{print $1; exit}')
		_n=$(awk -v ip="$ip" '$3==ip{print $4}' /tmp/dhcp.leases)
		printf '%-16s %10s %10s  %s\n' "$ip" "$_t" "$_b" "$_n"
	done
	kst_cnt_cleanup
	say "BYPASS должен быть 0 у каждого клиента"
}

kst_cnt_cleanup() {
	iptables -D FORWARD -j KS_CNT 2>/dev/null
	iptables -F KS_CNT 2>/dev/null
	iptables -X KS_CNT 2>/dev/null
}

kst_down() {
	run ip link del ks0 2>/dev/null
	run ip netns del "$KST_NS" 2>/dev/null
	run rm -rf "/etc/netns/$KST_NS"
	kst_cnt_cleanup
	say "виртуальный клиент убран"
}
