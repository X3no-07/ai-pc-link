# 安全检查清单

先说清一件事：原版 Windows-MCP 和 cua 的服务本身没有密码，谁能连上端口，谁就能动鼠标、键盘和命令。这套做法在原版外面多加了一层 token 鉴权——常驻助手启动时会生成一个 token，存在本机 `private\credentials.json` 里，服务没有它起不来（`mcp_server.py` 里没 token 直接报错退出），而且服务只绑 `127.0.0.1:8765`，对外只经过常驻助手的代理口（8766），代理口再按 IP 白名单放行。网络层和 token 层是两道锁，缺一道都不行。这张清单就是安全模型，每一项都要真的跑过命令才算验过，不能凭感觉打勾。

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
- 主操控通道带 token 鉴权（2026-12-02 01:30 实查）：`mcp_server.py` 从环境变量 `WINDOWS_MCP_AUTH_KEY` 取 token，`auth_key=token` 传给 FastMCP，没 token 服务起不来；`http_host_origin_protection` 开着，`allowed_origins` 为空。Windows-MCP 0.8.8 / fastmcp 3.4.11，版本被适配器锁死，升级前要先改适配器。
- 截图上限已修（2026-12-02 01:30 实测）：`scripts/winremote_snapshot.py` 把宽默认压到 1920、质量 75，实测 265ms、JPEG 180,076 字节，稳稳在 MCP 客户端单条 1MB 上限之下；`AnnotatedSnapshot` 实测 235ms、196,978 字节，能返回带坐标的元素列表（当时空闲桌面只认出 1 个元素——认出多少取决于屏幕上有什么，不代表工具坏了）。
- 整条链路的一键安装脚本 `scripts/install-full.ps1`（Tailscale + SSH + Windows-MCP + 自启 + 防火墙 + winremote）已写好，但**没在干净电脑上从头跑通过**，先当半成品用：先跑 `-WhatIf`，再分段跑。
- MCP 卡住又修好（2026-12-02 01:45–02:00 实查实修）：`USER_CONTROL` 卡住时 `ControlStatus` 报 `state=user`、`wait_seconds` 在 8–10 秒来回跳，意思是还有输入事件在进来，保护 10 秒内不放行；后来它自己放开了（`state=ready`）。修的过程中发现两个真问题：①整屏 PNG 在 2560×1600 的屏上超 1MB 上限，`runner.py` 里加了 `WINDOWS_MCP_SCREENSHOT_SCALE=0.3`，整屏缩到 768×480、约 674KB，实测 766ms 能传回来；②改完配置不能直接在 SSH 里重启 runner——SSH 的命令跑在会话 0，MCP 启动时报 `No active interactive desktop`，必须用计划任务 `schtasks /Run /TN MuseDesktopRunnerWatch` 在用户登录会话里拉起来。另：当时电脑上两个 `runner.py` 进程（一个是另一个的父进程、CPU 0、占 1MB）已随这次重启清掉。

## 平时

- Windows 大更新之后重跑一遍反向测试：防火墙规则偶尔会被重置。
- 尾网里加了新设备也重跑一遍：新设备就是新的潜在操控者。
