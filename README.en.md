[Русский](README.md) | **English** | [中文](README.zh.md) | [Español](README.es.md)

# gpx — protection and remote access for GL.iNet routers with GoodPass

## About

**gpx** is one console program with a simple numbered menu (1, 2, 3…) for three kinds of devices:

| Device | What gpx does |
|---|---|
| **Router** GL.iNet (modem) | Sends all internet traffic of the devices behind it only through the encrypted GoodPass tunnel. If the tunnel goes down, there is no internet and the real IP never leaks (kill switch). Blocks unwanted firmware updates, changes the GoodPass role, keeps a permanent SSH tunnel to your server |
| **User computer** | Shows every router connected through gpx tunnels and its state: online/offline, protection, updates, role, firmware. Opens SSH to any router with one command, checks connectivity |
| **Meeting server** | A VPS or a PC with a public IP. Routers and computers meet there, even when all of them are behind NAT |

### Why

- **Keep your real IP hidden.** Devices behind the router reach the internet only through the chosen GoodPass node, for example in another country. If the tunnel breaks, the internet stops instead of going out directly.
- **No manual setup.** What used to be a long guide with dozens of commands is now one menu item with a built-in check.
- **Reach far-away routers.** A router at a relative's home or in another country usually sits behind the provider's NAT and cannot be reached. gpx keeps a tunnel to your server, and you log in by name: `ssh gpx-tbilisi`.
- **See everything at once.** From your computer you see which routers are online and whether their protection is on.
- **Already configured routers.** gpx recognises a setup that was done by hand earlier and does not break it.

---

## Install — one line on any device

Router (SSH terminal or GoodCloud → Terminal), computer or VPS — the same command:

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
```

After installing, gpx asks **once** for the interface language (Русский, English, 中文, Español), then what this device is, and remembers the answers:

```
  1) Router (GL.iNet modem)      — protection, updates, tunnel to the server
  2) User computer               — SSH to routers, connectivity checks
  3) Meeting server              — VPS or PC with a public IP that connects everyone
```

After that just run `gpx`. Change the type from the menu or with `gpx device router|pc|server`, the language with the "Language" item or `gpx lang ru|en|zh|es`.

- Installing **changes nothing**: you turn protection, update blocking and tunnels on yourself.
- **Autostart.** On a router the tunnel and protection come back by themselves after a reboot. On the server gpx turns on sshd autostart, so routers reconnect by themselves. Nothing starts on the computer: the menu is only for viewing and logging in.
- On a router gpx goes to `/etc/gpguard` and survives reboots and firmware upgrades. On a computer it goes to `~/.local/share/gpx`, no root needed.
- Update: menu item "Update gpx" or `gpx update`.

---

## Router menu

| Item | What it does |
|---|---|
| 1. Protection | Lock 1: no direct lan→wan path. Lock 2 (`KS_FWD`): "tunnel only", works even if lock 1 is opened. DNS lock, IPv6 and UPnP off. The locks are switched **one by one** — switch one off for N minutes to test the other, it comes back by itself. Check, live test with a "virtual client", per-device traffic (tunnel / bypass) |
| 2. Updates | The router does not check or download updates unless you say so. GoodCloud keeps working |
| 3. Role | Make an MT3000 a GoodPass node (firmware 4.11.1 does not allow it) or a client, with rollback |
| 4. SSH access | Permanent tunnel to the meeting server. Connecting takes two copy-pastes |

## Computer menu

The main screen lists the routers connected through gpx tunnels (online / offline). Menu items: connect to a router, detailed table, connectivity check, send your key to a router (password-less login), set up the meeting server, add a router, name an unnamed tunnel, update `~/.ssh/config`, other hosts from `~/.ssh/config`.

```
#   ROUTER           LINK       GP  L1  L2  UPD  PING     ROLE     FIRMWARE
1   tbilisi          ✓ online   ✓   ✓   ✗   ✓    41 ms    client   4.11.1
2   minsk            ✗ offline  -
```

---

## SSH to far-away routers through the meeting server

```
 computer ──ssh──► meeting server ◄══tunnel══ router "tbilisi"
                   (public IP)    ◄══tunnel══ router "minsk"
