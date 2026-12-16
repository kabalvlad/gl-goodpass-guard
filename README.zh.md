[Русский](README.md) | [English](README.en.md) | **中文** | [Íslenska](README.is.md)

# gpx —— 为搭载 GoodPass 的 GL.iNet 路由器提供防护与远程访问

## 项目简介

**gpx** 是一个带有简单编号菜单（1、2、3……）的命令行程序，适用于三类设备：

| 设备 | gpx 的作用 |
|---|---|
| **路由器** GL.iNet（调制解调器） | 让其后所有设备的网络流量只经过加密的 GoodPass 隧道。隧道一旦断开就完全断网，真实 IP 绝不泄露（kill switch，断网保护）。阻止固件自行更新，修改 GoodPass 角色，并保持一条通往你的服务器的常驻 SSH 隧道 |
| **用户电脑** | 显示所有通过 gpx 隧道连接的路由器及其状态：在线/离线、防护、更新、角色、固件版本。一条命令即可 SSH 登录任意路由器，并可检查连通性 |
| **中转服务器** | 一台 VPS，或一台拥有公网 IP 的电脑。即使所有设备都在 NAT 之后，路由器和电脑也能通过它互相连接 |

### 为什么需要它

- **隐藏真实 IP。** 路由器后的设备只能通过所选的 GoodPass 节点（例如位于另一个国家）上网。隧道断开时直接断网，而不是绕过隧道直连。
- **无需手动配置。** 过去需要按照包含几十条命令的长篇说明操作，现在只需一个菜单项，并自带检查。
- **访问远方的路由器。** 放在亲戚家或其他国家的路由器通常位于运营商 NAT 之后，无法直接访问。gpx 会主动保持一条通往你的服务器的隧道，你只需按名称登录：`ssh gpx-tbilisi`。
- **一目了然。** 在电脑上即可看到哪些路由器在线、防护是否开启。
- **兼容已配置的路由器。** gpx 能识别之前手动完成的配置，不会破坏它。

---

## 安装 —— 任何设备只需一行命令

路由器（SSH 终端或 GoodCloud → Terminal）、电脑或 VPS，命令完全相同：

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
```

安装完成后，gpx 会**询问一次**这是哪种设备，并记住你的选择：

```
  1) 路由器（GL.iNet 调制解调器）   —— 防护、更新、通往服务器的隧道
  2) 用户电脑                       —— SSH 登录路由器、检查连通性
  3) 中转服务器                     —— VPS 或拥有公网 IP 的电脑，所有设备经由它连接
```

之后只需运行 `gpx`。可在菜单中或用 `gpx device router|pc|server` 更改设备类型。

- 安装过程**不会改动任何设置**：防护、更新封锁和隧道都由你自己开启。
- 在路由器上，程序安装到 `/etc/gpguard`，重启和固件升级后依然保留。在电脑上安装到 `~/.local/share/gpx`，无需 root。
- 更新：菜单项“更新 gpx”或 `gpx update`。

> 程序界面为俄语。

---

## 路由器菜单

| 菜单项 | 功能 |
|---|---|
| 1. 防护 | 锁 1：禁止 lan→wan 直连。锁 2（`KS_FWD`）：“只能走隧道”，即使锁 1 被打开也依然有效。DNS 锁，关闭 IPv6 和 UPnP。提供检查、“虚拟客户端”实时测试、各设备流量统计（隧道 / 绕行） |
| 2. 更新 | 未经你允许，路由器不检查也不下载更新。GoodCloud 照常工作 |
| 3. 角色 | 将 MT3000 设为 GoodPass 节点（固件 4.11.1 默认不允许）或客户端，可回滚 |
| 4. SSH 访问 | 通往中转服务器的常驻隧道。连接只需复制粘贴两次 |

## 电脑菜单

主界面列出通过 gpx 隧道连接的路由器（在线 / 离线）。菜单项：连接路由器、详细表格、连通性检查、把你的密钥发送到路由器（免密码登录）、设置中转服务器、添加路由器、为未命名隧道命名、更新 `~/.ssh/config`、`~/.ssh/config` 中的其他主机。

```
#   路由器           连接       防护          更新         角色     固件
1   tbilisi          ✓ 在线     ✓ 开启        ✓ 已封锁     客户端   4.11.1
2   minsk            ✗ 离线     -
```

---

## 通过中转服务器 SSH 访问远方路由器

```
 电脑 ──ssh──► 中转服务器 ◄══隧道══ 路由器 “tbilisi”
              （公网 IP） ◄══隧道══ 路由器 “minsk”
