# master

自用服务器脚本杂项。

## 文件说明

| 文件 | 用途 |
|---|---|
| `LinuxInit.sh` | Linux 初始化：装常用工具、journald 日志限制、NTP、limits、SSH root 登录、时区等 |
| `az.sh` | Azure：批量把订阅下 VM 的 Standard SKU 公网 IP 换成 Basic 动态 IP |
| `dnat.sh` | 动态 DNAT 管理（图形化菜单版，MASQUERADE + 出网口自动选择），含删除所有转发规则 |
| `natcfg.sh` | iptables NAT 转发配置（源自 arloor 的 iptablesUtils） |
| `ss2022.sh` | shadowsocks-rust 一键安装/卸载，仅 SS2022 |
| `socks.sh` | SOCKS5 安装，端口 33322 |
| `ss5.sh` | 与 `socks.sh` 同一脚本，端口 80 |
| `ss5-uninstll.sh` | 卸载上面 SOCKS5/Xray 相关服务与文件（文件名拼写如此，保留原样以免链接失效） |

## 用法

下载后以 root 运行，例如：

```bash
curl -fsSL https://raw.githubusercontent.com/luiaye/master/main/ss2022.sh -o ss2022.sh
sudo bash ss2022.sh
```

自用脚本，无保证，运行前先看一遍内容，尤其改防火墙和 SSH 的几个。
