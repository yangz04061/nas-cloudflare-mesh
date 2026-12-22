# 部署任务：在群晖 DS225+ 的 Ubuntu 虚拟机中部署 Cloudflare Mesh 节点，作为家庭局域网的出网网关

> 本文档写给执行命令的 AI 助手。**A 部分由用户在 DSM 网页界面完成**，**B 部分由 AI 在 Mesh 虚拟机里执行**，**C 部分由用户完成**。请严格按顺序执行，每一步检查"通过条件"，不满足就按"失败处理"停下来向用户报告，不要自行发挥。

## 0. 背景与架构

- 之前的方案（在 DSM 的 Docker 里跑 `cloudflare/mesh` 容器）**已放弃**：Mesh 需要内核支持 nf_tables，DSM 内核没有，容器共用宿主机内核，无法绕过。
- 新方案：在群晖 Virtual Machine Manager（VMM）里运行一台**专用**的 Ubuntu Server 24.04 虚拟机，安装官方 `cloudflare-mesh` 软件包。虚拟机通过 VMM 默认的桥接网络在局域网里拥有固定 IP `192.168.50.250`。

```
局域网设备 --(网关=192.168.50.250)--> Mesh 虚拟机 --MASQUE 隧道--> Cloudflare --> Internet
```

官方参考：
- 安装与要求：https://developers.cloudflare.com/mesh/get-started/
- 路由与 Split Tunnels：https://developers.cloudflare.com/mesh/features/routes/

## 1. 参数

| 变量 | 值 | 说明 |
|---|---|---|
| `LAN_SUBNET` | `192.168.50.0/24` | 华硕 RT-AX86U 默认网段 |
| `LAN_GATEWAY` | `192.168.50.1` | 路由器 |
| `MESH_IP` | `192.168.50.250` | Mesh 虚拟机的固定 IP，必须在 DHCP 地址池之外 |
| `NAS_IP` | 用户提供 | 群晖自身 IP，必须是固定 IP，网关为 `192.168.50.1` |

如果用户的网段不是 `192.168.50.0/24`，停下来询问用户使用哪个地址，不要自己猜。

## 2. 执行规则（必须遵守）

1. **节点令牌（MESH_NODE_TOKEN）是机密**：不要在输出、日志、报告里打印；执行注册命令时在命令前加一个空格，避免写入 shell 历史。
2. 不要修改：DSM 的网络和防火墙、群晖上其他虚拟机和容器、路由器设置。
3. 不要重启 NAS；重启 Mesh 虚拟机前先征得用户同意。
4. **不要修改 Mesh 虚拟机的网络配置（netplan）**，除非用户明确同意并且用户此时能通过 VMM 控制台登录虚拟机。改错会导致 SSH 断开、需要人工救援。
5. 每一步都要能重复执行（已完成就跳过）。
6. 遇到"失败处理"中描述的情况，停下并按第 9 节格式报告。

---

## A 部分：用户在 DSM 中完成（AI 只核对，不执行）

AI 开始 B 部分之前，向用户逐项确认以下内容已完成：

### A1. 群晖自身改为固定 IP（避免以后远程连不上 NAS）
DSM → **控制面板 → 网络 → 网络界面** → 选中网口 → **编辑** → **手动设置网络配置**：
- IP：群晖当前 IP（例如 `192.168.50.x`）
- 子网掩码：`255.255.255.0`
- 网关：`192.168.50.1`
- DNS：`192.168.50.1`

如果 NAS 装了 VMM，网口名可能显示为 `ovs_eth0`，照样修改即可。**建议在家里的局域网操作**，改错时还能就近恢复。

### A2. 路由器 DHCP 地址池
华硕后台 → **内部网络（LAN） → DHCP 服务器**：地址池改为 `192.168.50.10` ~ `192.168.50.200`，保证 `.250` 不会被分配给别的设备。**默认网关和 DNS 两项此时保持为空。**

### A3. 在 VMM 中新建 Mesh 专用虚拟机
DS225+（J4125 四核、当前共 10 GB 内存）资源足够再跑一台小虚拟机。**不要复用已有的 Ubuntu 虚拟机**：Mesh 节点会把这台虚拟机自身的流量也导入 Cloudflare 隧道，会影响上面已有的服务（尤其是从外网访问的服务）。

1. 下载 Ubuntu Server 24.04 LTS ISO，上传到 NAS。
2. VMM → **虚拟机 → 新增 → 创建 Linux**：
   - 名称：`cf-mesh`
   - CPU：**3 个**（官方最低要求 3 vCPU；VMM 允许与其他虚拟机共享物理核）
   - 内存：**2 GB**
   - 硬盘：**16 GB**
   - 网络：**Default VM Network**（桥接到局域网）
   - 开机 ISO：选择 Ubuntu Server ISO
