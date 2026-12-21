# nas-cloudflare-mesh

在群晖 DSM 上用 Docker 部署 Cloudflare Mesh 节点（原 WARP Connector），让家庭局域网设备把它当作网关，经 Cloudflare Zero Trust 出网。

## 文件

| 文件 | 说明 |
|---|---|
| [`DEPLOY_CLOUDFLARE_MESH_DSM.md`](DEPLOY_CLOUDFLARE_MESH_DSM.md) | 完整部署说明，可直接交给 NAS 上的 AI 助手逐步执行 |
| `compose.yaml` | 容器定义（macvlan，局域网 IP `192.168.50.250`） |
| `S99tun-for-mesh.sh` | DSM 开机加载 tun 模块的脚本 |
| `.env.example` | 节点令牌模板，复制为 `.env` 后填写（`.env` 不会被提交） |

## 在 NAS 上拉取

```sh
sudo mkdir -p /volume1/docker
cd /volume1/docker
sudo git clone https://github.com/yangz04061/nas-cloudflare-mesh.git cloudflare-mesh
```

没有 git 时：

```sh
sudo mkdir -p /volume1/docker/cloudflare-mesh && cd /volume1/docker/cloudflare-mesh
for f in DEPLOY_CLOUDFLARE_MESH_DSM.md compose.yaml S99tun-for-mesh.sh .env.example; do
  sudo curl -fsSLO "https://raw.githubusercontent.com/yangz04061/nas-cloudflare-mesh/main/$f"
done
```

然后按 `DEPLOY_CLOUDFLARE_MESH_DSM.md` 执行。

## 注意

- 节点令牌只放在 NAS 本地的 `.env` 中，不要提交到仓库。
- 默认参数按华硕路由器默认网段 `192.168.50.0/24` 编写，其他网段需要修改 `compose.yaml` 和部署说明中的 IP。
