# Convert scheduled tasks to windowless pythonw launches.
# 1) Exports every matching task definition to backup_windowless_<yyyyMMdd>\
# 2) python.exe tasks: swap the interpreter to pythonw.exe, keep arguments.
# 3) .cmd/.bat tasks: look up the task in -MappingCsv (TaskName,Script,Arguments)
#    and point the task at pythonw.exe with that script. Tasks with no
#    mapping entry are skipped, never guessed.
# 4) Turns off the battery-only conditions that stop laptop tasks on battery.
# 5) Running tasks are skipped (restart them separately after the change).
#
# Usage:
#   .\convert-to-windowless.ps1 -TaskPrefix "MyAgent" -HelperDir "C:\path\to\helper" -MappingCsv ".\tasks.example.csv"
# Run in an elevated PowerShell. -WhatIf runs the audit without changing anything.
param(
    [string]$TaskPrefix = "MyAgent",
    [string]$HelperDir = (Get-Location).Path,
    [string]$MappingCsv = ".\tasks.example.csv",
    [string]$PythonW = "",
    [switch]$WhatIf
)

$ErrorActionPreference = 'Continue'
$log = @()
function L($s) { $script:log += $s; Write-Output $s }

if (-not $PythonW) {
    $PythonW = (Get-Command pythonw.exe -ErrorAction SilentlyContinue).Source
}
if (-not $PythonW -or -not (Test-Path $PythonW)) {
    L "ABORT: pythonw.exe not found. Pass -PythonW with the full path."
    $log | Set-Content "$HelperDir\out_convert_log.txt" -Encoding UTF8
    exit 1
}

$date = Get-Date -Format yyyyMMdd
$backup = Join-Path $HelperDir "backup_windowless_$date"
New-Item -ItemType Directory -Force -Path $backup | Out-Null

# 1) Backup
Get-ScheduledTask -TaskName "$TaskPrefix*" | ForEach-Object {
    try {
        Export-ScheduledTask -TaskName $_.TaskName |
            Set-Content (Join-Path $backup "$($_.TaskName).xml") -Encoding Unicode
        L "BACKUP $($_.TaskName)"
    } catch { L "BACKUP_FAIL $($_.TaskName) $($_.Exception.Message)" }
}

$mapping = @{}
if (Test-Path $MappingCsv) {
    Import-Csv $MappingCsv | ForEach-Object { $mapping[$_.TaskName] = $_ }
}

function Disable-BatteryLimit($settings) {
    $settings.DisallowStartIfOnBatteries = $false
    $settings.StopIfGoingOnBatteries = $false
    return $settings
}

# 2) + 3) Convert each task
Get-ScheduledTask -TaskName "$TaskPrefix*" | ForEach-Object {
    $name = $_.TaskName
    if ($_.State -eq 'Running') { L "SKIPPED_RUNNING $name"; return }
    $action = $_.Actions[0]
    $exe = $action.Execute
    $settings = Disable-BatteryLimit $_.Settings

    if ($exe -match 'python\.exe$') {
        $newExe = $exe -replace 'python\.exe$', 'pythonw.exe'
        $newAction = New-ScheduledTaskAction -Execute $newExe -Argument $action.Arguments -WorkingDirectory $HelperDir
        if ($WhatIf) { L "WOULD_SWAP_EXE $name ($exe -> $newExe)"; return }
        try { Set-ScheduledTask -TaskName $name -Action $newAction -Settings $settings | Out-Null; L "OK $name (exe swap, args kept)" }
        catch { L "FAIL $name $($_.Exception.Message)" }
        return
    }

    if ($exe -match '\.cmd$|\.bat$') {
        if (-not $mapping.ContainsKey($name)) { L "SKIP_NO_MAPPING $name (add it to the CSV first)"; return }
        $m = $mapping[$name]
        $args = "`"$($m.Script)`" $($m.Arguments)".Trim()
        $newAction = New-ScheduledTaskAction -Execute $PythonW -Argument $args -WorkingDirectory $HelperDir
        if ($WhatIf) { L "WOULD_CONVERT_CMD $name -> $args"; return }
        try { Set-ScheduledTask -TaskName $name -Action $newAction -Settings $settings | Out-Null; L "OK $name -> $args" }
        catch { L "FAIL $name $($_.Exception.Message)" }
        return
    }

    L "SKIP_NOT_PYTHON $name ($exe)"
}

$log | Set-Content (Join-Path $HelperDir "out_convert_log.txt") -Encoding UTF8
L "Done. Backups in $backup"
