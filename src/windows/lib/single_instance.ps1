$currentPid = $PID
$LOCK_FILE = Join-Path $TEMP_DIR_ROOT "ttc_updater.lock"
$mutexName = "Local\LTTC_Updater"

$owned = $false
$script:instanceMutex = New-Object System.Threading.Mutex($false, $mutexName)
try { $owned = $script:instanceMutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }

if (-not $owned) {
    $oldPid = 0
    if (Test-Path -LiteralPath $LOCK_FILE) {
        $raw = (Get-Content -LiteralPath $LOCK_FILE -ErrorAction SilentlyContinue | Select-Object -First 1)
        [void][int]::TryParse(("$raw").Trim(), [ref]$oldPid)
    }

    $isBackground = ($env:PS_ARGS -match "--silent|--task|--steam")
    if ($isBackground) {
        try { ([System.Threading.EventWaitHandle]::OpenExisting($RESTORE_EVENT_NAME)).Set() } catch {}
        [Environment]::Exit(0)
    }

    [ConsoleConfig]::RestoreWindow()
    Write-Host "`n$ESC[0;33m[!] Another instance of the auto-updater$(if ($oldPid -gt 0) { " (PID: $oldPid)" }) is already running.$ESC[0m"
    Write-Host "Do you want to terminate the existing process and continue? (y/n): " -NoNewline

    $timeout = 10
    $killChoice = 'y'
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($stopwatch.Elapsed.TotalSeconds -lt $timeout) {
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            $killChoice = $key.KeyChar
            Write-Host $killChoice
            break
        }
        Start-Sleep -Milliseconds 100
    }
    $stopwatch.Stop()
    if ($stopwatch.Elapsed.TotalSeconds -ge $timeout) { Write-Host "y" }

    if ($killChoice -match '^[Yy]$') {
        Write-Host "$ESC[0;31mTerminating old process...$ESC[0m"
        if ($oldPid -gt 0 -and $oldPid -ne $currentPid) { Stop-Process -Id $oldPid -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 1
        try { $owned = $script:instanceMutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
        if (-not $owned) { Write-Host "$ESC[0;31mCould not take over from the old process. Exiting.$ESC[0m"; [Environment]::Exit(1) }
    } else {
        Write-Host "$ESC[0;32mKeeping the existing process safe. Exiting new instance.$ESC[0m"
        Start-Sleep -Seconds 1
        [Environment]::Exit(1)
    }
}

try {
    if (-not (Test-Path -LiteralPath $TEMP_DIR_ROOT)) { New-Item -ItemType Directory -Path $TEMP_DIR_ROOT -Force | Out-Null }
    Set-Content -LiteralPath $LOCK_FILE -Value $currentPid -Encoding ASCII -Force
} catch {}
