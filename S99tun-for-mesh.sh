#!/bin/sh
# 开机加载 tun 模块，供 cloudflare-mesh 容器使用
# 安装: sudo cp S99tun-for-mesh.sh /usr/local/etc/rc.d/ && sudo chmod 755 /usr/local/etc/rc.d/S99tun-for-mesh.sh
case "$1" in
  start|"")
    [ -c /dev/net/tun ] || { mkdir -p /dev/net; insmod /lib/modules/tun.ko; }
    ;;
esac
exit 0
