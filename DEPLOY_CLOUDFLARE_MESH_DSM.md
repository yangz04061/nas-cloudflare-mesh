# 部署任务：在群晖 DSM 上部署 Cloudflare Mesh 节点，作为家庭局域网的出网网关

> 本文档写给在这台群晖 NAS 上执行命令的 AI 助手。请严格按顺序执行，每一步完成后检查"通过条件"，不满足就按"失败处理"停下来向用户报告，不要自行发挥。

## 0. 目标与架构

在 NAS 上用 Docker 运行官方镜像 `cloudflare/mesh:latest`，容器通过 **macvlan** 在局域网里拥有独立 IP（默认 `192.168.50.250`）。局域网设备把默认网关设为这个 IP 后，外网流量经 Cloudflare Zero Trust 出去。

```
局域网设备 --(网关=MESH_IP)--> NAS 上的 cloudflare-mesh 容器 (macvlan) --MASQUE 隧道--> Cloudflare --> Internet
```

参考：官方容器部署文档 https://developers.cloudflare.com/mesh/guides/run-mesh-in-containers/

本说明及配套文件（`compose.yaml`、`S99tun-for-mesh.sh`、`.env.example`）位于 https://github.com/yangz04061/nas-cloudflare-mesh 。如果用户已把仓库克隆到 `/volume1/docker/cloudflare-mesh`，第 5、7 步中的文件已存在，核对内容一致后直接使用即可。

## 1. 参数

| 变量 | 默认值 | 说明 |
|---|---|---|
| `LAN_SUBNET` | `192.168.50.0/24` | 华硕 RT-AX86U 默认网段，第 3 步会自动核对 |
| `LAN_GATEWAY` | `192.168.50.1` | 路由器 IP |
| `MESH_IP` | `192.168.50.250` | 容器的局域网 IP，必须在路由器 DHCP 地址池之外 |
| `TEST_IP` | `192.168.50.251` | 端到端测试用的临时容器 IP，同样必须在地址池之外 |
| `PARENT_IF` | 自动检测 | NAS 连接局域网的网口，常见为 `eth0` / `ovs_eth0` / `bond0` |
| `PROJECT_DIR` | `/volume1/docker/cloudflare-mesh` | 项目目录 |
| `DOCKER_NET` | `mesh_lan` | macvlan 网络名 |

如果检测到的网段不是 `192.168.50.0/24`，**停止并询问用户** `MESH_IP`、`TEST_IP` 应该用哪两个地址，不要自己猜。

## 2. 执行规则（必须遵守）

1. 所有 docker 命令用 `sudo` 执行。
2. **节点令牌（MESH_NODE_TOKEN）是机密**：不要在输出、日志、报告里打印它；只写入 `PROJECT_DIR/.env`，权限 `600`。
3. 不要修改：DSM 自身的网络配置、防火墙、其他已有容器/网络/卷、路由器。
4. 不要执行 `docker system prune`、`docker volume prune`、`docker network prune`，不要重启 NAS，除非用户明确同意。
5. 每一步都要能重复执行（先检查是否已存在，存在就跳过）。
6. **注意 macvlan 的特性**：NAS 宿主机本身无法直接 ping 或访问 `MESH_IP`，这是正常现象，不是故障。测试必须用同一 macvlan 网络上的另一个容器进行（第 8 步）。
7. 遇到"失败处理"中描述的情况，停下并按第 11 节格式报告。

## 3. 环境检查

```sh
uname -m; uname -r; nproc; free -m
cat /etc.defaults/VERSION 2>/dev/null | grep -E 'productversion|buildnumber'
sudo docker --version
sudo docker compose version 2>/dev/null || sudo docker-compose version
ip -4 route show default
ip -br -4 addr
ls -l /dev/net/tun 2>&1
ls /lib/modules 2>/dev/null | grep -E '^tun\.ko|nf_tables|nft_' 
```

**确定 `PARENT_IF`**：取 `ip -4 route show default` 输出中 `dev` 后面的网口名，并确认该网口的 IPv4 地址落在 `LAN_SUBNET` 内。

**通过条件**
- `uname -m` 为 `x86_64` 或 `aarch64`（镜像只提供 amd64 / arm64）。
- 有可用的 compose 命令（`docker compose` 或 `docker-compose`，后文记为 `$COMPOSE`）。
- `PARENT_IF` 已确定，且网段与 `LAN_SUBNET` 一致。

**需要提醒用户但不阻塞**
- `nproc` < 3 或内存 < 1024 MB：低于官方最低要求，可能吞吐很低或不稳定。
- 没看到 `nf_tables` 相关模块：可能内核内置，也可能不支持，以第 7 步容器日志为准。

**失败处理**：架构不支持、没有 Docker → 停止报告。

## 4. 检查 IP 是否空闲

```sh
ping -c 2 -W 1 192.168.50.250; ping -c 2 -W 1 192.168.50.251
ip neigh show | grep -E '192\.168\.50\.(250|251) '
```

**通过条件**：两个 IP 都 ping 不通，且 ARP 表中没有可达（REACHABLE/STALE 带 MAC）的记录。

