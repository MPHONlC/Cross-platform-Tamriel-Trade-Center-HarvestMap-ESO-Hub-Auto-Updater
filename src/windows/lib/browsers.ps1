$global:BROWSER_FIREFOX = 160
$global:BROWSER_CHROME = 159
$global:BROWSER_EDGE = 158
$BROWSER_EVERY = 604800
$BROWSER_FILE = if ($env:BROWSER_FILE) { $env:BROWSER_FILE } else { Join-Path $TARGET_DIR "wttc_browsers.txt" }
$FIREFOX_FEED = if ($env:LTTC_FIREFOX_FEED) { $env:LTTC_FIREFOX_FEED } else { "https://product-details.mozilla.org/1.0/firefox_versions.json" }
$CHROME_FEED = if ($env:LTTC_CHROME_FEED) { $env:LTTC_CHROME_FEED } else { "https://versionhistory.googleapis.com/v1/chrome/platforms/win/channels/stable/versions?pageSize=1" }
$EDGE_FEED = if ($env:LTTC_EDGE_FEED) { $env:LTTC_EDGE_FEED } else { "https://edgeupdates.microsoft.com/api/products" }

function Get-BrowserKeep($got, [int]$floor) {
    $n = 0
    if (-not [int]::TryParse("$got", [ref]$n)) { return $floor }
    if ($n -ge $floor -and $n -lt ($floor + 100)) { return $n }
    return $floor
}

function Get-BrowserFeed([string]$url, [int]$secs) {
    return ((& curl.exe -s -m $secs --url $url 2>$null) -join "`n")
}

function Update-BrowserVersions {
    $ff = ""; $ch = ""; $ed = ""
    $m = [regex]::Match((Get-BrowserFeed $FIREFOX_FEED 15), '"LATEST_FIREFOX_VERSION" *: *"([0-9]+)')
    if ($m.Success) { $ff = $m.Groups[1].Value }
    $m = [regex]::Match((Get-BrowserFeed $CHROME_FEED 15), '"version" *: *"([0-9]+)')
    if ($m.Success) { $ch = $m.Groups[1].Value }
    $edge = Get-BrowserFeed $EDGE_FEED 20
    $stable = @($edge -split '\{"Product":' | Where-Object { $_.StartsWith('"Stable"') }) | Select-Object -First 1
    if ($stable) {
        $majors = @([regex]::Matches($stable, '"ProductVersion":"([0-9]+)') | ForEach-Object { [int]$_.Groups[1].Value })
        if ($majors.Count -gt 0) { $ed = "$(($majors | Measure-Object -Maximum).Maximum)" }
    }
    if (-not ($ff -or $ch -or $ed)) { return $false }
    $global:BROWSER_FIREFOX = Get-BrowserKeep $ff $global:BROWSER_FIREFOX
    $global:BROWSER_CHROME = Get-BrowserKeep $ch $global:BROWSER_CHROME
    $global:BROWSER_EDGE = Get-BrowserKeep $ed $global:BROWSER_EDGE
    $said = { param($v) if ($v) { $v } else { "no answer" } }
    Log-Event "INFO" "Browser versions checked: Firefox $(& $said $ff), Chrome $(& $said $ch), Edge $(& $said $ed); using Firefox $global:BROWSER_FIREFOX, Chrome $global:BROWSER_CHROME, Edge $global:BROWSER_EDGE."
    return $true
}

function Read-BrowserVersions {
    $now = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $checked = [long]0
    if (Test-Path -LiteralPath $BROWSER_FILE) {
        foreach ($line in [IO.File]::ReadAllLines($BROWSER_FILE)) {
            $k, $v = $line.Split('=', 2)
            switch ($k) {
                "checked" { [void][long]::TryParse("$v", [ref]$checked) }
                "firefox" { $global:BROWSER_FIREFOX = Get-BrowserKeep $v $global:BROWSER_FIREFOX }
                "chrome" { $global:BROWSER_CHROME = Get-BrowserKeep $v $global:BROWSER_CHROME }
                "edge" { $global:BROWSER_EDGE = Get-BrowserKeep $v $global:BROWSER_EDGE }
            }
        }
    }
    if ($checked -le $now -and ($now - $checked) -lt $BROWSER_EVERY) { return }
    if (Update-BrowserVersions) {
        $checked = $now
    } else {
        $checked = $now - $BROWSER_EVERY + 86400
        Log-Event "WARN" "Browser versions could not be checked; using Firefox $global:BROWSER_FIREFOX, Chrome $global:BROWSER_CHROME, Edge $global:BROWSER_EDGE and trying again in a day."
    }
    try {
        [IO.File]::WriteAllText($BROWSER_FILE, "checked=$checked`nfirefox=$global:BROWSER_FIREFOX`nchrome=$global:BROWSER_CHROME`nedge=$global:BROWSER_EDGE`n")
    } catch {}
}

function Get-BrowserUa([string]$browser, [string]$os) {
    $plat = switch ($os) {
        "windows" { "Windows NT 10.0; Win64; x64" }
        "mac" { if ($browser -eq "firefox") { "Macintosh; Intel Mac OS X 10.15" } else { "Macintosh; Intel Mac OS X 10_15_7" } }
        default { "X11; Linux x86_64" }
    }
    switch ($browser) {
        "firefox" { return "Mozilla/5.0 ($plat; rv:$global:BROWSER_FIREFOX.0) Gecko/20100101 Firefox/$global:BROWSER_FIREFOX.0" }
        "edge" { return "Mozilla/5.0 ($plat) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/$global:BROWSER_EDGE.0.0.0 Safari/537.36 Edg/$global:BROWSER_EDGE.0.0.0" }
        default { return "Mozilla/5.0 ($plat) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/$global:BROWSER_CHROME.0.0.0 Safari/537.36" }
    }
}

function Get-BrowserPool {
    $pool = New-Object System.Collections.Generic.List[string]
    foreach ($b in @("firefox", "chrome", "edge")) {
        foreach ($o in @("windows", "mac", "linux")) { $pool.Add((Get-BrowserUa $b $o)) }
    }
    return [string[]]$pool
}

function Get-BrowserInstalled {
    $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA) | Where-Object { $_ }
    foreach ($pair in @(@("Mozilla Firefox\firefox.exe", "firefox"), @("Google\Chrome\Application\chrome.exe", "chrome"), @("Chromium\Application\chrome.exe", "chrome"))) {
        foreach ($r in $roots) { if (Test-Path -LiteralPath (Join-Path $r $pair[0])) { return $pair[1] } }
    }
    return "edge"
}

function Get-BrowserLocalUa {
    Read-BrowserVersions
    return (Get-BrowserUa (Get-BrowserInstalled) "windows")
}
