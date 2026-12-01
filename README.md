# ai-pc-link

远程 AI 连接电脑，基于 Tailscale + SSH + Windows-MCP。

一键安装、开机延迟启动、三阶段安全检查、网段外反向测试；密码鉴权、JPEG 截图。

这是一套让远处的 AI 助手连上你自己的 Windows 电脑、在上面干活的办法：AI 不在你电脑上跑，它从别处连进来，截图、点鼠标、打字、跑命令、跑定时任务都行。

## 怎么连上的

一共四层：

- **Tailscale**：在电脑和 AI 之间拉一条专网，电脑有个专网地址，公网扫不到，数据走加密通道。
- **SSH**：AI 靠密钥登录电脑，只认密钥，不认密码。
- **Windows-MCP**：电脑上跑的桌面操控服务，给 AI 提供截图、点鼠标、打字这些操作。
- **常驻助手 + 计划任务**：电脑上常驻一个助手接任务；定时任务用 `pythonw.exe` 直接启动脚本。

亮点就两个：**隐藏自启**——开机自动起，不用手动点，也不在桌面留窗口；**安全检查清单**——端口、防火墙、密钥这些，照着清单逐项验，验不过就别往下走。

这个仓库就是这套做法里定时任务那一块的通用版：先审计、再备份、再改、能回滚。它是从一台真实电脑（2026-10-23，33 个计划任务）上跑通过的改造提炼出来的，个人路径、用户名、IP、密钥、聊天记录全部去掉，只留通用做法。

顺带说一句，跟助手任务无关：Codex 桌面版开着时，它内部的 MCP 服务会反复经 `launch_*.cmd` 拉起。这个仓库修不了 Codex 自己的启动方式，只能在审计脚本里把它报出来。

## 改法（核心就三条）

1. **`python.exe` 直接起的任务：只换解释器，不动参数。**
   `python.exe xxx.py ...` → `pythonw.exe xxx.py ...`

2. **`.cmd` 包装的任务：拆掉包装，直接起里面的 `.py`。**
   原来 `.cmd` 里是 `python xxx.py ...`，就改成 `pythonw.exe xxx.py ...`。不要只把 `.cmd` 换成 `pythonw.exe xxx.cmd`，那没用。

3. **原来 `.cmd` 里带日志重定向（`>> log.txt`）的任务：走 `run_with_log.py`。**
   `pythonw.exe run_with_log.py <日志路径> <脚本.py> [参数...]`
   它用 `CREATE_NO_WINDOW` 起子进程，把输出写进日志，日志功能不丢，窗口也不出。

顺带修一个容易踩的坑：计划任务默认带「仅交流电时启动」，笔记本用电池时任务只触发、不执行。改造脚本会顺手把 `DisallowStartIfOnBatteries` 和 `StopIfGoingOnBatteries` 都关掉。

## 重要提醒：pythonw 不是万能的

`pythonw.exe` 没有标准输出。**不要用它起需要一直打日志的常驻 HTTP / MCP 服务**（比如 uvicorn 起的服务），那种服务起起来会悄悄死掉，还不留日志、退出码还是 0。

- 短任务、定时任务：用 `pythonw.exe`，就是这个仓库的做法。
- 常驻服务：用 `wscript.exe + .vbs` 链（`Shell.Run ..., 0, False`），参考 cua-windows-desktop-control 的做法：任务登录后延迟 1 分钟再起，等桌面和网络就绪；服务本身用 `python.exe`，窗口由 VBS 藏起来，日志正常留。

## 怎么用

```powershell
# 1. 先审计，只看不动手：列出所有用 .cmd / python.exe 启动的任务
.\scripts\audit-black-windows.ps1 -TaskPrefix "MyAgent"

# 2. 备份 + 改造（先填好 tasks.csv 里 .cmd 任务对应的 .py）
.\scripts\convert-to-windowless.ps1 -TaskPrefix "MyAgent" -HelperDir "C:\path\to\your\helper" -MappingCsv ".\tasks.example.csv"

# 3. 新建任务时直接用无窗口模板（XML 导入，电池限制已关）
.\scripts\new-hidden-task.ps1 -TaskName "MyAgent" -Script "C:\path\to\agent_loop.py"
```

改造前：脚本会把每个任务的原始定义导出成 XML，存在 `backup_windowless_<日期>\` 里。改坏了就用任务计划程序导入回去，或者用 `schtasks /create /xml` 恢复。

`tasks.example.csv` 的格式：`TaskName,Script,Arguments`，只给那些原来是 `.cmd` 的任务填；`python.exe` 直起的任务脚本会自动换解释器，不用填。

## 一键安装整条链路

不想一步步搭，用 `install-full.ps1`，一次装完 Tailscale + SSH + Windows-MCP + 常驻助手 + 防火墙 + winremote：

```powershell
.\scripts\install-full.ps1 -SSHPublicKey "ssh-ed25519 AAAAC3... ai-node" -MuseTailscaleIP "100.74.x.x"
```

不传 `-MuseTailscaleIP` 也能装，只是防火墙那步会跳过、装完自己补。没传 `-TailscaleAuthKey` 的话，装完自己跑 `tailscale up` 手动登录。MCP 的 token 没传就现场生成，只存在本机 `desktop-control\private\credentials.json` 里，屏幕上不显示。

诚实说明：**这个脚本没在干净电脑上从头跑通过**。它是从一台真实电脑的配置提炼出来的，先跑 `-WhatIf` 看一遍它要动什么，再分段跑，跑通了再当一键安装用。

## 安全检查（抄自 cua-windows-desktop-control 的清单，照着验）

原版 Windows-MCP 和 cua 的服务本身没有密码，谁能连上端口，谁就能动鼠标键盘。这套做法在外面多加了一层 token 鉴权：常驻助手启动时生成 token 存在本机，服务没它起不来，而且只绑 `127.0.0.1`，对外只走常驻助手按 IP 白名单放行的代理口。所以：

- 8765 这类操控端口只绑 `127.0.0.1`，或者防火墙只放行 Tailscale 网段 `100.64.0.0/10`，不要放 `Any`。
- SSH 只认密钥，`PasswordAuthentication` 是开是关要自己查清楚，不能不知道。
- 验两遍：网段内 `curl http://<Tailscale-IP>:8765/status` 要通；网段外（比如手机开流量）`curl http://<局域网-IP>:8765/status` 必须超时/拒绝，通了就是防火墙没生效，先修好再继续。
- 令牌、密钥、Tailscale IP、用户名、电脑路径一律不进这个仓库。只放 `config.example.*`，不放真实配置。