```

Both the router and the computer connect to the server **themselves** (outgoing connections), so NAT on either side does not matter.

| Meeting server | When | How |
|---|---|---|
| **This computer** | it has a public IP, or the provider's router forwards a port to it | computer: `gpx` → 5 → 2 |
| **VPS** | the computer has no public IP | computer: `gpx` → 5 → 1 (gpx installs itself on the VPS) |
| **Both** | you want a backup path: if the PC is off or the port forward breaks, access goes through the VPS | computer: `gpx` → 5 → 3 |

**The public IP belongs to your home router, not to the computer.** For packets to reach the PC, the home router needs two settings: a fixed address for the PC (DHCP reservation by MAC) and a port forward of the external port (e.g. 2222, TCP) to that address. `gpx` → 5 → 4 shows the IP, MAC and router address of your network. A port forward cannot be tested from inside your own network; if a VPS is set up too, item 3 tests the port from outside. Behind provider CGNAT a port forward does not help: use a VPS.

In "both" mode the router keeps two tunnels. `GPX-JOIN` is pasted once, and the `GPX-OK` answer comes as one line for both servers. gpx picks the working path itself; `~/.ssh/config` gets `gpx-NAME` and a backup `gpx-NAME-vps`.

The server gets a user `rtunnel`: no password, no shell, tunnels only, one port per router. Needs Linux with OpenSSH 8.2+.

### Connect a router — two copy-pastes

1. **Router:** `gpx` → 4 → 1. Enter a name (e.g. `tbilisi`) and the server address. You get a line `GPX-JOIN v1 tbilisi ssh-ed25519 AAAA...`
2. **Computer:** `gpx` → 6, paste that line. You get the answer `GPX-OK v1 tbilisi 203.0.113.10 22 rtunnel 2223`
3. **Router:** `gpx` → 4 → 2, paste the answer. The tunnel comes up and restores itself after drops and reboots.

Then on the computer: `gpx` → 4 (password-less login), `gpx` → 8, and `ssh gpx-tbilisi` works from any terminal.
A router that was connected by hand before gpx shows up as `port-2223`; item 7 gives it a name without changing anything.

---

## Login without a password, router status

**The key is put once.** On the server `gpx-hub` → 8 (or `gpx-hub key all`), on the computer `gpx` → 4 (or `gpx key`).
The program creates the key if there is none and asks each router's root password once; routers where the key already works are skipped.
The key is where plain `ssh` looks for it: `~/.ssh/id_ed25519` of the user running the program (with `sudo gpx-hub` — your user, not root).
So `ssh NAME` works without gpx too. Password login on the router stays. If the key is lost, connecting offers to put it again or to use the password.

**Router status.** The server (VPS or "this PC") asks the routers every minute (cron, `/etc/cron.d/gpx-hub`) and shows in the list:

```
#   NAME              PORT   LINK       GP  L1  L2  UPD  PING     VERSION EXIT
1   tbcl              2223   ✓ online   ✓   ✓   ✓   ✓    38 ms
2   lecmin            2224   ✓ online   ✓   ✓   ✗   ✓    52 ms
3   dmitri            2225   ✓ online   no key: item 8 or gpx-hub key dmitri
router status: 3 min ago (the server asks every minute)
```

GP — GoodPass tunnel, L1/L2 — locks, UPD — updates blocked, PING — from the router to the server. EXIT — the IP and country the devices behind the router go online with: a node shows its own public IP, a client shows the IP at the end of its GoodPass tunnel (that is, its node's IP), so you see which node each client goes through. The router asks `1.1.1.1/cdn-cgi/trace` (Cloudflare); routers need gpx 0.7.5 or newer. Ask right away: item 9 on the server, **o** on the computer (`gpx poll`). Item 2 on the computer also shows OWN IP — the router's own public IP at its provider. The computer takes the same status from the server and runs nothing in the background.

**Keys of all devices — one button.** Every device keeps its own key. Private keys are never copied, so losing one device does not open access for the others. The server keeps one list of the public keys of all your devices.
- Server: `gpx-hub` → **s** puts every key of the list on every router, with its own key and no passwords.
- Computer: `gpx` → **s** adds the PC key to the server list and takes the server keys. Then the server spreads them to its routers, the PC adds them where only it has access, and `~/.ssh/config` is updated. This also runs right after the server is set up on the PC.
- Result: a router added on one device is reachable with `ssh NAME` on the other after "s". Password login stays everywhere.

**Update gpx on all routers — one button.** Server: `gpx-hub` → **u**, computer: `gpx` → **u** (Enter — all, or a name). `gpx update` runs on each router over the key, the version "before → after" is shown, then the status is refreshed. Routers get the same version as the server or computer the button was pressed on: update that one first. The VERSION column shows which routers are behind.

**Direct path PC ⇄ router without the VPS.** If the PC has a public IP ("both" mode), `gpx` → **p** gives the routers a second tunnel — to this PC. It all goes over the keys through the VPS, without copying GPX-JOIN: the PC registers the router on its own gpx-hub and hands it the answer with `gpx link add`. The VPS tunnel is not restarted. The PC main screen shows each router on one line with a column and ping per path, e.g. `PC ✓ 3 ms   VPS ✓ 49 ms`. `ssh NAME` takes the working path, the direct one first. A router in the same network as the PC may not reach its own public IP (the provider router has no hairpin NAT) — at home use its local address then.

**Reboot routers.** Server: `gpx-hub` → **r**, computer: `gpx` → **r** (Enter — all, or a name). It always asks first. Tunnels and protection come back by themselves.

**Updating.** `gpx update` on every device (router, server, computer). Tunnels, keys and firewall rules are not touched. A router with an older gpx is still listed: its locks follow the overall protection state and GP shows a dash.

---

### Telegram bot: alerts

The bot runs on the server (`gpx-hub`) and writes to invited people when:

- a router or node is unreachable for more than 3 minutes, and when it is back;
- a client goes online with an IP that is not one of the nodes, or with its own real IP (leak);
- GoodPass is down, lock 1 or 2 is open, ping is high, a router does not answer;
- a client moved to another node;
- firmware updates got switched on on a router.

When a node is offline, the bot lists the clients going through it. The ping of a client is the whole path: server → router plus router → tunnel → node → internet (`1.1.1.1`); the default limit is 250 ms.

Setup: create a bot in @BotFather, then run `sudo gpx-hub bot setup` on the server and paste the token. You get a one-time owner link. Everything is done with buttons under the chat: status, journal (who is online now, when each one dropped and came back, for 24 hours, 7 or 30 days), silence, help, and for the owner also invite, people and ping limit. The owner invites others with the Invite button (one person per link, 24 hours). Strangers get no answer. Commands work too: `/status`, `/mute 12`, `/ping 250`.

**Lock guard and trouble reports.** `sudo gpx-hub guard on`: after every poll the server switches on locks 1 and 2 that are off on client routers (never on nodes). To open a lock for a while give the minutes: `gpx protect lock2 off 30`; the guard leaves it alone until then. For every trouble the server takes a report from the router with the likely cause: reboot, provider, GoodPass, node, locks. Reports are kept for 90 days in `/var/lib/gpx-hub/reports`; see `gpx-hub reports` or the Reports button of the bot.

The bot is a Docker container, `gpx-bot`, without root rights: it only reads the status and never logs in to routers. Docker with compose is needed. Everything is in `/opt/gpx-bot`: you may edit `docker-compose.yml` (updates keep your changes), `.env` has the time zone, language and backup time, `secrets/` the token, `data/` people and the journal. Data is refreshed every minute, tunnels are checked every minute. For an offline router the bot shows whether its last public IP answers ping (unless the provider blocks ping). If the server itself is down, there are no alerts.

Every night at 4:00 the bot sends the owner a backup: a file with people, the journal and settings, without the token. If it fails, the bot says why and tries again in 10 minutes. To restore: `sudo gpx-hub bot restore FILE`.

## Commands without the menu

```text
gpx | gpx device [router|pc|server] | help | version | update [version]
Computer:  gpx routers [--full] | connect NAME | net-check | key [NAME|all] | update-routers [NAME|all] | poll | sync | direct | reboot-routers [NAME|all]
Router:    gpx status | check | summary | protect on|off|status | test up|run|down|clients
           gpx protect lock1|lock2 on|off [min]   (off 10 = off for 10 minutes)
           gpx noupdate on|off|status | role status|node|client|restore
           gpx link request NAME SERVER[:PORT] | answer 'GPX-OK ...' | on | off | status
