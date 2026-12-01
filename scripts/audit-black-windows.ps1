# Audit scheduled tasks for black-console-window sources.
# Read-only: it changes nothing, it only lists.
# Usage: .\audit-black-windows.ps1 -TaskPrefix "MyAgent"
param(
    [string]$TaskPrefix = "*"
)

$ErrorActionPreference = 'Continue'

Get-ScheduledTask -TaskName "$TaskPrefix*" -ErrorAction SilentlyContinue |
ForEach-Object {
    $action = $_.Actions[0]
    $exe = $action.Execute
    $isBlack = $false
    $reason = ""
    if ($exe -match '\.cmd$|\.bat$') { $isBlack = $true; $reason = "cmd/bat wrapper" }
    elseif ($exe -match 'python\.exe$') { $isBlack = $true; $reason = "python.exe (console)" }
    elseif ($exe -match 'cmd\.exe$') { $isBlack = $true; $reason = "cmd.exe" }
    [PSCustomObject]@{
        TaskName = $_.TaskName
        State    = $_.State
        Execute  = $exe
        Arguments = $action.Arguments
        WillFlashBlackWindow = $isBlack
        Reason   = $reason
    }
} | Format-Table -AutoSize | Out-String -Width 220

Write-Output "--- Other known source (not a scheduled task) ---"
$codexCmd = Get-ChildItem -Recurse -Filter launch_*.cmd -Path $env:LOCALAPPDATA `
    -ErrorAction SilentlyContinue | Select-Object -First 5 FullName
if ($codexCmd) {
    Write-Output "Codex desktop launch_*.cmd files still exist (they can flash while Codex is open):"
    $codexCmd | ForEach-Object { Write-Output "  $($_.FullName)" }
} else {
    Write-Output "No Codex launch_*.cmd found under LOCALAPPDATA."
}