**失败处理**：任一 IP 已被占用 → 停止，请用户换 IP 或在路由器上释放。

**向用户确认一次**：路由器（华硕后台 → 内部网络 LAN → DHCP 服务器）的地址池结束地址是否已改为小于 250（建议 `192.168.50.10`–`192.168.50.200`）。用户确认前不要进入第 7 步。

## 5. tun 设备（含开机自动加载）

```sh
if [ ! -c /dev/net/tun ]; then
  sudo mkdir -p /dev/net
  sudo insmod /lib/modules/tun.ko
fi
ls -l /dev/net/tun
```

持久化（DSM 开机会执行 `/usr/local/etc/rc.d/` 下的 `.sh` 脚本）：

```sh
sudo tee /usr/local/etc/rc.d/S99tun-for-mesh.sh >/dev/null <<'EOF'
#!/bin/sh
case "$1" in
  start|"")
    [ -c /dev/net/tun ] || { mkdir -p /dev/net; insmod /lib/modules/tun.ko; }
    ;;
esac
exit 0
EOF
sudo chmod 755 /usr/local/etc/rc.d/S99tun-for-mesh.sh
```

**通过条件**：`/dev/net/tun` 是字符设备（`ls -l` 输出以 `c` 开头）。

**失败处理**：`insmod` 报错且 `/dev/net/tun` 不存在 → 停止报告完整错误。

**在报告中提醒用户**：如果重启后 tun 没有自动加载，改用 DSM「控制面板 → 任务计划 → 新增 → 触发的任务 → 用户定义的脚本」（用户 root，事件"开机"），内容为上面 `start` 分支里的那一行。

## 6. 准备目录、令牌和 macvlan 网络

### 6.1 目录与令牌

```sh
sudo mkdir -p /volume1/docker/cloudflare-mesh/data
cd /volume1/docker/cloudflare-mesh
```

- 如果 `.env` 已存在且包含 `MESH_NODE_TOKEN=` 且值非空 → 跳过。
- 否则向用户索取节点令牌（用户在 Cloudflare 后台 https://dash.cloudflare.com/?to=/:account/mesh → Add participant → Add node → Docker Compose 中复制）。拿到后：

```sh
umask 077
printf 'MESH_NODE_TOKEN=%s\n' "<用户提供的令牌>" | sudo tee /volume1/docker/cloudflare-mesh/.env >/dev/null
sudo chmod 600 /volume1/docker/cloudflare-mesh/.env
```

不要回显令牌内容。

### 6.2 macvlan 网络

```sh
if ! sudo docker network inspect mesh_lan >/dev/null 2>&1; then
  sudo docker network create -d macvlan \
    --subnet=192.168.50.0/24 \
    --gateway=192.168.50.1 \
    --ip-range=192.168.50.248/29 \
    -o parent=<PARENT_IF> \
    mesh_lan
fi
sudo docker network inspect mesh_lan --format '{{.Driver}} {{json .IPAM.Config}} {{json .Options}}'
```

`--ip-range=192.168.50.248/29` 覆盖 .248–.255，容器只会使用显式指定的 `.250`、`.251`。

**通过条件**：Driver 为 `macvlan`，parent 为检测到的 `PARENT_IF`。

**失败处理**：已存在同名网络但参数不同 → 停止报告，不要删除重建。

## 7. 部署容器

写入 `/volume1/docker/cloudflare-mesh/compose.yaml`（已存在且内容相同则跳过）：

```yaml
services:
  cloudflare-mesh:
    image: cloudflare/mesh:latest
    container_name: cloudflare-mesh
    cap_add:
      - NET_ADMIN
      - NET_RAW
    devices:
      - /dev/net/tun:/dev/net/tun
    environment:
      MESH_NODE_TOKEN: ${MESH_NODE_TOKEN}
      SRCNAT_ENABLED: "true"
    sysctls:
      net.ipv4.ip_forward: "1"
    volumes:
      - /volume1/docker/cloudflare-mesh/data:/var/lib/cloudflare-warp
    networks:
      mesh_lan:
        ipv4_address: 192.168.50.250
    restart: unless-stopped

networks:
  mesh_lan:
    external: true
```

启动并等待连接（最多 180 秒）：

```sh
cd /volume1/docker/cloudflare-mesh
sudo $COMPOSE pull
sudo $COMPOSE up -d
for i in $(seq 1 36); do
  s=$(sudo docker exec cloudflare-mesh warp-cli status 2>&1)
  echo "$s" | grep -q 'Connected' && { echo "$s"; break; }
  sleep 5
done
sudo docker exec cloudflare-mesh warp-cli status
sudo docker logs --tail 80 cloudflare-mesh 2>&1 | grep -viE 'token'
```

**通过条件**：`warp-cli status` 输出包含 `Connected`。