3. 安装 Ubuntu 时：
   - **网络配置**：编辑网卡 → IPv4 → **Manual（手动）**
     - Subnet `192.168.50.0/24`，Address `192.168.50.250`，Gateway `192.168.50.1`，Name servers `1.1.1.1,223.5.5.5`
   - 镜像地址可改为 `https://mirrors.tuna.tsinghua.edu.cn/ubuntu/` 加快速度
   - 勾选 **Install OpenSSH server**
   - 主机名：`cf-mesh`
4. 安装完成后，在 VMM 中设置该虚拟机 **自动启动**（虚拟机 → 编辑 → 其他 → 自动启动：是）。

### A4. Cloudflare 后台创建节点
https://dash.cloudflare.com/?to=/:account/mesh → **Add participant → Add node** → 名称 `home-nas` → **Create node** → 选择 **Linux** → 复制安装说明中的令牌备用（不要贴到公开的地方）。如果之前已经为 Docker 方案创建过节点，可以直接沿用那个节点的令牌。

---

## B 部分：AI 在 Mesh 虚拟机中执行

AI 通过 SSH 登录 Mesh 虚拟机执行：`ssh <用户名>@192.168.50.250`（用户名、密码或密钥向用户索取）。

### B1. 环境检查

```sh
. /etc/os-release; echo "$PRETTY_NAME $VERSION_CODENAME"
uname -m; uname -r; nproc; free -m; df -h /
ip -br -4 addr
ip -4 route show default
cat /etc/netplan/*.yaml 2>/dev/null | grep -nE 'dhcp4|addresses|via|nameservers' 
sudo nft list tables >/dev/null 2>&1 && echo "nft OK" || sudo modprobe nf_tables && echo "nft module OK"
```

**通过条件**
- 系统为 Ubuntu 24.04（`noble`），架构 `x86_64`。
- 网卡 IPv4 为 `192.168.50.250/24`，默认路由 `via 192.168.50.1`。
- netplan 中**不是** `dhcp4: true`。
- nft 检查输出 `nft OK` 或 `nft module OK`。

**需要提醒但不阻塞**：`nproc` < 3 或内存 < 1900 MB。

**失败处理**
- 网卡是 DHCP 地址或不是 `.250` → 停止，请用户在 VMM 控制台里按 A3 第 3 步的参数改为固定 IP（或用户明确授权后由 AI 修改 netplan，见规则 4）。
- 默认网关不是 `192.168.50.1` → 停止报告。

### B2. 安装 cloudflare-mesh

```sh
if ! command -v warp-cli >/dev/null; then
  curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | sudo gpg --yes --dearmor -o /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ $(. /etc/os-release && echo $VERSION_CODENAME) main" | sudo tee /etc/apt/sources.list.d/cloudflare-client.list
  sudo apt-get update -qq && sudo apt-get install -y -qq cloudflare-mesh
fi
warp-cli --version
```

**通过条件**：`warp-cli --version` 有版本号输出。

**失败处理**：访问 `pkg.cloudflareclient.com` 超时或失败 → 停止报告，请用户提供可用的网络代理。

### B3. 开启 IP 转发（持久化）

```sh
printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\nnet.ipv6.conf.all.accept_ra = 2\n' | sudo tee /etc/sysctl.d/99-zzz-cloudflare-warp-connector.conf
sudo sysctl --system >/dev/null
sysctl net.ipv4.ip_forward
```

**通过条件**：输出 `net.ipv4.ip_forward = 1`。

### B4. 注册节点并连接

如果 `sudo warp-cli status` 已显示 `Connected`，并且 `sudo warp-cli registration show` 显示已注册为 connector，跳过本步。

否则向用户索取节点令牌，然后执行（命令前有一个空格）：

```sh
 sudo warp-cli --accept-tos connector new '<用户提供的令牌>'
sudo warp-cli --accept-tos connect
for i in $(seq 1 36); do sudo warp-cli status | grep -q Connected && break; sleep 5; done
sudo warp-cli status
```

**通过条件**：`warp-cli status` 输出包含 `Connected`，Cloudflare 后台该节点显示 **Online**。

**失败处理**：一直 `Connecting` → 查看 `sudo journalctl -u warp-svc --no-pager -n 80`（令牌打码），报告给用户；常见原因是令牌错误、设备配置文件不是 MASQUE、未开启 Gateway 代理。

### B5. 暂停：用户在 Cloudflare 后台修改设置

节点 Connected 后，**停下来请用户完成以下设置，用户回复"已完成"后再继续**：

1. **Team & Resources → Devices → Device profiles**，找到 Mesh 节点使用的配置文件（向导创建的那一个，匹配条件为 `warp_connector@<团队名>.cloudflareaccess.com`）。**不要改手机和电脑使用的默认配置文件。**
2. 该配置文件的 **Split Tunnels** 改为 **Exclude** 模式（除排除项外全部走 Cloudflare）。
3. 排除列表调整：
   - **删除** `100.64.0.0/10`
   - **添加** `100.80.0.0/12` 和 `100.112.0.0/12`
   - 原因：`100.64.0.0/12`（Cloudflare 源地址）和 `100.96.0.0/12`（Mesh IP）必须走隧道，不能被排除。
   - **保留** `192.168.0.0/16`、`10.0.0.0/8`、`172.16.0.0/12` 等私网排除项。
