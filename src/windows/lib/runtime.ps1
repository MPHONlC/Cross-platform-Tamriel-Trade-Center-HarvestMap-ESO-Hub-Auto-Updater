$TTC_DOMAIN = if ($AUTO_SRV -eq "1") {"us.tamrieltradecentre.com"} else {"eu.tamrieltradecentre.com"}
$SAVED_VAR_DIR = (Get-Item $ADDON_DIR).Parent.FullName + "\SavedVariables"
Auto-Repair-Database
$TEMP_DIR = "$TEMP_DIR_ROOT\Downloads"
$OLD_TEMP_DIR = "$env:USERPROFILE\Downloads\Windows_Tamriel_Trade_Center_Temp"
if (Test-Path -LiteralPath $OLD_TEMP_DIR) { Remove-Item -LiteralPath $OLD_TEMP_DIR -Recurse -Force -ErrorAction SilentlyContinue }
$HM_USER_AGENT = "HarvestMapClient/1.0.0"

$LAUNCH_METHOD = "Terminal / .bat File"
if ($global:IS_STEAM_LAUNCH) { $LAUNCH_METHOD = "Steam Launch Options" }
elseif ($global:IS_DESKTOP) { $LAUNCH_METHOD = "Desktop Shortcut" }
elseif ($global:IS_TASK) { $LAUNCH_METHOD = "Background Task" }
Log-Event "INFO" "========================================================="
Log-Event "INFO" "Script Initiated via: $LAUNCH_METHOD"
$global:SCRIPT_SHA256 = Get-ScriptSha256
Log-Event "INFO" (Get-PlatformSummary)
foreach ($settingsLine in (Get-SettingsSummary)) { Log-Event "INFO" $settingsLine }

