# 从零开始：买服务器到装好客户端

整个流程大约 20 到 30 分钟。

- **第 1 到 3 步：** 服务器的主人自己做，因为涉及账号和付款。
- **第 4 到 6 步：** 可以由帮忙的人远程完成。

---

## 第 1 步：注册 DigitalOcean 账号（主人操作）

1. 打开 https://www.digitalocean.com ，点 **Sign up**，用邮箱注册。
2. 绑定付款方式：信用卡（Visa 或 Mastercard）或者 PayPal。新账号可能会先预扣一小笔钱做验证，之后会退回。
3. 如果有推荐链接，可以用推荐链接注册，新用户一般能领到一笔试用额度。

## 第 2 步：创建服务器（Droplet）

在后台点右上角 **Create → Droplets**，按下面选：

| 选项 | 选什么 |
|---|---|
| Region（地区） | **San Francisco（SFO3）**。想要延迟低一点可以选 Singapore，但出口 IP 就不是美国的了 |
| Image（系统） | **Ubuntu 24.04 (LTS) x64** |
| Size（规格） | **Basic → Regular → $6/mo**（1 GB 内存、25 GB 硬盘、每月 1000 GB 流量） |
| Authentication（登录方式） | 选 **Password**，设一个强密码，自己保存好。之后都通过网页终端操作，不需要 SSH 客户端 |
| Hostname（名字） | 随便填，比如 `my-vps` |

点 **Create Droplet**，大约 1 分钟后就能看到它的公网 IP。

> 想要晚高峰更快，可以换成提供 CN2 GIA、9929 或 CMI 线路的厂商（洛杉矶机房，每月大约 7 到 20 美元）。后面的步骤完全一样，只是买服务器的网站不同。
>
> 如果厂商后台有**云防火墙**（比如 DigitalOcean 的 Cloud Firewall），要么不启用，要么放行安装时用到的 UDP 端口。

## 第 3 步：给帮忙的人访问权限（二选一）

- **邀请对方进团队（推荐）：** 在后台 **Settings → Team → Invite Members** 里填对方的邮箱。对方接受邀请后，就能直接打开这台服务器的网页终端。整个过程不用把账号密码交给对方，装完之后可以把对方从团队里移除。
- **远程控制你的电脑：** 用向日葵或 ToDesk 让对方连上你的电脑，在你的浏览器里操作。系统密码和账号密码都由你自己输入。

## 第 4 步：安装（在服务器的网页终端里操作）

1. 打开这台服务器，点 **Console**（网页终端）。
2. 安装 vps-kit：在 GitHub 上打开 `vps-kit.sh`，点 **Raw**，全选复制，然后在终端里运行：
   ```bash
   nano /usr/local/bin/vps-kit
   ```
   粘贴后按 **Ctrl+O** 保存，按回车确认文件名，再按 **Ctrl+X** 退出。
3. 运行：
   ```bash
   chmod +x /usr/local/bin/vps-kit && vps-kit install
   ```
4. 等 3 到 5 分钟。看到「安装完成」，并且 Hysteria2 和 AmneziaWG 都显示 `active`，就装好了。
5. 如果提示需要重启，运行 `reboot`，过一分钟服务会自动恢复。

> 如果仓库是公开的，第 2、3 步可以合成一行：
> `curl -fsSL https://raw.githubusercontent.com/AllenLi666/vps-kit/main/vps-kit.sh -o /usr/local/bin/vps-kit && chmod +x /usr/local/bin/vps-kit && vps-kit install`

## 第 5 步：给每台设备生成配置

先把浏览器窗口拉宽，二维码才能显示完整。每台设备运行一次，名字不能重复：

```bash
vps-kit add-client pc
vps-kit add-client phone
```

每运行一次，会显示三个二维码：
- **A：** 临时订阅链接，15 分钟内有效，给 FlClash 和 Clash Mi 用。
- **B：** Hysteria2 节点，给 Shadowrocket 和 Hiddify 用。
- **C：** AmneziaWG 备用配置，给 AmneziaWG App 用。

导入完成后按回车清屏。

## 第 6 步：安装客户端

- **电脑：** 安装 FlClash，依次点「配置 → 添加配置 → 链接」，粘贴二维码 A 对应的订阅链接。然后出站模式选「规则」，打开「虚拟网卡」，点启动。
- **iPhone：** 用 Clash Mi 扫二维码 A；如果有 Shadowrocket，扫二维码 B。
- **安卓：** 用 FlClash 扫二维码 A。
- **测试：** 打开 https://ifconfig.me ，显示的应该是这台服务器的 IP。

各个客户端的详细步骤见 [client-guide.md](client-guide.md)。

## 第 7 步：注意事项

- **同一时间只开一个代理软件**，关的时候要从菜单栏点「退出」，只点「断开」不够。两个同时开是最常见的问题，会导致变慢、绕道，甚至断网。
- **二维码和订阅链接里有密钥，不要截图外传。** 设备丢了，就在服务器上运行 `vps-kit remove-client <名字>`，把这台设备吊销。
- **费用：** 每月固定 6 美元，关机也照样收费。不想用了，要在后台 **Destroy** 才会停止计费。可以在 **Billing → Spend alerts** 里设一个花费提醒。
- **系统更新：** 服务器开启了自动安全更新。看到 `System restart required` 时，方便的时候运行 `reboot` 就行。
- **遇到问题：** 先在服务器上运行 `vps-kit status`，再对照 [troubleshooting.md](troubleshooting.md) 排查。
