function Merge-LaunchOptions([string]$cur, [string]$ls) {
    $pfx = [regex]::Replace($ls, '\s*%command%\s*$', '', 'IgnoreCase')
    $keep = @()
    foreach ($seg in [regex]::Split($cur, '\s+&(?=\s|$)')) {
        $seg = [regex]::Replace($seg, '\s*cmd\s+/c\s+start\b.*Tamriel_Trade_Center.*$', '', 'IgnoreCase, Singleline').Trim()
        if ($seg.Length -gt 0) { $keep += $seg }
    }
    $n = @($keep | Where-Object { $_ -match '%command%' }).Count
    $keep = @($keep | Where-Object { if ($_ -match '^%command%$' -and $n -gt 1) { $n--; $false } else { $true } })
    $rest = $keep -join ' & '
    if ($rest -eq '') { return "$pfx %command%" }
    if ($rest -match '%command%') { return "$pfx $rest" }
    return "$pfx %command% $rest"
}

function run_setup {
    [ConsoleConfig]::RestoreWindow()
    Clear-Host
    Write-Host "`n$ESC[0;33m--- Initial Setup & Configuration ---$ESC[0m"
    Log-Event "INFO" "Starting initial setup process."

    if ($CURRENT_DIR -ne $TARGET_DIR) {
        & cmd.exe /c "copy /y ""$FULL_SCRIPT_PATH"" ""$TARGET_DIR\$SCRIPT_NAME"" >nul 2>&1"
        Write-Host "$ESC[0;32m[+] Script successfully copied/updated in Documents folder: $ESC[0;35m$TARGET_DIR$ESC[0m"
        Log-Event "INFO" "Script installed to target directory: $TARGET_DIR"
    } else {
        Write-Host "$ESC[0;36m-> Script is already running from the Documents folder.$ESC[0m`n"
    }

    Write-Host "`n$ESC[0;33m1. Which server do you play on? $ESC[0;32m(For TTC Pricetable Updates)$ESC[0m"
    Write-Host "1) North America (NA)`n2) Europe (EU)`n3) Both (NA & EU)"
    $global:AUTO_SRV = Read-Host "$ESC[0;34mChoice [1-3]$ESC[0m"

    Write-Host "`n$ESC[0;33m2. Do you want the terminal to be visible when launching via Steam?$ESC[0m"
    Write-Host "1) Show Terminal $ESC[38;5;212m(Default: Verbose visible output)$ESC[0m"
    Write-Host "2) Hide Terminal $ESC[0;90m(Invisible background hidden)$ESC[0m"
    $ans = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    if ($ans -eq "2") { $global:SILENT = $true } else { $global:SILENT = $false }

    Write-Host "`n$ESC[0;33m3. How should the script run during gameplay?$ESC[0m"
    Write-Host "1) Run once and close immediately"
    Write-Host "2) Loop continuously $ESC[0;32m(Default: Checks local file & server status every 60 minutes to avoid server rate-limit)$ESC[0m"
    $global:AUTO_MODE = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    if ([string]::IsNullOrWhiteSpace($global:AUTO_MODE)) { $global:AUTO_MODE = "2" }

    Write-Host "`n$ESC[0;33m4. Extract & Display Data $ESC[0;35m(Requires Creation of Database)$ESC[0m"
    Write-Host "$ESC[0;32mDo you want to extract and display item names/sales on the terminal?$ESC[0m"
    Write-Host "1) Yes $ESC[38;5;212m(Default: Extract, Display, and build WTTC_Database.db)$ESC[0m"
    Write-Host "2) No $ESC[0;90m(Just upload the files instantly)$ESC[0m"
    $display_choice = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    if ($display_choice -eq "2") { $global:ENABLE_DISPLAY = $false } else { $global:ENABLE_DISPLAY = $true }

    Write-Host "`n$ESC[0;33m5. Addon Folder Location$ESC[0m"
    if ($ADDON_DIR -and (Test-Path $ADDON_DIR)) {
        Write-Host "$ESC[0;32m[+] Found Saved Addons Directory at: $ESC[0;35m$ADDON_DIR$ESC[0m"
        $FOUND_ADDONS = $ADDON_DIR
    } else {
        $FOUND_ADDONS = auto_scan_addons
        if ($FOUND_ADDONS) {
            Write-Host "$ESC[0;32m[+] Found Addons folder at: $ESC[0;35m$FOUND_ADDONS$ESC[0m"
            $ans = Read-Host "Is this the correct location? (y/N)"
            if ($ans -notmatch '^[Yy]$') { $FOUND_ADDONS = Read-Host "$ESC[0;34mEnter full custom path to AddOns folder: $ESC[0m" }
        } else {
            Write-Host "$ESC[0;31m[-] Could not find AddOns automatically.$ESC[0m"
            $FOUND_ADDONS = Read-Host "$ESC[0;34mEnter full custom path to AddOns folder: $ESC[0m"
        }
    }
    $global:ADDON_DIR = $FOUND_ADDONS
    Log-Event "INFO" "Addon directory set to: $ADDON_DIR"

    Write-Host "`n$ESC[0;33m6. Enable Native System Notifications?$ESC[0m"
    Write-Host "1) Yes $ESC[38;5;212m(Summarizes updates, respects Do Not Disturb)$ESC[0m"
    Write-Host "2) No $ESC[0;32m(Default)$ESC[0m"
    $ans = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    $global:ENABLE_NOTIFS = if ($ans -eq "1") {$true} else {$false}

    Write-Host "`n$ESC[0;33m7. Logging Level$ESC[0m"
    Write-Host "Creates a log file at $ESC[0;35m$LOG_FILE$ESC[0m"
    Write-Host "1) Simple Logging $ESC[0;32m(Default: records script events)$ESC[0m"
    Write-Host "2) Detailed Logging $ESC[0;31m(WARNING: records script events and item extraction events)$ESC[0m"
    $log_choice = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    if ($log_choice -eq "2") { $global:LOG_MODE = "detailed" } else { $global:LOG_MODE = "simple" }

    Write-Host "`n$ESC[0;33m8. ESO-Hub Integration $ESC[0;32m(Optional)$ESC[0m"
    Write-Host "`n$ESC[0;31m(DO NOT SHARE YOUR TOKENS TO ANYONE)$ESC[0m"
    Write-Host "1) Log in with Username and Password $ESC[0;32m(Fetches Login Token securely, and deletes your credentials.)$ESC[0m"
    Write-Host "2) Log in through your Browser $ESC[0;32m(Opens ESO-Hub's login page, then links this device)$ESC[0m"
    Write-Host "3) Skip / $ESC[0;90mUpload Anonymously No Login$ESC[0m $ESC[0;32m(Default)$ESC[0m"
    $eh_choice = Read-Host "$ESC[0;34mChoice [1-3]$ESC[0m"

    $global:EH_USER_TOKEN = ""
    if ($eh_choice -eq "1") {
        $EH_USER = (Read-Host "ESO-Hub Username").Trim()
        try {
            $securePass = Read-Host "ESO-Hub Password" -AsSecureString
            $EH_PASS = (New-Object System.Management.Automation.PSCredential("user", $securePass)).GetNetworkCredential().Password.Trim()
        } catch { $EH_PASS = "" }

        if ([string]::IsNullOrEmpty($EH_PASS)) {
            Write-Host "$ESC[0;31m[-] Invalid password input. Falling back to anonymous mode.$ESC[0m"
        } else {
            Write-Host "`n$ESC[36mAuthenticating with ESO-Hub API...$ESC[0m"
            $ehToken = Get-EsoHubToken $EH_USER $EH_PASS
            if (!$ehToken -and $global:ESOHUB_LOGIN_BLOCKED) {
                Write-Host "$ESC[0;33m[-] ESO-Hub's server answered the login with a Cloudflare check, so your connection was blocked. Try again later or skip.$ESC[0m"
            }
            if ($ehToken) {
                $global:EH_USER_TOKEN = $ehToken
                Write-Host "$ESC[0;32m[+] Successfully logged in! Login Token saved securely.$ESC[0m"
                Log-Event "INFO" "ESO-Hub user token successfully generated via API."
            } else {
                Write-Host "$ESC[0;31m[-] Login failed: $($global:ESOHUB_LOGIN_FAIL). Falling back to anonymous mode.$ESC[0m"
                Log-Event "ERROR" "ESO-Hub login failed via API ($($global:ESOHUB_LOGIN_FAIL))."
            }
            $ehToken = $null; $global:ESOHUB_TOKEN = ""
        }
        $EH_USER = ""; $EH_PASS = ""; $securePass = $null
    } elseif ($eh_choice -eq "2") {
        Write-Host ""
        [void](Invoke-EsoHubCodeLogin)
        if (!$global:ESOHUB_TOKEN -and $global:ESOHUB_LOGIN_BLOCKED) {
            Write-Host "$ESC[0;33m[-] ESO-Hub's server answered the login with a Cloudflare check, so your connection was blocked. Try again later or skip.$ESC[0m"
        }
        if ($global:ESOHUB_TOKEN) {
            $global:EH_USER_TOKEN = $global:ESOHUB_TOKEN
            $as = if ($global:ESOHUB_LOGIN_USER) { " as $($global:ESOHUB_LOGIN_USER)" } else { "" }
            Write-Host "$ESC[0;32m[+] Successfully logged in$as! Login Token saved securely.$ESC[0m"
            Log-Event "INFO" "ESO-Hub user token successfully generated through the browser login."
        } else {
            Write-Host "$ESC[0;31m[-] Login failed: $($global:ESOHUB_LOGIN_FAIL). Falling back to anonymous mode.$ESC[0m"
            Log-Event "ERROR" "ESO-Hub browser login failed ($($global:ESOHUB_LOGIN_FAIL))."
        }
        $global:ESOHUB_TOKEN = ""
    }

    Write-Host "`n$ESC[0;33m9. Keep Your Other Add-Ons Up To Date $ESC[0;32m(Optional)$ESC[0m"
    Write-Host "$ESC[0;32mAlso check ESOUI for newer versions of the add-ons and libraries in your AddOns folder and install them?$ESC[0m"
    Write-Host "$ESC[0;90m(Checks every 6 hours, keeps the previous version in $TARGET_DIR\Backups\AddOns, skips linked folders)$ESC[0m"
    Write-Host "1) Yes"
    Write-Host "2) No $ESC[0;32m(Default)$ESC[0m"
    $ans = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    $global:ENABLE_ADDON_UPDATES = ($ans -eq "1")

    Write-Host "`n$ESC[0;33m10. TTC Upload Method$ESC[0m"
    Write-Host "$ESC[0;90m(How your TTC data goes to TTC. If the one you pick fails, the other one runs)$ESC[0m"
    Write-Host "1) WebClient (Listings) $ESC[0;32m(Default)$ESC[0m"
    Write-Host "   $ESC[0;90mYour listings and listings you saw at traders, sent the way TTC's website uploader sends them$ESC[0m"
    Write-Host "2) Client.exe (HTTP/1.1 + Guild Sales)"
    Write-Host "   $ESC[0;90mYour listings, listings you saw at traders and guild sales, sent the way TTC's Client.exe sends them$ESC[0m"
    $ans = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    $global:TTC_UPLOAD_METHOD = if ($ans -eq "2") { "clientexe" } else { "webclient" }

    Write-Host "`n$ESC[0;33m11. Check for Updater Updates $ESC[0;32m(Optional)$ESC[0m"
    Write-Host "$ESC[0;90m(Check for update every 6 hours and tell you when a newer version of the updater is out)$ESC[0m"
    Write-Host "1) Yes"
    Write-Host "2) No $ESC[0;32m(Default)$ESC[0m"
    $ans = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
    $global:AUTO_SELF_UPDATE = ($ans -eq "1")

    $q = 12
    if (Test-AomInstalled) {
        Write-Host "`n$ESC[0;33m$q. APH-OnManager Data $ESC[0;32m(Optional)$ESC[0m"
        Show-AomQuestion
        $ans = Read-Host "$ESC[0;34mChoice [1-2]$ESC[0m"
        Set-AomAnswer $ans
        $q++
    }

    $DesktopPath = [Environment]::GetFolderPath("Desktop")
    $startupPath = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"
    $startupShortcut = "$startupPath\Windows_TTC_Updater.lnk"
    if (Test-Path "$DesktopPath\Windows Tamriel Trade Center.lnk") { Remove-Item "$DesktopPath\Windows Tamriel Trade Center.lnk" -Force -ErrorAction SilentlyContinue }

    Write-Host "`n$ESC[0;33m$q. Run automatically in the background when PC Starts?$ESC[0m"
    Write-Host "`n$ESC[0;33mRemoving a Scheduled Task asks for UAC (Admin Access)$ESC[0m"
    Write-Host "1) Yes - Advanced Mode $ESC[31m(Requires Admin, a Scheduled Task that starts at logon)$ESC[0m"
    Write-Host "2) Yes - Standard Mode $ESC[38;5;212m(No Admin, a minimized shortcut in the Startup folder)$ESC[0m"
    Write-Host "3) No  - $ESC[90m(Do not run at startup, cleans up previous startup choices)$ESC[0m"
    $ans = Read-Host "Choice [1-3]"

    $removeOldTask = {
        $existing = Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match 'Windows_TTC_Updater|Windows Tamriel Trade Center' }
        if ($existing) {
            Write-Host " -> Removing old Scheduled Task (Requires Admin to unregister)..." -ForegroundColor Yellow
            foreach ($t in $existing) {
                try { Start-Process schtasks.exe -Verb RunAs -ArgumentList @('/delete','/tn',"`"$($t.TaskName)`"",'/f') -Wait -ErrorAction SilentlyContinue } catch {}
            }
        }
    }

    if ($ans -eq "1") {
        $global:STARTUP_MODE = "1"
        if (Test-Path $startupShortcut) { Remove-Item $startupShortcut -Force -ErrorAction SilentlyContinue }
    } elseif ($ans -eq "2") {
        $global:STARTUP_MODE = "2"
        & $removeOldTask
    } else {
        $global:STARTUP_MODE = "0"
        if (Test-Path $startupShortcut) { Remove-Item $startupShortcut -Force -ErrorAction SilentlyContinue }
        & $removeOldTask
    }

    $makeStartupShortcut = {
        $WshShell = New-Object -comObject WScript.Shell
        $sc = $WshShell.CreateShortcut($startupShortcut)
        $sc.TargetPath = "$TARGET_DIR\$SCRIPT_NAME"
        $sc.Arguments = "--silent --loop --task"
        $sc.WorkingDirectory = "$TARGET_DIR"
        $sc.WindowStyle = 7
        if (Test-Path $ICON_FILE) { $sc.IconLocation = $ICON_FILE }
        $sc.Save()
    }

    if ($global:STARTUP_MODE -eq "1") {
        Write-Host "`n -> Registering Scheduled Task $ESC[32m(Please click '$ESC[33mYes$ESC[32m' on the Admin prompt)...$ESC[0m"
        $taskRun = "`"$TARGET_DIR\$SCRIPT_NAME`" --silent --loop --task"
        $schArgs = @('/create','/tn',"`"$TASK_NAME`"",'/tr',"`"$taskRun`"",'/sc','onlogon','/rl','highest','/f')
        try { Start-Process schtasks.exe -Verb RunAs -ArgumentList $schArgs -Wait -ErrorAction Stop } catch {}
        Start-Sleep -Seconds 2
        if (Get-ScheduledTask -TaskName $TASK_NAME -ErrorAction SilentlyContinue) {
            Write-Host "$ESC[0;32m[+] Background Startup Task created successfully.$ESC[0m"
            Log-Event "INFO" "Background Startup Task registered."
        } else {
            Write-Host "$ESC[0;31m[-] Failed to get admin privileges or the action was canceled.$ESC[0m"
            Write-Host "$ESC[0;33m -> Falling back to Windows Startup Folder method.$ESC[0m"
            Log-Event "WARN" "Failed to elevate. Used Fallback Startup Shortcut."
            try { & $makeStartupShortcut; Write-Host "$ESC[0;32m[+] Fallback startup shortcut created at: $startupPath$ESC[0m" }
            catch { Write-Host "$ESC[0;31m[-] Failed to create fallback shortcut.$ESC[0m" }
        }
    } elseif ($global:STARTUP_MODE -eq "2") {
        Write-Host "`n -> Creating Startup Shortcut..."
        try { & $makeStartupShortcut; Write-Host "$ESC[0;32m[+] Startup shortcut created successfully.$ESC[0m"; Log-Event "INFO" "Startup Shortcut registered." }
        catch { Write-Host "$ESC[0;31m[-] Failed to create startup shortcut.$ESC[0m" }
    } else {
        Write-Host "`n -> Skipping startup registration & ensuring clean state.$ESC[0m"
    }

    Write-Host "`n$ESC[0;33m$($q + 1). Desktop Shortcut$ESC[0m"
    $makeDesk = Read-Host "Create a desktop shortcut? (Y/n)"
    if ($makeDesk -notmatch '^[Nn]') {
        $srvFlag = switch ($global:AUTO_SRV) { "2" { "--eu" } "3" { "--both" } default { "--na" } }
        $loopFlag = if ($global:AUTO_MODE -eq "1") { "--once" } else { "--loop" }
        $deskTarget = "$TARGET_DIR\$SCRIPT_NAME"
        $deskArgs = "$srvFlag $loopFlag --desktop"
        $esoCmd = ""
        $useSteam = Read-Host "Do you launch ESO through Steam? (y/N)"
        if ($useSteam -match '^[Yy]') {
            Write-Host "$ESC[0;90m(For Steam, set ESO's Steam launch options instead; this shortcut will just run the updater.)$ESC[0m"
        } else {
            $useLauncher = Read-Host "Do you launch ESO through the ESO / Bethesda launcher only? (y/N)"
            if ($useLauncher -match '^[Yy]') {
                Write-Host "Paste the full path to your ESO launcher, for example:"
                Write-Host "  $ESC[0;35mC:\Program Files (x86)\Zenimax Online\Launcher\Bethesda.net_Launcher.exe$ESC[0m"
                Write-Host "$ESC[0;90mLeave it empty for a normal updater-only shortcut.$ESC[0m"
                $esoCmd = (Read-Host ">").Trim().Trim('"')
            }
        }
        if ($esoCmd) {
            $wrapper = "$TARGET_DIR\lttc_launch_with_eso.bat"
            $wrapperBody = @"
@echo off
set "RUNNING="
for %%P in (eso64.exe Bethesda.net_Launcher.exe eso.exe zos.exe) do tasklist /fi "imagename eq %%P" 2>nul | find /i "%%P" >nul && set "RUNNING=1"
if not defined RUNNING start "" "$esoCmd"
start "" "$deskTarget" $deskArgs
"@
            Set-Content -LiteralPath $wrapper -Value $wrapperBody -Encoding ASCII
            $deskTarget = $wrapper
            $deskArgs = ""
            Write-Host "$ESC[0;32m[+] The shortcut will start the updater and ESO together (and skip ESO if it is already running).$ESC[0m"
        }
        try {
            $WshShell = New-Object -comObject WScript.Shell
            $lnk = $WshShell.CreateShortcut("$DesktopPath\Windows Tamriel Trade Center.lnk")
            $lnk.TargetPath = $deskTarget
            $lnk.Arguments = $deskArgs
            $lnk.WorkingDirectory = "$TARGET_DIR"
            if (Test-Path $ICON_FILE) { $lnk.IconLocation = $ICON_FILE }
            $lnk.Save()
            Write-Host "$ESC[0;32m[+] Desktop shortcut created.$ESC[0m"
        } catch { Write-Host "$ESC[0;31m[-] Could not create the desktop shortcut.$ESC[0m" }
    }

    $global:SETUP_COMPLETE = $true
    save_config
    Log-Event "INFO" "Setup complete. Configuration saved. Log Mode: $LOG_MODE"

    Write-Host "`n$ESC[0;33m$($q + 1). Desktop Shortcut$ESC[0m"
    $ans = Read-Host "Create a desktop shortcut? (Y/n)"
    if ([string]::IsNullOrWhiteSpace($ans)) { $ans = "y" }
    
    $SHORTCUT_SRV_FLAG = if ($AUTO_SRV -eq "3") {"--both"} elseif ($AUTO_SRV -eq "2") {"--eu"} else {"--na"}
    $LOOP_FLAG = if ($AUTO_MODE -eq "2") {"--loop"} else {"--once"}

    if ($ans -match '^[Yy]$') {
        Log-Event "INFO" "User opted to create a desktop shortcut."
        Write-Host " -> Creating desktop icon..."
        try {
            $WshShell = New-Object -comObject WScript.Shell
            $Shortcut = $WshShell.CreateShortcut("$DesktopPath\Windows Tamriel Trade Center.lnk")
            $Shortcut.TargetPath = "$TARGET_DIR\$SCRIPT_NAME"
            $Shortcut.Arguments = "$SHORTCUT_SRV_FLAG $LOOP_FLAG --desktop"
            $Shortcut.WindowStyle = 1
            if (Test-Path $ICON_FILE) { $Shortcut.IconLocation = $ICON_FILE }
            $Shortcut.Save()
            Write-Host "$ESC[0;32m[+] Windows desktop shortcut installed.$ESC[0m"
        } catch { Write-Host "$ESC[0;31m[-] Failed to create shortcut.$ESC[0m" }
    }

    Write-Host "`n$ESC[0;92m================ SETUP COMPLETE ================$ESC[0m"
    Write-Host "To run this automatically alongside your game, copy this string into your $ESC[1mSteam Launch Options$ESC[0m:`n"
    
    $HIDE_FLAG = if ($SILENT) { "--silent" } else { "" }
    $LAUNCH_CMD = "cmd /c start `"`" `"$TARGET_DIR\$SCRIPT_NAME`" $SHORTCUT_SRV_FLAG $LOOP_FLAG $HIDE_FLAG --steam & %command%"
    Write-Host "$ESC[0;104m $LAUNCH_CMD $ESC[0m`n"
    
    Write-Host "$ESC[0;33m$($q + 2). Steam Launch Options$ESC[0m"
    Write-Host "$ESC[0;32mWould you like this script to automatically inject the Launch Command into your Steam configuration?$ESC[0m"
    Write-Host "$ESC[31m(WARNING: Steam MUST be closed to do this. We can close it for you.)$ESC[0m"
    $ans = Read-Host "Apply automatically? (Y/n)"
    if ([string]::IsNullOrWhiteSpace($ans)) { $ans = "y" }
    
    if ($ans -match '^[Yy]$') {
        Log-Event "INFO" "User opted for automatic Steam Launch Option injection."
        $pids = Get-Process "steam" -ErrorAction SilentlyContinue
        if ($pids) {
            Write-Host "$ESC[0;33m[!] Steam is running. Closing Steam to safely inject launch options...$ESC[0m"
            Stop-Process -Name "steam" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 5
        }
        
        $backupDir = Join-Path $TARGET_DIR "Backups"
        if (!(Test-Path $backupDir)) { New-Item -ItemType Directory -Force -Path $backupDir | Out-Null }
        
        $confPaths = @("${env:ProgramFiles(x86)}\Steam\userdata\*\config\localconfig.vdf", "$env:ProgramFiles\Steam\userdata\*\config\localconfig.vdf")
        $confFiles = Get-ChildItem -Path $confPaths -ErrorAction SilentlyContinue

        foreach ($conf in $confFiles) {
            $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
            $steamId = (Get-Item $conf.FullName).Directory.Parent.Name
            $backupFile = Join-Path $backupDir "localconfig_${steamId}_${timestamp}.vdf"
            Copy-Item -Path $conf.FullName -Destination $backupFile -Force
            Write-Host "$ESC[0;36m-> Backed up Steam config to: $backupFile$ESC[0m"

            Write-Host "$ESC[0;36m-> Injecting Launch Options into ESO config (AppID: 306130)...$ESC[0m"
            $text = [System.IO.File]::ReadAllText($conf.FullName)
            
            $escapedStr = $LAUNCH_CMD.Replace('\', '\\').Replace('"', '\"')
            
            if ($text -match '"306130"\s*\{') {
                $optRx = [regex]'("306130"\s*\{[^}]*?"LaunchOptions"\s*)"((?:\\"|[^"])*)"'
                if ($optRx.IsMatch($text)) {
                    $text = $optRx.Replace($text, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $m.Groups[1].Value + '"' + (Merge-LaunchOptions $m.Groups[2].Value $escapedStr) + '"' }, 1)
                } else {
                    $text = [regex]::Replace($text, '("306130"\s*\{)', "`${1}`n`t`t`t`t`"LaunchOptions`"`t`t`"$escapedStr`"")
                }
            } else {
                $text = [regex]::Replace($text, '("apps"\s*\{)', "`${1}`n`t`t`t`"306130`"`n`t`t`t{`n`t`t`t`t`"LaunchOptions`"`t`t`"$escapedStr`"`n`t`t`t}")
            }
            
            $Utf8NoBomEncoding = New-Object System.Text.UTF8Encoding $False
            [System.IO.File]::WriteAllText($conf.FullName, $text, $Utf8NoBomEncoding)
            Write-Host "$ESC[0;32m[+] Successfully injected Launch Options into Steam!$ESC[0m"
            Log-Event "INFO" "Launch options successfully merged and injected into $($conf.FullName)"
        }
        Write-Host "$ESC[0;33m[!] Restarting Steam...$ESC[0m"
        Start-Process "steam://open/main" -ErrorAction SilentlyContinue
    }
    
    $startNow = Read-Host "$ESC[38;5;212mPress Enter to start the updater now...$ESC[0m"
    $global:SILENT = $false
}