**失败处理**（停止并报告日志，日志中如出现令牌要先打码）
- `pull` 失败（国内访问 Docker Hub 受限）→ 请用户在 Container Manager → 注册表 → 设置 中配置镜像加速，或提供可用的代理。
- 日志含 `nftables` / `nf_tables` / `Operation not supported` / `Protocol not supported` → 该 DSM 内核缺少 nftables 支持，此方案在宿主机 Docker 上不可行；建议用户改用 Virtual Machine Manager 中的 Debian 12 虚拟机部署。
- 日志含 `tun` / `/dev/net/tun` 相关错误 → 回到第 5 步检查。
- 一直 `Connecting` → 可能是令牌错误、设备配置文件不是 MASQUE、或 Gateway proxy 未开启，报告给用户检查 Cloudflare 后台。

## 8. 暂停：用户需要在 Cloudflare 后台完成的设置

节点 `Connected` 后，**停下来请用户完成以下设置，并在用户回复"已完成"后再继续第 9 步**：

1. **Networking → Mesh → 该节点 → Routes**：添加 CIDR 路由 `192.168.50.0/24`（让外网回程流量回到本节点）。
2. **Team & Resources → Devices → Device profiles → Mesh 节点使用的配置文件**：
   - Split Tunnels 从 **Include** 改为 **Exclude** 模式（除排除项外全部走 Cloudflare）。
   - 删除 `100.64.0.0/10`，改加 `100.64.0.0/11` 和 `100.112.0.0/12`（Mesh 使用 `100.96.0.0/12`，不能被排除）。
   - 保留 `192.168.0.0/16` 等私网排除项。
   - 隧道协议保持 **MASQUE**。
3. 确认 Gateway 的 TCP / UDP 代理已开启（Mesh 向导默认会开）。

设置生效后重连一次节点：

```sh
sudo docker exec cloudflare-mesh warp-cli disconnect; sleep 3
sudo docker exec cloudflare-mesh warp-cli connect; sleep 10
sudo docker exec cloudflare-mesh warp-cli status
```

## 9. 端到端测试（模拟一台以 MESH_IP 为网关的局域网设备）

```sh
sudo docker run --rm --network mesh_lan --ip 192.168.50.251 --cap-add NET_ADMIN \
  --dns 1.1.1.1 alpine:3 sh -c '
    ip route replace default via 192.168.50.250
    echo "== trace =="; wget -qO- -T 15 https://www.cloudflare.com/cdn-cgi/trace
    echo "== google =="; wget -qS -O /dev/null -T 15 https://www.google.com/generate_204 2>&1 | head -1
  '
```

另外取一次不走 Mesh 的对照结果（NAS 宿主机直接出网）：

```sh
curl -s -m 15 https://www.cloudflare.com/cdn-cgi/trace | grep -E '^(ip|loc)='
```

**通过条件**
- 测试容器的 trace 中 `ip=` 与对照结果不同，且 `loc=` 不是 `CN`。
- google 请求返回 `HTTP/1.1 204` 或 `HTTP/2 204`。

**失败处理**
- 超时、无输出 → 多半是第 8 步的 Routes 或 Split Tunnels 未生效；报告并请用户核对。
- `ip=` 与对照相同 → 流量没有进隧道，Split Tunnels 仍是 Include 模式或未生效。
- `alpine` 拉取失败 → 同第 7 步的镜像加速问题。

## 10. 交给用户的收尾步骤（AI 不执行，只在报告中列出）

1. **先单机测试**：在一台电脑上手动设置 IP `192.168.50.20`、掩码 `255.255.255.0`、网关 `192.168.50.250`、DNS `1.1.1.1`，访问 https://www.cloudflare.com/cdn-cgi/trace 确认 `loc` 不是 CN。
2. **全家启用**：华硕后台 → 内部网络 LAN → DHCP 服务器 → 默认网关填 `192.168.50.250`，DNS 服务器填 `1.1.1.1`；设备重新连接 WiFi 后生效。
3. **回退**：把上一步的默认网关和 DNS 清空即可恢复。NAS 关机或容器停止时全家会断网，请知悉。
4. 已安装 Cloudflare One 客户端的手机/电脑，在家时建议关闭客户端，避免双重隧道。

## 11. 完成后的报告格式

```
结果：成功 / 失败（停在第 N 步）
环境：DSM 版本、CPU 架构、核数、内存、PARENT_IF、LAN 网段
tun：是否可用，持久化方式
macvlan：网络名、parent、MESH_IP
容器：warp-cli status 输出
端到端测试：Mesh 出口 ip/loc，对照 ip/loc，google 204 是否成功
警告：（资源不足、nftables 疑问、重启后需验证 tun 等）
需要用户做的事：（第 8 节 / 第 10 节中尚未完成的项）
错误详情：（失败时附关键日志，令牌打码）
```

## 12. 卸载（仅在用户要求时执行）

```sh
cd /volume1/docker/cloudflare-mesh && sudo $COMPOSE down
sudo docker network rm mesh_lan
sudo rm -f /usr/local/etc/rc.d/S99tun-for-mesh.sh
# data/ 与 .env 保留；用户明确要求时才删除：
# sudo rm -rf /volume1/docker/cloudflare-mesh
```

卸载前提醒用户：如果路由器 DHCP 的默认网关已指向 `192.168.50.250`，必须先在路由器上改回，否则全家断网。
