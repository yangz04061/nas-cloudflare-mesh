# nas-cloudflare-mesh

在群晖 DS225+ 的 Virtual Machine Manager 中运行一台 Ubuntu Server 24.04 虚拟机，安装 Cloudflare Mesh 节点（原 WARP Connector），让家庭局域网设备把它当作网关，经 Cloudflare Zero Trust 出网。

## 文件

| 文件 | 说明 |
|---|---|
| [`DEPLOY_CLOUDFLARE_MESH_DSM.md`](DEPLOY_CLOUDFLARE_MESH_DSM.md) | 完整部署说明：A 部分用户在 DSM 中操作，B 部分交给 AI 助手在虚拟机中执行，C 部分用户收尾 |

直接把这个链接发给执行部署的 AI：

```
https://raw.githubusercontent.com/yangz04061/nas-cloudflare-mesh/main/DEPLOY_CLOUDFLARE_MESH_DSM.md
```

## 为什么不用 Docker

Mesh 客户端依赖内核的 nf_tables。群晖 DSM 内核没有编译 nf_tables，Docker 容器共用宿主机内核，所以 `cloudflare/mesh` 容器在 DSM 上无法运行。早期的 Docker 版本见提交历史。

## 注意

- 节点令牌只在虚拟机上使用，不要提交到仓库。
- 默认参数按华硕路由器默认网段 `192.168.50.0/24` 编写，其他网段需要修改部署说明中的 IP。
- 群晖本身要设为固定 IP、网关指向路由器，否则改了路由器 DHCP 网关后会影响远程访问 NAS。
