# vps-kit

在一台全新的 Ubuntu VPS 上，一条命令部署个人代理：

- **Hysteria2**：主力协议，专门对付丢包严重的跨境线路。晚高峰实测从约 1 Mbps 提到约 40 Mbps。
- **AmneziaWG**：备用协议，带流量伪装的 WireGuard。标准 WireGuard 的回包被运营商拦截时，用它可以连上。

此外：
- 每台设备都有**独立账号**，可以单独吊销。
- 导入方式是二维码或 15 分钟后自动失效的临时订阅链接，**不用手动编辑配置文件**。
- 客户端配置默认：国内网站直连，其他走代理，DNS 不泄露。
- 仓库里**没有任何密钥或密码**，所有凭据都在服务器本地随机生成。

> ⚠️ 只给自己和熟人用。在国内，收费提供，或者提供给不认识的人使用，属于未经许可经营网络接入服务，有人因此被追究过法律责任。建议让每个人用自己的 VPS 账号付费。

---

> 第一次搭？从零开始的完整步骤（注册、购买、安装、装客户端）见 **[docs/new-server-guide.md](docs/new-server-guide.md)**。打印或转发可用 **[PDF 版](docs/VPS搭建流程.pdf)**。

## 1. 准备一台 VPS

| 选择 | 价格（每月） | 说明 |
|---|---|---|
| DigitalOcean / Vultr 普通机型 | 约 $5–6 | 便宜；普通国际线路，配合 Hysteria2 也够用 |
| 带 CN2 GIA / 9929 / CMI 线路的美西 VPS | 约 $7–20 | 晚高峰更稳、延迟更低 |

- 系统选 **Ubuntu 24.04**，最低配置（1 核、1 GB 内存）就够。
- 如果厂商后台有**云防火墙**（比如 DigitalOcean 的 Cloud Firewall），需要放行脚本用到的 UDP 端口，或者干脆不启用云防火墙，由脚本配置服务器自带的 ufw。

## 2. 安装（服务器上，root）

打开 VPS 的网页终端（DigitalOcean 的位置是 Droplet → Console），粘贴：

```bash
curl -fsSL https://raw.githubusercontent.com/AllenLi666/vps-kit/main/vps-kit.sh -o /usr/local/bin/vps-kit \
  && chmod +x /usr/local/bin/vps-kit && vps-kit install
```

> 如果仓库是**私有**的，上面这个链接下载不了。可以选一种办法：
> - 在 GitHub 网页上打开 `vps-kit.sh`，点 **Raw**，全选复制。在服务器上运行 `nano /usr/local/bin/vps-kit`，粘贴后保存，再运行 `chmod +x /usr/local/bin/vps-kit && vps-kit install`。
> - 或者生成一个只读的 GitHub Token，用 `curl -H "Authorization: token <TOKEN>" ...` 下载。

安装大约需要 3–5 分钟。脚本会依次：
1. 安装基础软件，开启 IP 转发和系统自动安全更新。
2. 配置防火墙。**先放行 SSH**，再放行代理端口，避免把自己锁在外面。
3. 安装 Hysteria2，默认端口 UDP 8443，使用自签证书，伪装成 bing.com。
4. 安装 AmneziaWG，使用随机端口，**每台服务器随机生成一组伪装参数**，并设置 MTU 1280 和 MSS 钳制。

可选参数：

```bash
vps-kit install --hy2-port 8443 --awg-port 35281 --down 50 --up 10   # 自定义端口和速度
vps-kit install --no-awg                                             # 只装 Hysteria2
```

`--down` 和 `--up` 是客户端向 Hysteria2 声明的带宽（Mbps）。建议设成**接近本地宽带实际速度**：设得太高，反而更容易被运营商限速。

## 3. 添加设备

每台电脑或手机分别运行一次，名字不能重复：

```bash
vps-kit add-client mac
vps-kit add-client iphone
vps-kit add-client friend-pc
```

运行后会显示二维码（**先把浏览器窗口拉宽**，二维码才能显示完整）：

| 编号 | 用于哪些 App | 内容 |
|---|---|---|
| **A** | FlClash（Mac / Windows / 安卓）、Clash Mi（iPhone）、Stash | 临时订阅链接，**15 分钟内有效**。里面同时包含 hy2 和 awg 两个节点，带分流规则和 DNS 防泄露 |
| **B** | Shadowrocket、Hiddify | Hysteria2 节点链接 |
| **C** | AmneziaWG App | AmneziaWG 备用配置 |

导入完成后按回车清屏。**服务器上不保留设备的私钥。**

客户端详细操作见 [docs/client-guide.md](docs/client-guide.md)。帮朋友装的时候，可以直接把这份说明发给他。

## 4. 日常管理

```bash
vps-kit status                 # 服务状态、端口、各设备最近握手、最近连接来源
vps-kit list                   # 设备列表
vps-kit remove-client iphone   # 吊销设备（手机丢了，或者不再给某人用）
vps-kit uninstall              # 停用（保留配置）
vps-kit uninstall --purge      # 停用并删除所有配置
```

## 5. 帮别人远程安装

- **服务器那一侧：** 让朋友在 DigitalOcean 的 **Settings → Team** 里邀请你，或者把你的 SSH 公钥加进他的服务器。这样他不用把账号密码给你。装完之后，他可以把你从团队里移除。
- **电脑客户端：** 用向日葵、ToDesk，或者 macOS 自带的屏幕共享，远程安装 FlClash，再导入二维码 A 对应的订阅链接。系统密码和 Apple ID 让朋友**自己输入**。
- **手机：** 把二维码显示在他的电脑屏幕上，让他用手机扫码。
- **装完后：** 断开远程连接，提醒他刷新远程工具的临时密码。

## 6. 出问题了？

见 [docs/troubleshooting.md](docs/troubleshooting.md)。最常见的原因是**同时开了两个代理软件**。

## 文件

```
vps-kit.sh                 # 服务器脚本（install / add-client / remove-client / list / status / uninstall）
docs/new-server-guide.md   # 从零开始：买服务器 → 安装 → 装客户端
docs/VPS搭建流程.pdf       # 完整流程的 PDF 版（可直接发给朋友）；同名 .html 为源文件
docs/client-guide.md       # 客户端使用说明（给最终使用者）
docs/troubleshooting.md    # 故障排查
```

服务器上的文件位置：
- `/etc/vps-kit/`：状态和设备列表，不含设备私钥。
- `/etc/hysteria/`：Hysteria2 配置。
- `/etc/amnezia/amneziawg/`：AmneziaWG 配置。