```

路由器和电脑都是**主动**连接服务器（出站连接），因此任何一端存在 NAT 都没有影响。

| 中转服务器 | 适用情况 | 设置方法 |
|---|---|---|
| **本机电脑** | 电脑有公网 IP，或运营商路由器已将端口转发到这台电脑 | 电脑：`gpx` → 5 → 2 |
| **VPS** | 电脑没有公网 IP | 电脑：`gpx` → 5 → 1（gpx 会自动安装到 VPS 上） |

服务器上会创建用户 `rtunnel`：没有密码和 shell，只能建立隧道，每台路由器使用独立端口。需要 Linux 和 OpenSSH 8.2 以上版本。

### 连接路由器 —— 复制粘贴两次

1. **路由器：** `gpx` → 4 → 1。输入名称（例如 `tbilisi`）和服务器地址，得到一行 `GPX-JOIN v1 tbilisi ssh-ed25519 AAAA...`
2. **电脑：** `gpx` → 6，粘贴这一行，得到回复 `GPX-OK v1 tbilisi 203.0.113.10 22 rtunnel 2223`
3. **路由器：** `gpx` → 4 → 2，粘贴回复。隧道随即建立，断线和重启后会自动恢复。

然后在电脑上：`gpx` → 4（免密码登录），`gpx` → 8，之后在任何终端都可以使用 `ssh gpx-tbilisi`。
在使用 gpx 之前手动连接的路由器会显示为 `port-2223`，菜单项 7 可以为它命名，无需更改任何配置。

---

## 不使用菜单的命令

```text
gpx | gpx device [router|pc|server] | help | version | update [版本]
电脑：    gpx routers [--full] | connect 名称 | net-check
路由器：  gpx status | check | summary | protect on|off|status | test up|run|down|clients
          gpx noupdate on|off|status | role status|node|client|restore
          gpx link request 名称 服务器[:端口] | answer 'GPX-OK ...' | on | off | status
服务器：  gpx-hub list | add 'GPX-JOIN ...' | ssh 名称 | remove 名称 | import 名称 端口 | init
```

命令前的参数：`-n` 只显示将要执行的操作而不做任何更改；`-y` 跳过确认。
任何会改变防护、角色或访问权限的操作，都会先说明将要改变什么，并询问 `[y/N]`。

## 安全

- 安装程序通过 HTTPS 从 GitHub 下载代码并运行，没有签名。若要在所有设备上使用同一版本，请指定标签：`sh -c "$(curl -fsSL .../install.sh)" - v0.4.0`。
- 服务器上每台路由器都有独立的密钥和端口（`restrict,port-forwarding,permitlisten="端口"`），无法占用其他路由器的端口。`rtunnel` 没有 shell 和密码。
- 路由器在首次连接时接受服务器的主机密钥，与 `ssh` 首次登录相同。请在确认地址确实是你的服务器时进行首次连接。
- 路由器密钥 `/etc/gpguard/id_dropbear` 会包含在路由器的配置备份中。如果备份泄露：执行 `gpx-hub remove 名称`，然后重新连接路由器。
- “发送密钥”/“允许密钥登录”会授予该密钥路由器的 **root** 权限。只添加你自己的密钥。

## 局限

- 在路由器控制台中执行 `curl ifconfig.me` 显示的是运营商 IP：这是路由器自身的流量，并非泄露。请用菜单 1 → 4 测试设备。
- 防护开启时，无法向路由器后的设备做端口转发。
- 拥有第二条上网通道的设备（移动数据、其他 Wi-Fi）会绕过路由器。
- 已在 GL-MT3000、固件 4.11.x 上测试。其他 GL.iNet 型号很可能可用，但尚未测试。

## 开发

```sh
sh tests/run.sh                                         # 测试：用桩程序代替 uci、iptables、ssh
SHELL_UNDER_TEST="busybox sh" busybox sh tests/run.sh   # 模拟路由器环境
```

POSIX sh：可在 busybox ash（路由器）、dash 和 bash 中运行。MIT 许可证。