## 可选：winremote-mcp（带密码鉴权、JPEG 截图）

原版 Windows-MCP 截图是 PNG；想要更小的截图，可以再装一个 winremote-mcp（0.4.24），它和 Windows-MCP 各占一个端口、互不干扰：

```
.\scripts\install-winremote-mcp.ps1 -InstallDir "D:\winremote"
```

装完是这样：venv 里 0.4.24，计划任务 `MuseWinremoteServer`（登录后延迟 1 分钟启动，电池限制已关），服务只绑 `127.0.0.1:8091`（8090 常被别的程序占），密钥只存在本机 `winremote.toml` 里，启动命令上看不到密钥。

实测（2026-12-02，一台真实电脑，MCP 客户端经 streamable-http 连本机）：
- 初始化约 15ms；`Snapshot` 全屏降到 1920 宽、质量 75 约 200ms，传回来约 240KB；原分辨率、质量 60 约 110–190ms，约 300–490KB。比 Windows-MCP 的 PNG 截图小一个量级。
- 截图上限已经修了：原分辨率、质量 75 的全屏图超过 MCP 客户端单条 SSE 事件 1MB 的上限，客户端收不到、直接报错。现在用 `scripts/winremote_snapshot.py`，宽默认压到 1920、质量 75，实测 265ms、JPEG 180,076 字节，稳稳在上限之下。以后截图走这个脚本，别直接调默认参数的 `Snapshot`。
- 密钥别放命令行：`--auth-key` 会明文出现在进程列表里，改走 `--config winremote.toml`；密钥文件权限只给 SYSTEM + Administrators 不够，非提权的进程读不到自己的密钥文件，要把当前用户也加上只读。

## 两个服务怎么分工

- **Windows-MCP**：能读界面元素树（按名字找按钮、读窗口结构），截图是 PNG。缺点是它有个 `USER_CONTROL` 保护：真人动过鼠标键盘之后，代理操作会被挡住，得等它自己放行。截图默认是全分辨率 PNG，2560×1600 的屏一张就超 MCP 客户端单条 SSE 事件 1MB 的上限，所以 `runner.py` 里给它加了 `WINDOWS_MCP_SCREENSHOT_SCALE=0.3`：整屏截图缩到 768×480、约 674KB，实测能正常传回来，点坐标时按图里给的倍数（3.333）换算；要看清小字就截局部区域。
- **别从 SSH 里直接启动 runner.py**：SSH 连过去的命令跑在会话 0（服务会话），不在用户桌面上，MCP 服务启动时会报 `No active interactive desktop`、起不来。想重启整条链，杀掉旧进程后用计划任务 `schtasks /Run /TN MuseDesktopRunnerWatch` 拉起来，任务是在用户登录会话里跑的。
- **winremote-mcp**：只有截图 + OCR + 坐标点击，没有元素树。想点某个东西，用 `AnnotatedSnapshot`（实测 235ms、约 197KB）拿一张带编号框的图和坐标，再按坐标点。它不受 `USER_CONTROL` 影响，Windows-MCP 卡住的时候它照样能用。
- 一句话：要按名字找东西用 Windows-MCP，要快、要稳、要绕开卡住的保护用 winremote。

## 这个仓库里有什么

```
README.md
SECURITY.md                  # 安全检查清单（逐项带验证命令）
LICENSE                      # MIT
.gitignore
scripts/
  audit-black-windows.ps1    # 审计：哪些任务是用 .cmd / python.exe 启动的
  convert-to-windowless.ps1  # 备份 + 改造
  run_with_log.py            # 无窗口起脚本并写日志
  new-hidden-task.ps1        # 新建无窗口任务
  install-winremote-mcp.ps1  # 可选：装 winremote-mcp（密码鉴权、JPEG 截图）
  run_winremote.py           # winremote 服务的无窗口启动器（密钥走配置文件）
  rotate-winremote-key.py    # 轮换 winremote 密钥并收紧文件权限
  winremote_snapshot.py      # 安全截图：宽压到 1920、质量 75，绕开 1MB 上限
  winremote_annotated.py     # 测 AnnotatedSnapshot：带编号框的图 + 元素坐标
  install-full.ps1           # 一键装整条链路（没在干净电脑上跑通过，先当半成品）
tasks.example.csv            # .cmd 任务的映射表示例
templates/
  task-template.xml          # 新建任务的 XML 模板（占位符版）
  winremote-task-template.xml  # winremote 服务的开机延迟启动任务模板
```

## 推送到 GitHub 之前，先做这三步

1. `git init` 后先跑一遍脱敏检查：搜一遍仓库里有没有真实用户名、真实 IP、真实路径、密钥、令牌、聊天记录、截图。
2. 先推成 **Private**，自己从干净电脑上按 README 从头装一遍，确认能用。
3. 确认没问题再改成 **Public**。公开之后历史记录也会公开，所以第一步要在第一次提交之前做，不要先公开再清理。
