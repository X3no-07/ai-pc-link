#Requires -RunAsAdministrator
<#
.SYNOPSIS
    一键装完整条“远程 AI 连电脑”链路：Tailscale + SSH + Windows-MCP +
    常驻助手 + winremote-mcp（带密码鉴权的 JPEG 截图）。

.DESCRIPTION
    从一台真实电脑（2026-12-02，Windows-MCP 0.8.8 / fastmcp 3.4.11 /
    Tailscale 1.104.7）上跑通过的配置提炼。装完是这样：

      - Tailscale 专网，电脑拿到一个 100.x 专网地址
      - OpenSSH Server：只认密钥，PasswordAuthentication 关掉
      - Windows-MCP 0.8.8 只绑 127.0.0.1:8765，带 token 鉴权（没 token 起不来）
      - 常驻助手 runner 监管 MCP（+可选的 MeshCentral），开机延迟 1 分钟起
      - runner 在专网地址上开两个代理口：8766 -> 8765、9444 -> 9443，
        只放行你指定的 AI 节点 IP
      - 防火墙只放行那个 IP 的 8766/9444
      - winremote-mcp 0.4.24 只绑 127.0.0.1:8091，带密码鉴权、JPEG 截图

    诚实说明：这个脚本没有在干净电脑上从头跑通过。先在测试机上跑
    -WhatIf 看一遍它要动什么，再分段跑，跑通了再当一键安装用。
    密钥、token、Tailscale IP 一律不进这个仓库、不打印到屏幕上。

.PARAMETER InstallDir
    安装目录。默认 D:\ai-pc-link（别装 C 盘根目录，C 盘通常最满）。

.PARAMETER SSHPublicKey
    AI 那边的 SSH 公钥（一整行，ssh-ed25519 AAAA... 这种）。
    没有它 AI 连不上。也可以用 -SSHPublicKeyFile 传文件路径。

.PARAMETER MuseTailscaleIP
    AI 节点的 Tailscale IP（比如 100.74.x.x）。防火墙和代理白名单
    只放行这一个 IP。不传就跳过防火墙这一步，脚本最后会把命令打印出来。

.PARAMETER TailscaleAuthKey
    Tailscale 的 auth key（tskey-auth-...）。传了就自动 tailscale up；
    不传就装完自己跑 tailscale up 手动登录。

.PARAMETER McpToken
    Windows-MCP 的 token。不传就现场生成一个，存在本机
    desktop-control\private\credentials.json 里，屏幕上不显示。

.PARAMETER IncludeMeshCentral
    顺带装 MeshCentral（远程桌面备用通道）。需要 Node.js，没有就先装。

.EXAMPLE
    .\scripts\install-full.ps1 -SSHPublicKey "ssh-ed25519 AAAAC3... ai-node" -MuseTailscaleIP "100.74.228.54"
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$InstallDir = 'D:\ai-pc-link',
    [string]$SSHPublicKey = '',
    [string]$SSHPublicKeyFile = '',
    [string]$MuseTailscaleIP = '',
    [string]$TailscaleAuthKey = '',
    [string]$McpToken = '',
    [switch]$IncludeMeshCentral
)

$ErrorActionPreference = 'Stop'
$ControlDir = Join-Path $InstallDir 'desktop-control'
$WinremoteDir = Join-Path $InstallDir 'winremote'

function Write-Step($msg) { Write-Host "`n== $msg" -ForegroundColor Cyan }

