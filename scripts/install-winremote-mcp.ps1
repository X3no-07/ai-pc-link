# 安装 winremote-mcp（带密码鉴权、JPEG 截图的桌面操控服务），装到指定目录。
#
# 用法（在电脑上，PowerShell）：
#   .\install-winremote-mcp.ps1 -InstallDir "D:\winremote"
#
# 做四件事：
#   1. 建 venv，装 winremote-mcp + mcp（pip 缓存改到安装目录里，别写系统盘的 pip 缓存，
#      那边经常权限被拒；之前两遍装失败就是卡在这里）
#   2. 生成鉴权密钥：rotate-winremote-key.py 写 auth_key.txt 和 winremote.toml，
#      密钥只存在本机文件里，不进仓库、不上命令行
#   3. 从 templates/winremote-task-template.xml 建计划任务 MuseWinremoteServer：
#      登录后延迟 1 分钟启动，电池限制已关，断开 SSH 也不死
#   4. 立即启动一次，检查 8091 是否在监听
#
# 注意：服务只绑 127.0.0.1，端口默认 8091（8090 常被别的程序占）。想从网段外连，
# 先看 SECURITY.md 的反向测试，别直接放 0.0.0.0。
param(
    [string]$InstallDir = "D:\winremote",
    [int]$Port = 8091
)

$ErrorActionPreference = "Stop"
$ScriptsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptsDir

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
$VenvPy = Join-Path $InstallDir "venv\Scripts\python.exe"
$VenvPyw = Join-Path $InstallDir "venv\Scripts\pythonw.exe"
if (-not (Test-Path $VenvPy)) {
    py -3.12 -m venv (Join-Path $InstallDir "venv")
}

# pip 缓存改到安装目录：系统盘 AppData 下的缓存经常写不进去
$env:PIP_CACHE_DIR = Join-Path $InstallDir "pip-cache"
& $VenvPy -m pip install -i https://pypi.tuna.tsinghua.edu.cn/simple winremote-mcp mcp
if ($LASTEXITCODE -ne 0) { throw "pip install 失败，见上面的输出" }

Copy-Item (Join-Path $ScriptsDir "run_winremote.py") (Join-Path $InstallDir "run_server.py") -Force
Copy-Item (Join-Path $ScriptsDir "rotate-winremote-key.py") (Join-Path $InstallDir "rotate_key.py") -Force
& $VenvPy (Join-Path $InstallDir "rotate_key.py")

# winremote.toml 里的端口要和任务一致
(Get-Content (Join-Path $InstallDir "winremote.toml")) -replace 'port = \d+', "port = $Port" |
    Set-Content (Join-Path $InstallDir "winremote.toml") -Encoding UTF8

$xml = Get-Content (Join-Path $RepoRoot "templates\winremote-task-template.xml") -Raw -Encoding UTF8
$xml = $xml.Replace("{{PYTHONW}}", $VenvPyw).Replace("{{SCRIPT}}", (Join-Path $InstallDir "run_server.py"))
$xmlPath = Join-Path $InstallDir "MuseWinremoteServer.xml"
[System.IO.File]::WriteAllText($xmlPath, $xml, (New-Object System.Text.UnicodeEncoding($false, $true)))
schtasks /create /tn MuseWinremoteServer /xml $xmlPath /f
if ($LASTEXITCODE -ne 0) { throw "建任务失败" }
Start-ScheduledTask -TaskName MuseWinremoteServer
Start-Sleep 8
if (-not (Test-NetConnection -ComputerName 127.0.0.1 -Port $Port -InformationLevel Quiet -WarningAction SilentlyContinue)) {
    throw "服务没起来，看 $InstallDir\server.log"
}
Write-Host "winremote-mcp 已起来：http://127.0.0.1:$Port （只绑本机，密钥在 $InstallDir\winremote.toml）"