4. 隧道协议保持 **MASQUE**。
5. **Traffic controls → Traffic settings → Proxy and inspection**：确认已开启代理，并勾选 **TCP** 和 **UDP**。
6. **暂时不要**给节点添加任何 Routes（B7 测试失败时才需要）。

设置生效后重连：

```sh
sudo warp-cli disconnect; sleep 3; sudo warp-cli connect; sleep 10; sudo warp-cli status
```

### B6. 测试虚拟机自身出口

```sh
curl -s -m 15 https://www.cloudflare.com/cdn-cgi/trace | grep -E '^(ip|loc|warp|gateway)='
curl -s -o /dev/null -w '%{http_code}\n' -m 15 https://www.google.com/generate_204
```

**通过条件**：`loc` 不是 `CN`，`warp=on` 或 `gateway=on`，google 返回 `204`。

**失败处理**：`loc=CN` 或 `warp=off` → Split Tunnels 仍是 Include 模式或修改未生效，请用户核对 B5。

### B7. 测试局域网设备经由虚拟机出网（需要用户配合）

请用户找一台电脑，**临时**手动设置网络：IP `192.168.50.20`、掩码 `255.255.255.0`、网关 `192.168.50.250`、DNS `1.1.1.1`，然后用浏览器打开 https://www.cloudflare.com/cdn-cgi/trace 。同时 AI 在虚拟机上观察转发：

```sh
sudo timeout 20 tcpdump -ni any host 192.168.50.20 -c 30 2>/dev/null | tail -n 30
```

- **成功**：页面显示 `loc` 不是 `CN`，能打开 Google → 进入 C 部分。
- **失败（页面打不开）**：按顺序尝试下面两个办法，每做一个就请用户在测试电脑上重试：
  1. 请用户在 Cloudflare 后台 **Networking → Mesh → home-nas → Routes → Add route** 添加 `192.168.50.0/24`，让回程流量回到本节点。
  2. 若仍失败，在虚拟机上把局域网流量做源地址转换后再进隧道（`CloudflareWARP` 为 Mesh 创建的网卡名，先用 `ip -br link` 确认）：
     ```sh
     sudo nft add table ip lan_nat
     sudo nft 'add chain ip lan_nat post { type nat hook postrouting priority srcnat; }'
     sudo nft add rule ip lan_nat post ip saddr 192.168.50.0/24 oifname "CloudflareWARP" masquerade
     ```
     如果这样能通，向用户报告并说明该规则重启后会丢失，需要另做持久化（不要自行修改系统 nftables 配置文件）。
- 测试结束后提醒用户把测试电脑改回自动获取 IP。

---

## C 部分：用户完成（AI 只在报告中列出）

1. **全家启用**：华硕后台 → 内部网络（LAN） → DHCP 服务器 → **默认网关** 填 `192.168.50.250`，**DNS 服务器** 填 `1.1.1.1`，应用。设备重新连接 WiFi 后生效。
2. **群晖不受影响**：群晖已在 A1 设为固定 IP，网关仍是路由器，远程访问 NAS 不受影响。
3. **回退**：把 DHCP 服务器的默认网关和 DNS 清空并应用，然后重启路由器。
4. **注意**：Mesh 虚拟机或 NAS 关机时，全家会断网；先回退再维护。
5. 已安装 Cloudflare One 客户端的手机/电脑，在家时建议关闭客户端，避免双重隧道。

## 8. 卸载（仅在用户要求时执行）

先确认用户已完成 C3 回退，再在虚拟机中执行：

```sh
sudo warp-cli disconnect
sudo warp-cli registration delete
sudo apt-get remove -y cloudflare-mesh
sudo rm -f /etc/sysctl.d/99-zzz-cloudflare-warp-connector.conf
```

然后由用户在 Cloudflare 后台删除节点，在 VMM 中删除虚拟机。

## 9. 完成后的报告格式

```
结果：成功 / 失败（停在第 X 步）
A 部分确认：A1 NAS 固定 IP / A2 DHCP 地址池 / A3 虚拟机 / A4 令牌（各自 是/否）
虚拟机环境：系统版本、vCPU、内存、IP、默认网关、nft 检查结果
Mesh：warp-cli 版本，warp-cli status 输出
B6 虚拟机出口：ip / loc / warp / gateway，google 204 是否成功
B7 局域网测试：成功/失败，是否添加了 Route，是否用了 NAT 规则
警告：（资源不足、需持久化的规则等）
需要用户做的事：（C 部分及未完成项）
错误详情：（关键日志，令牌打码）
```