# ---------------------------------------------------------------- 1. Tailscale
Write-Step '1/8 Tailscale'
if (-not (Get-Command tailscale -ErrorAction SilentlyContinue)) {
    winget install Tailscale.Tailscale --accept-source-agreements --accept-package-agreements
    $env:Path = [System.Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [System.Environment]::GetEnvironmentVariable('Path', 'User')
}
$tailIp = (tailscale ip -4 2>$null | Select-Object -First 1)
if (-not $tailIp -and $TailscaleAuthKey) {
    tailscale up --authkey $TailscaleAuthKey
    $tailIp = (tailscale ip -4 | Select-Object -First 1)
}
if ($tailIp) { Write-Host "Tailscale IP: $tailIp" } else { Write-Warning 'Tailscale 还没登录：装完手动跑 tailscale up（或重跑本脚本传 -TailscaleAuthKey）。' }

# ---------------------------------------------------------------- 2. OpenSSH
Write-Step '2/8 OpenSSH Server（只认密钥）'
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0'
if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null }
Set-Service sshd -StartupType Automatic
Start-Service sshd
$sshdConfig = "$env:ProgramData\ssh\sshd_config"
Copy-Item $sshdConfig "$sshdConfig.bak" -Force
$sshdLines = (Get-Content $sshdConfig) -replace '^\s*#?\s*PasswordAuthentication\s+.*', 'PasswordAuthentication no'
if ($sshdLines -notmatch '^\s*PasswordAuthentication no\s*$') { $sshdLines += 'PasswordAuthentication no' }
$sshdLines | Set-Content $sshdConfig -Encoding utf8
if ($SSHPublicKeyFile) { $SSHPublicKey = (Get-Content $SSHPublicKeyFile -Raw).Trim() }
if ($SSHPublicKey) {
    $adminKeys = "$env:ProgramData\ssh\administrators_authorized_keys"
    $SSHPublicKey | Out-File $adminKeys -Encoding ascii -Force
    # 管理员的 authorized_keys 只能 SYSTEM + Administrators 读，否则 sshd 拒用
    icacls $adminKeys /inheritance:r /grant 'SYSTEM:(F)' 'Administrators:(F)' | Out-Null
    Write-Host 'SSH 公钥已写入 administrators_authorized_keys（权限已收紧）。'
} else {
    Write-Warning '没传 -SSHPublicKey：SSH 装好了但没放公钥，AI 暂时连不上，补传后再跑第 2 步。'
}
Restart-Service sshd

# ---------------------------------------------------------------- 3. Python + Windows-MCP
Write-Step '3/8 Windows-MCP 0.8.8（带 token 鉴权）'
$pyArgs = if (py -3.12 --version 2>$null) { @('-3.12') } else { @() }
New-Item -ItemType Directory -Force -Path $ControlDir | Out-Null
py @pyArgs -m venv (Join-Path $ControlDir 'mcp-env')
$venvPy = Join-Path $ControlDir 'mcp-env\Scripts\python.exe'
if (-not (& $venvPy -m pip --version 2>$null)) { & $venvPy -m ensurepip }
& $venvPy -m pip install --upgrade pip
# 版本是 2026-12-02 那台真机上跑着的版本，别随便升：适配器会校验 windows-mcp 版本
& $venvPy -m pip install 'windows-mcp==0.8.8' 'fastmcp==3.4.11'

if (-not $McpToken) {
    $McpToken = & $venvPy -c 'import secrets; print(secrets.token_urlsafe(32))'
}
$privateDir = Join-Path $ControlDir 'private'
New-Item -ItemType Directory -Force -Path $privateDir | Out-Null
@{ mcp_token = $McpToken } | ConvertTo-Json | Out-File (Join-Path $privateDir 'credentials.json') -Encoding utf8
icacls $privateDir /inheritance:r /grant 'SYSTEM:(F)' 'Administrators:(F)' "$env:USERNAME:(R)" | Out-Null
Write-Host 'MCP token 已生成，只存在本机 credentials.json 里（屏幕上不显示）。'

# ---------------------------------------------------------------- 4. 适配器 + 常驻助手
Write-Step '4/8 写适配器 mcp_server.py 和常驻助手 runner.py（通用版）'
@'
"""Run the pinned Windows-MCP server behind a private TCP relay.

Generic adapter: the server only listens on 127.0.0.1:8765 and requires
the token from WINDOWS_MCP_AUTH_KEY. It refuses to start without one,
so a bare `python mcp_server.py` with no supervisor cannot expose an
unauthenticated desktop.
"""
import asyncio
import os
from importlib.metadata import version

import fastmcp
import windows_mcp.__main__ as windows

from runner import tail_ip