Server:    gpx-hub list | add 'GPX-JOIN ...' | ssh NAME | remove NAME | import NAME PORT | init
           gpx-hub key NAME|all | poll | cron | update-routers [NAME|all] | sync | trust - | keys | reboot-routers [NAME|all]
```

Flags before the command: `-n` shows what would be done without changing anything; `-y` skips questions.
Anything that changes protection, role or access first says what will change and asks `[y/N]`.

## Security

- The installer downloads code from GitHub over HTTPS and runs it. There is no signature. Pin a tag to get the same version everywhere: `sh -c "$(curl -fsSL .../install.sh)" - v0.7.4`.
- On the server every router has its own key and port (`restrict,port-forwarding,permitlisten="PORT"`), so it cannot take another router's port. `rtunnel` has no shell and no password.
- The router accepts the server's host key on first connection, like `ssh` does. Connect the first time when you are sure the address is your server.
- The router key `/etc/gpguard/id_dropbear` ends up in router settings backups. If a backup leaks: `gpx-hub remove NAME` and connect the router again.
- "Send key" / "Allow key" give that key **root** on the router. Use only your own keys.

## Limitations

- `curl ifconfig.me` in the router console shows the provider IP: that is the router's own traffic, not a leak. Test devices with menu 1 → 4.
- Port forwarding to devices behind the router does not work while protection is on.
- A device with a second internet path (mobile data, another Wi-Fi) bypasses the router.
- Tested on GL-MT3000 with firmware 4.11.x. Other GL.iNet models will likely work but were not tested.

## Development

```sh
sh tests/run.sh                                         # tests: mocks instead of uci, iptables, ssh
SHELL_UNDER_TEST="busybox sh" busybox sh tests/run.sh   # like on the router
```

POSIX sh: runs in busybox ash (router), dash and bash. MIT license.
