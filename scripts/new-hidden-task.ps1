# Create a new windowless scheduled task from the XML template.
# The template uses XML import (not schtasks /create) so the battery
# conditions can be switched off, and the logon trigger is delayed
# by 1 minute so the desktop and network are ready first
# (the cua-windows-desktop-control rationale).
# Usage:
#   .\new-hidden-task.ps1 -TaskName "MyAgent" -Script "C:\path\to\agent_loop.py" -PythonW "C:\...\pythonw.exe"
param(
    [Parameter(Mandatory = $true)][string]$TaskName,
    [Parameter(Mandatory = $true)][string]$Script,
    [string]$PythonW = "",
    [string]$Template = "..\templates\task-template.xml",
    [string]$Trigger = "OnLogon"
)

if (-not $PythonW) { $PythonW = (Get-Command pythonw.exe -ErrorAction SilentlyContinue).Source }
if (-not $PythonW) { Write-Output "ABORT: pythonw.exe not found."; exit 1 }

$xml = Get-Content $Template -Raw -Encoding UTF8
$xml = $xml.Replace('{{TASK_NAME}}', $TaskName)
$xml = $xml.Replace('{{PYTHONW}}', $PythonW)
$xml = $xml.Replace('{{SCRIPT}}', $Script)
$xml = $xml.Replace('{{TRIGGER}}', $Trigger)
$tmp = Join-Path $env:TEMP "$TaskName.xml"
$xml | Set-Content $tmp -Encoding Unicode
schtasks /create /tn $TaskName /xml $tmp /f
Write-Output "Created $TaskName from $tmp"