def main():
    if version('windows-mcp') != '0.8.8':
        raise RuntimeError('Review the MCP startup adapter before upgrading Windows-MCP.')
    token = os.environ.get('WINDOWS_MCP_AUTH_KEY')
    if not token:
        raise RuntimeError('The authenticated supervisor must start this server.')
    hosts = ['localhost', '127.0.0.1', '[::1]']
    private_ip = tail_ip()
    if private_ip:
        hosts.append(private_ip)
    fastmcp.settings.http_host_origin_protection = True
    fastmcp.settings.http_allowed_hosts = hosts
    fastmcp.settings.http_allowed_origins = []
    asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())
    cfg = windows.load_config(windows.discover_config_path(None))
    windows._control_config = cfg.control
    windows._run_server(
        transport='streamable-http', host='127.0.0.1', port=8765,
        auth_key=token, allowed_hosts=hosts, stateless_http=True,
        explicit_tools=[
            'Snapshot', 'Screenshot', 'DisplayInventory', 'App', 'Click',
            'Type', 'Scroll', 'Move', 'Shortcut', 'Wait', 'WaitFor', 'Clipboard',
        ],
        exclude_tools=list(cfg.tools.exclude),
    )


if __name__ == '__main__':
    main()
'@ | Out-File (Join-Path $ControlDir 'mcp_server.py') -Encoding utf8

@'
"""Supervise the local servers in the logged-in user's session.

Generic supervisor: starts Windows-MCP (via mcp_server.py) and, if
present, MeshCentral; exposes them on the Tailscale IP only through a
small allowlisted TCP relay (8766 -> 127.0.0.1:8765, 9444 -> 127.0.0.1:9443).
Only the AI node's IP (ALLOW, set from the installer's -MuseTailscaleIP)
and this machine's own Tailscale IP may connect. One instance only:
a lock file makes a second copy exit immediately. Health is written
to status.json every few seconds.
"""
import json
import os
import pathlib
import socket
import socketserver
import subprocess
import sys
import threading
import time
import msvcrt

BASE = pathlib.Path(__file__).resolve().parent
STOP = BASE / 'DISABLED'
HEALTH = BASE / 'status.json'
LOGS = BASE / 'logs'
NODE = pathlib.Path(r'C:\Program Files\nodejs\node.exe')
# Set by the installer: the AI node's Tailscale IP + this machine's own.
# Read from the environment first (the Startup VBS sets it), falling back
# to allow_ips.txt next to this file (the delayed task does not set env).
_allow = os.environ.get('MUSE_ALLOW_IPS', '')
if not _allow:
    _allow_file = BASE / 'allow_ips.txt'
    if _allow_file.exists():
        _allow = _allow_file.read_text(encoding='utf-8')
ALLOW = set(_allow.replace(',', '\n').split()) - {''}


def atomic_json(path, data):
    tmp = path.with_suffix('.tmp')
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding='utf-8')
    os.replace(tmp, path)


def tail_ip():
    try:
        r = subprocess.run([r'C:\Program Files\Tailscale\tailscale.exe', 'ip', '-4'],
                           capture_output=True, text=True, timeout=6,
                           creationflags=subprocess.CREATE_NO_WINDOW)
        ip = r.stdout.strip().splitlines()[0]
        if ip.startswith('100.'):
            return ip
    except Exception:
        pass
    return None


