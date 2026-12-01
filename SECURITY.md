# 安全检查清单

桌面操控服务本身没有密码：谁能连上端口，谁就能动鼠标、键盘和命令。所以安全不在服务里，在网络层。这张清单就是安全模型，每一项都要真的跑过命令才算验过，不能凭感觉打勾。

## 装之前

- 知道尾网里都有谁：`tailscale status` 列出来的每一台设备、每一个人，都能摸到操控端口。有不该摸到的，先在 Tailscale 后台用 ACL 或移出设备解决，装完再补就晚了。
- 开设备审批：没开的话，谁拿到一个认证密钥就能悄悄加一台设备进尾网，也就进了操控端口的范围。
- 确认要被操控的是当前登录的那个用户：服务驱动的是这个用户的桌面会话。

## 装之后：验，别猜

- 防火墙规则真的存在、范围真的对：
  `netsh advfirewall firewall show rule name="CUA-Server-Tailscale-Only" | findstr /C:"RemoteIP"` 必须显示 `100.64.0.0/10`（或你自己定的网段），不能是 `Any`。
- **反向测试（最重要的一项）：** 拿一台网段外的机器（比如手机开流量、或关掉 Tailscale 的局域网设备），`curl --max-time 5 http://<Windows 局域网 IP>:8765/status` 必须超时或被拒绝。如果它回了东西，防火墙就没生效，桌面正对着局域网敞开，先修好再继续。
- 正向测试：网段内 `curl http://<Tailscale IP>:8765/status` 要返回正常 JSON。
- `netstat -ano | findstr :8765` 只能看到一个监听者，而且得是操控服务自己的进程，不是一个恰好占了端口的别的程序。
- SSH 只认密钥：`ssh -F <配置> <目标> "echo ok"` 在 `BatchMode yes` 下能通，才算密钥路径真的通了。顺便查 `C:\ProgramData\ssh\sshd_config` 里 `PasswordAuthentication` 是开是关：开着在可信尾网里可以接受，不知道它的状态不可以。
- 服务以登录用户身份跑，不要以 SYSTEM 跑；桌面上没有黑框；启动脚本里不放令牌、密码。

## 实测记录（2026-12-02，一台真实电脑，逐项跑过命令）

- 防火墙规则“只放行一个远端地址”真实存在：`Enabled True`、`Inbound`、`Allow`。
- 反向测试全过：局域网 IP 的 8765、8091 都拒绝连接；Tailscale IP 的 8765、8091 也拒绝连接；Tailscale IP 的 8766 能通——那是白名单里唯一放行的操控代理端口，本来就该通。
- SSH 只认密钥：`sshd_config` 里 `PasswordAuthentication no`，密钥文件权限只给了 SYSTEM 和 Administrators。
- winremote 的密钥文件（`auth_key.txt`、`winremote.toml`）权限是 SYSTEM + Administrators + 当前用户只读；密钥从没上过命令行，进程列表里查不到。
- 常驻助手的开机启动有两道：Startup 文件夹的 VBS 立即启动，和一个登录后延迟 1 分钟启动的计划任务（电池限制已关），后者是抄 cua 的做法。

## 平时

- Windows 大更新之后重跑一遍反向测试：防火墙规则偶尔会被重置。
- 尾网里加了新设备也重跑一遍：新设备就是新的潜在操控者。
