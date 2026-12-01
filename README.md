# ai-pc-link

远程 AI 连接电脑：计划任务用 `pythonw.exe` 直接启动脚本。

一句话：**这是一套让远处的 AI 助手连上你自己的 Windows 电脑、在上面干活的办法**——AI 不在你电脑上跑，它从别处连进来，截图、点鼠标、打字、跑命令、跑定时任务都行。

原理：计划任务用 `.cmd` 或 `python.exe` 启动时，Windows 会给它分配一个控制台窗口；改成 `pythonw.exe` 直接启动脚本，就不走控制台了。

这个仓库就是把上面这句话做成一套能直接用的东西：先审计、再备份、再改、能回滚。它是从一台真实电脑（2026-10-23，33 个计划任务）上跑通过的改造提炼出来的，个人路径、用户名、IP、密钥、聊天记录全部去掉，只留通用做法。

## 黑框到底是怎么来的

- 计划任务默认在「你登录的桌面会话」里跑。
- 任务动作是 `.cmd` / `python.exe` 时，Windows 会给它开一个控制台窗口，哪怕只跑几秒，桌面上也会闪一下。
- 常驻助手那种「跑完等几秒再跑」的死循环任务，黑框会一直挂着、反复闪。
- 不是病毒，不是硬件问题，就是启动方式选错了。

还有第二个源头，跟助手任务无关：Codex 桌面版开着时，它内部的 MCP 服务会反复经 `launch_*.cmd` 拉起，也会闪。这个仓库修不了 Codex 自己的启动方式，只能在审计脚本里把它报出来，让你知道闪的是谁。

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
# 1. 先审计，只看不动手：列出所有会闪黑框的任务
.\scripts\audit-black-windows.ps1 -TaskPrefix "MyAgent"

# 2. 备份 + 改造（先填好 tasks.csv 里 .cmd 任务对应的 .py）
.\scripts\convert-to-windowless.ps1 -TaskPrefix "MyAgent" -HelperDir "C:\path\to\your\helper" -MappingCsv ".\tasks.example.csv"

# 3. 新建任务时直接用无窗口模板（XML 导入，电池限制已关）
.\scripts\new-hidden-task.ps1 -TaskName "MyAgent" -Script "C:\path\to\agent_loop.py"
```

改造前：脚本会把每个任务的原始定义导出成 XML，存在 `backup_windowless_<日期>\` 里。改坏了就用任务计划程序导入回去，或者用 `schtasks /create /xml` 恢复。

`tasks.example.csv` 的格式：`TaskName,Script,Arguments`，只给那些原来是 `.cmd` 的任务填；`python.exe` 直起的任务脚本会自动换解释器，不用填。

## 安全检查（抄自 cua-windows-desktop-control 的清单，照着验）

桌面操控服务本身没有密码，谁能连上端口，谁就能动鼠标键盘。所以：

- 8765 这类操控端口只绑 `127.0.0.1`，或者防火墙只放行 Tailscale 网段 `100.64.0.0/10`，不要放 `Any`。
- SSH 只认密钥，`PasswordAuthentication` 是开是关要自己查清楚，不能不知道。
- 验两遍：网段内 `curl http://<Tailscale-IP>:8765/status` 要通；网段外（比如手机开流量）`curl http://<局域网-IP>:8765/status` 必须超时/拒绝，通了就是防火墙没生效，先修好再继续。
- 令牌、密钥、Tailscale IP、用户名、电脑路径一律不进这个仓库。只放 `config.example.*`，不放真实配置。

## 这个仓库里有什么

```
README.md
SECURITY.md                  # 安全检查清单（逐项带验证命令）
LICENSE                      # MIT
.gitignore
scripts/
  audit-black-windows.ps1    # 审计：哪些任务会闪黑框
  convert-to-windowless.ps1  # 备份 + 改造
  run_with_log.py            # 无窗口起脚本并写日志
  new-hidden-task.ps1        # 新建无窗口任务
tasks.example.csv            # .cmd 任务的映射表示例
templates/
  task-template.xml          # 新建任务的 XML 模板（占位符版）
```

## 推送到 GitHub 之前，先做这三步

1. `git init` 后先跑一遍脱敏检查：搜一遍仓库里有没有真实用户名、真实 IP、真实路径、密钥、令牌、聊天记录、截图。
2. 先推成 **Private**，自己从干净电脑上按 README 从头装一遍，确认能用。
3. 确认没问题再改成 **Public**。公开之后历史记录也会公开，所以第一步要在第一次提交之前做，不要先公开再清理。