def start_proxy(ip, port, target):
    class Handler(socketserver.BaseRequestHandler):
        def handle(self):
            if self.client_address[0] not in ALLOW:
                return
            try:
                with socket.create_connection(('127.0.0.1', target), timeout=8) as out:
                    self.request.settimeout(None)
                    out.settimeout(None)
                    while not STOP.exists():
                        import select
                        ready, _, _ = select.select([self.request, out], [], [], 2)
                        for src in ready:
                            data = src.recv(65536)
                            if not data:
                                return
                            (out if src is self.request else self.request).sendall(data)
            except (OSError, ConnectionError):
                pass

    class Server(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True

    server = Server((ip, port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def main():
    if len(sys.argv) > 1 and sys.argv[1] == 'stop':
        STOP.write_text('Stopped by user; login startup respects this flag.', encoding='utf-8')
        return
    if len(sys.argv) > 1 and sys.argv[1] == 'enable':
        STOP.unlink(missing_ok=True)
    if STOP.exists():
        return
    LOGS.mkdir(exist_ok=True)
    lock = open(BASE / 'runner.lock', 'a+b')
    if lock.tell() == 0:
        lock.write(b'0')
        lock.flush()
    lock.seek(0)
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        return
    secrets = json.loads((BASE / 'private' / 'credentials.json').read_text(encoding='utf-8'))
    env = os.environ.copy()
    env.update(ANONYMIZED_TELEMETRY='false',
               WINDOWS_MCP_AUTH_KEY=secrets['mcp_token'],
               WINDOWS_MCP_SCREENSHOT_SCALE='0.3',
               MUSE_ALLOW_IPS=','.join(sorted(ALLOW)) if ALLOW else '',
               PYTHONUTF8='1')
    commands = {'mcp': [str(BASE / 'mcp-env' / 'Scripts' / 'python.exe'), str(BASE / 'mcp_server.py')]}
    mesh_js = BASE / 'meshcentral' / 'node_modules' / 'meshcentral' / 'meshcentral.js'
    if mesh_js.exists():
        commands['meshcentral'] = [str(NODE), str(mesh_js), '--datapath',
                                   str(BASE / 'meshcentral' / 'meshcentral-data')]
    procs, logs, counts = {}, {}, {}
    proxies, proxy_ip, proxy_error, last_proxy_try = [], None, None, 0
    try:
        while not STOP.exists():
            for name, args in commands.items():
                p = procs.get(name)
                if p is None or p.poll() is not None:
                    if name in logs:
                        logs[name].close()
                    logfile = LOGS / (name + '.log')
                    if logfile.exists() and logfile.stat().st_size > 8 * 1024 * 1024:
                        os.replace(logfile, logfile.with_suffix('.previous.log'))
                    logs[name] = open(logfile, 'ab', buffering=0)
                    procs[name] = subprocess.Popen(
                        args, cwd=str(BASE), env=env, stdin=subprocess.DEVNULL,
                        stdout=logs[name], stderr=subprocess.STDOUT,
                        creationflags=subprocess.CREATE_NO_WINDOW)
                    counts[name] = counts.get(name, 0) + 1
            if not proxies and time.time() - last_proxy_try > 30:
                last_proxy_try = time.time()
                ip = tail_ip()
                if ip:
                    try:
                        proxies.append(start_proxy(ip, 8766, 8765))
                        proxies.append(start_proxy(ip, 9444, 9443))
                        proxy_ip, proxy_error = ip, None
                    except OSError as e:
                        for proxy in proxies:
                            proxy.shutdown()
                            proxy.server_close()
                        proxies, proxy_error = [], str(e)
            atomic_json(HEALTH, {
                'updated_at': time.strftime('%Y-%m-%d %H:%M:%S'),
                'runner_pid': os.getpid(), 'state': 'running',
                'processes': {n: {'pid': p.pid, 'alive': p.poll() is None,
                                  'starts': counts[n]} for n, p in procs.items()},
                'tail_ip': proxy_ip, 'private_proxy_error': proxy_error,
                'local_mcp': 'http://127.0.0.1:8765/mcp',
                'remote_mcp': ('http://' + proxy_ip + ':8766/mcp') if proxy_ip else None})
            time.sleep(3)
    finally:
        for proxy in proxies:
            proxy.shutdown()
            proxy.server_close()
        for p in procs.values():
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait(timeout=5)
        for f in logs.values():
            f.close()
        atomic_json(HEALTH, {'updated_at': time.strftime('%Y-%m-%d %H:%M:%S'),
                             'state': 'stopped'})


if __name__ == '__main__':
    main()
'@ | Out-File (Join-Path $ControlDir 'runner.py') -Encoding utf8

# ---------------------------------------------------------------- 5. 自启
Write-Step '5/8 开机自启：Startup VBS + 延迟启动任务 + 看门狗'
$venvPyW = Join-Path $ControlDir 'mcp-env\Scripts\pythonw.exe'
$allowIps = @()
if ($MuseTailscaleIP) { $allowIps += $MuseTailscaleIP }
if ($tailIp) { $allowIps += $tailIp }
$allowCsv = ($allowIps -join ',')
$allowIps | Out-File (Join-Path $ControlDir 'allow_ips.txt') -Encoding ascii
$startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Muse Desktop Control.vbs'
@"
Set WshShell = CreateObject("WScript.Shell")
WshShell.Environment("Process")("MUSE_ALLOW_IPS") = "$allowCsv"
WshShell.Run """$venvPyW"" ""$ControlDir\runner.py""", 0, False
"@ | Out-File $startup -Encoding ascii

function New-DelayedTask($name, $exe, $args) {
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>ai-pc-link: $name</Description></RegistrationInfo>
  <Triggers><LogonTrigger><Delay>PT1M</Delay><Enabled>true</Enabled></LogonTrigger></Triggers>
  <Principals><Principal id="Author"><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
  </Settings>
  <Actions><Context>Author</Context>
    <Exec><Command>$exe</Command><Arguments>$args</Arguments></Exec>
  </Actions>
</Task>
"@
    $xmlPath = Join-Path $env:TEMP "$name.xml"
    $xml | Out-File $xmlPath -Encoding unicode
    schtasks /create /tn $name /xml $xmlPath /f | Out-Null
    Remove-Item $xmlPath
}
New-DelayedTask 'MuseDesktopRunnerDelayed' $venvPyW "`"$ControlDir\runner.py`""
# 看门狗：每 10 分钟跑一次 runner.py，锁机制保证不重复（runner 自己会退出）
$watchXml = Join-Path $ControlDir 'watchdog-task.xml'
@'
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>ai-pc-link: runner watchdog</Description></RegistrationInfo>
  <Triggers><CalendarTrigger><Repetition><Interval>PT10M</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition><StartBoundary>2026-01-01T00:00:00</StartBoundary><Enabled>true</Enabled><ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger></Triggers>
  <Principals><Principal id="Author"><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
  </Settings>
  <Actions><Context>Author</Context>
    <Exec><Command>__VENVPYW__</Command><Arguments>"__CONTROL__\runner.py"</Arguments></Exec>
  </Actions>
</Task>
'@ -replace '__VENVPYW__', $venvPyW -replace '__CONTROL__', $ControlDir |
    Out-File $watchXml -Encoding unicode
schtasks /create /tn 'MuseDesktopRunnerWatch' /xml $watchXml /f | Out-Null

# ---------------------------------------------------------------- 6. 防火墙
Write-Step '6/8 防火墙：只放行 AI 那个 IP'
if ($MuseTailscaleIP) {
    if (-not (Get-NetFirewallRule -DisplayName 'Muse desktop control - Tailscale peer only' -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName 'Muse desktop control - Tailscale peer only' `
            -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8766,9444 `
            -RemoteAddress $MuseTailscaleIP | Out-Null
    }
    Write-Host "防火墙已只放行 $MuseTailscaleIP 的 8766/9444。"
} else {
    Write-Warning '没传 -MuseTailscaleIP，防火墙这步跳过。装完自己跑：'
    Write-Host '  New-NetFirewallRule -DisplayName "Muse desktop control - Tailscale peer only" -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8766,9444 -RemoteAddress <AI 的 Tailscale IP>'
}

# ---------------------------------------------------------------- 7. winremote
Write-Step '7/8 winremote-mcp（密码鉴权、JPEG 截图）'
$repoScripts = Split-Path $MyInvocation.MyCommand.Path -Parent
& (Join-Path $repoScripts 'install-winremote-mcp.ps1') -InstallDir $WinremoteDir

# ---------------------------------------------------------------- 8. 自检
Write-Step '8/8 自检'
Start-Process $venvPyW -ArgumentList "`"$ControlDir\runner.py`"" -WindowStyle Hidden
Start-Sleep 8
Get-NetTCPListener -ErrorAction SilentlyContinue |
    Where-Object { $_.LocalPort -in 8765, 8091 } |
    Select-Object LocalAddress, LocalPort, State | Format-Table -AutoSize
foreach ($tn in 'MuseDesktopRunnerDelayed', 'MuseDesktopRunnerWatch', 'MuseWinremoteServer') {
    schtasks /query /tn $tn 2>$null | Select-String 'Muse'
}
Write-Host "`n装完了。再做三件事（都在 SECURITY.md 的三阶段清单里）："
Write-Host '  1. 网段内：AI 那边 curl http://<电脑 Tailscale IP>:8766/mcp 要通（带 token）'
Write-Host '  2. 网段外：手机开流量 curl http://<电脑局域网 IP>:8765/status 必须超时/拒绝'
Write-Host '  3. 截图：跑 winremote_snapshot.py，确认 JPEG 在 200KB 上下、没超 1MB 上限'
if (-not $tailIp) { Write-Host '  另：Tailscale 还没登录，先跑 tailscale up。' }
