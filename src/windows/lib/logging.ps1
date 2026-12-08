function Hide-HomePath([string]$text) {
    if (!$text -or !$env:USERPROFILE) { return $text }
    $h = $env:USERPROFILE.TrimEnd('\', '/')
    if ($h.Length -lt 4) { return $text }
    foreach ($form in @($h, $h.Replace('\', '/')) | Select-Object -Unique) {
        $text = [regex]::Replace($text, '(?<=^|[^\w.\\/~-]|\e\[[0-9;]*m)' + [regex]::Escape($form) + '(?![\w.-])', "~", [Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::Multiline)
    }
    return $text
}

function Get-ReplyExcerpt([string]$text) {
    if ([string]::IsNullOrEmpty($text)) { return "" }
    if ($text.Length -gt 600) { $text = $text.Substring(0, 600) }
    $t = ($text -creplace '[\r\n\t]', ' ') -creplace '[^\x20-\x7E]', ''
    $t = $t -creplace '"([A-Za-z_]*token|password|secret)" *: *"[^"]*"', '"$1":"(hidden)"'
    $t = ($t -creplace ' {2,}', ' ').Trim()
    if ($t.Length -gt 200) { $t = $t.Substring(0, 200) }
    return $t
}

function Log-Event($level, $message) {
    if ($level -eq "ITEM" -and $global:LOG_MODE -ne "detailed") { return }
    $clean_msg = Hide-HomePath ($message -replace "\e\[[0-9;]*m", "")
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    "[$ts] [$level] $clean_msg" | Out-File -FilePath $LOG_FILE -Append -Encoding UTF8
}

function Write-ScanItemLog([string]$src, $lines) {
    if ($global:LOG_MODE -ne "detailed") { return }
    $now = [long]$CURRENT_TIME
    foreach ($l in @($lines)) {
        if ([string]::IsNullOrWhiteSpace($l)) { continue }
        $cut = $l.IndexOf('|')
        $t = if ($cut -ge 0) { $l.Substring(0, $cut) } else { "" }
        $line = if ($cut -ge 0) { $l.Substring($cut + 1) } else { $l }
        $line = (($line -creplace '\x1b\]8;;[^\x1b]*\x1b\\', '') -creplace '\x1b\[[0-9;]*m', '').TrimStart()
        $when = ""; $tv = [long]0
        if ([long]::TryParse($t, [ref]$tv) -and $tv -gt 0 -and $now -gt 0) {
            $s = $now - $tv
            $when = if ($s -lt 3600) { "$([long][math]::Truncate($s / 60))m ago" } elseif ($s -lt 86400) { "$([long][math]::Truncate($s / 3600))h ago" } else { "$([long][math]::Truncate($s / 86400))d ago" }
            $when = "[$when] "
        }
        Log-Event "ITEM" "$src extracted: $when$line"
    }
}

function Convert-TimeStr($ts) {
    $now = [int][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $diff = $now - $ts
    if ($diff -lt 0) { $diff = 0 }
    if ($ts -eq 0) { return "Active" }
    if ($diff -lt 60) { return "$diff" + "s ago" }
    if ($diff -lt 3600) { return "$([math]::Floor($diff/60))m ago" }
    if ($diff -lt 86400) { return "$([math]::Floor($diff/3600))h ago" }
    return "$([math]::Floor($diff/86400))d ago"
}

function UIEcho($msg) {
    if (!$global:SILENT) {
        $formatted = [System.Text.RegularExpressions.Regex]::Replace($msg, '\[TS:(\d+)\]', { 
            param($m) 
            $rel = Convert-TimeStr ([int]$m.Groups[1].Value)
            return "[$ESC[90m$rel$ESC[0m]" 
        })
        $formatted = Hide-HomePath $formatted
        [Console]::WriteLine($formatted)
        [System.IO.File]::AppendAllText($UI_STATE_FILE, "$formatted`n", [System.Text.Encoding]::UTF8)
    }
}


function Get-ScriptSha256 {
    try { (Get-FileHash -LiteralPath $FULL_SCRIPT_PATH -Algorithm SHA256 -ErrorAction Stop).Hash.ToLower() } catch { "unknown" }
}

function Get-PlatformSummary {
    $v = [Environment]::OSVersion.Version
    $name = "Windows $($v.Major).$($v.Minor)"
    if ($v.Major -eq 10) { $name = if ($v.Build -ge 22000) { "Windows 11" } else { "Windows 10" } }
    $arch = if ($env:PROCESSOR_ARCHITECTURE) { $env:PROCESSOR_ARCHITECTURE } else { "unknown CPU" }
    $sha = if ("$global:SCRIPT_SHA256") { $global:SCRIPT_SHA256 } else { Get-ScriptSha256 }
    "Version: $APP_VERSION (Windows script) | Platform: $name (build $($v.Build)), $arch, PowerShell $($PSVersionTable.PSVersion) | SHA-256: $sha"
}

function Get-SettingsSummary {
    $srv = switch ("$AUTO_SRV") { "2" { "EU" } "3" { "NA + EU" } default { "NA" } }
    $mode = if ("$AUTO_MODE" -eq "1") { "run once" } else { "loop every 60 minutes" }
    $found = @(@("TamrielTradeCentre", "HarvestMap", "HarvestMapData", "LibEsoHubPrices") | Where-Object { Test-Path -LiteralPath (Join-Path "$ADDON_DIR" $_) })
    $lua = Join-Path "$SAVED_VAR_DIR" "TamrielTradeCentre.lua"
    $saved = if (Test-Path -LiteralPath $lua) { (Get-Item -LiteralPath $lua).LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") } else { "not found" }
    $local = if ($global:ENABLE_LOCAL_MODE) { "on" } else { "off" }
    $display = if ($global:ENABLE_DISPLAY -eq $false) { "off" } else { "on" }
    $foundText = if ($found.Count) { $found -join ", " } else { "none" }
    return @(
        "Settings: servers $srv | $mode | local mode $local | terminal display $display | log $($global:LOG_MODE)",
        "AddOns folder: $ADDON_DIR | Found: $foundText",
        "TamrielTradeCentre.lua last saved: $saved"
    )
}
