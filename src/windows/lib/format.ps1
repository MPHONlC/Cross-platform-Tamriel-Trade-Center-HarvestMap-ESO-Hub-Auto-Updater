function Get-VersionDiff($old, $new) {
    $old = "$old"; $new = "$new"
    $no = $old.Length; $nn = $new.Length; $min = [Math]::Min($no, $nn)
    $pre = 0; while ($pre -lt $min -and $old[$pre] -ceq $new[$pre]) { $pre++ }
    $suf = 0; while ($suf -lt ($min - $pre) -and $old[$no - 1 - $suf] -ceq $new[$nn - 1 - $suf]) { $suf++ }
    $opre = $old.Substring(0, $pre)
    $omid = $old.Substring($pre, $no - $pre - $suf)
    $osuf = $old.Substring($no - $suf)
    $nmid = $new.Substring($pre, $nn - $pre - $suf)
    return "$ESC[0m$opre$ESC[31m$omid$ESC[0m$osuf $ESC[90m->$ESC[0m $ESC[0m$opre$ESC[92m$nmid$ESC[0m$osuf"
}

function Get-AgeShort($s) {
    $s = [long]$s; if ($s -lt 0) { $s = 0 }
    if ($s -ge 86400) { return "$([long][math]::Floor($s / 86400))d $([long][math]::Floor(($s % 86400) / 3600))h" }
    elseif ($s -ge 3600) { return "$([long][math]::Floor($s / 3600))h $([long][math]::Floor(($s % 3600) / 60))m" }
    elseif ($s -ge 60) { return "$([long][math]::Floor($s / 60))m" }
    else { return "${s}s" }
}

function Get-SizeHuman($b) {
    $b = [long]$b
    if ($b -ge 1048576) { return "$([long][math]::Floor($b / 1048576)).$([long][math]::Floor(($b % 1048576) * 10 / 1048576)) MB" }
    elseif ($b -ge 1024) { return "$([long][math]::Floor($b / 1024)).$([long][math]::Floor(($b % 1024) * 10 / 1024)) KB" }
    else { return "$b B" }
}

function Get-HistoryUidCount($path) {
    if (!$path -or !(Test-Path -LiteralPath $path)) { return 0 }
    $seen = @{}; $c = 0
    foreach ($line in [System.IO.File]::ReadAllLines($path)) {
        $f = $line.Split('|')
        if ($f[0] -ne "HISTORY") { continue }
        $nf = $f.Length
        $src = if ($f[$nf - 1] -match '^[0-9]+$') { $f[$nf - 2] } else { $f[$nf - 1] }
        if ($src -match '^(Unknown|\[Unknown\])$' -or $src -eq "") { $src = "TTC" }
        $u = "$($f[5])|$($f[2])|$($f[3])|$($f[4])|$src"
        if (!$seen.ContainsKey($u)) { $seen[$u] = 1; $c++ }
    }
    return $c
}

function Get-StatusClock { return (Get-Date -Format 'HH:mm') }

function Get-StatusColor([string]$s) {
    if ($s -match "Failed|Error|Blocked") { return "$ESC[31m" }
    if ($s -match "Cooldown|Rate Limit|^Skipped|Skipped\)$|^Out-of-date$") { return "$ESC[33m" }
    return "$ESC[92m"
}

function Show-StatusLine([string]$name, [string]$status) {
    $parts = @($status -split ', ' | ForEach-Object { "$(Get-StatusColor $_)$_" })
    UIEcho " ${name}: $($parts -join "$ESC[0m, ")$ESC[0m $ESC[90m($(Get-StatusClock))$ESC[0m`n"
}

function Format-SentLines($lines, [long]$now) {
    $out = New-Object System.Collections.Generic.List[string]
    $i = 0
    $ordered = @(@($lines) | ForEach-Object { $k = 0L; [void][long]::TryParse(("$_" -split "`t", 2)[0], [ref]$k); [pscustomobject]@{ T = $k; I = $i++; L = "$_" } } | Sort-Object T, I | ForEach-Object { $_.L })
    foreach ($l in $ordered) {
        $p = "$l" -split "`t", 3
        if ($p.Count -lt 3) { continue }
        $t = 0L; if (-not [long]::TryParse($p[0], [ref]$t)) { continue }
        $s = $now - $t
        $ago = if ($s -lt 60) { "now" } else { Get-TTCAgo $s }
        $out.Add(" $ESC[90m[$($p[1]) last seen $(Get-TTCClock $t), $ago]$ESC[0m$($p[2])")
    }
    return $out.ToArray()
}

function Add-LiveSent($lines) {
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $map = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal)
    $order = New-Object System.Collections.Generic.List[string]
    foreach ($l in (@($global:LIVE_SENT) + @($lines))) {
        $p = "$l" -split "`t", 3
        if ($p.Count -lt 3) { continue }
        $t = 0L; if (-not [long]::TryParse($p[0], [ref]$t)) { continue }
        if ($p[2].IndexOf("Listing sent") -lt 0 -or ($now - $t) -ge 86400) { continue }
        $k = "$($p[1])`t$($p[2])"
        if (-not $map.ContainsKey($k)) { $order.Add($k); $map[$k] = $t } elseif ($t -gt $map[$k]) { $map[$k] = $t }
    }
    $global:LIVE_SENT = @($order | Sort-Object { -$map[$_] } | ForEach-Object { "$($map[$_])`t$_" })
    $global:LIVE_ROWS = 0
}

function Show-LiveSent {
    if (-not $global:LIVE_SENT -or @($global:LIVE_SENT).Count -eq 0) { return }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $minute = [long][math]::Floor($now / 60)
    if ($global:LIVE_ROWS -gt 0 -and $minute -eq $global:LIVE_MIN) { return }
    $global:LIVE_MIN = $minute
    $cols = 80; $height = 24
    try { $cols = [Console]::WindowWidth; $height = [Console]::WindowHeight } catch {}
    if ($cols -le 0) { $cols = 80 }
    if ($height -le 0) { $height = 24 }
    $max = [math]::Max(3, [math]::Min(15, $height - 6))
    $keep = @($global:LIVE_SENT | Where-Object { ($now - [long](("$_" -split "`t")[0])) -lt 86400 } | Select-Object -First $max)
    if ($keep.Count -eq 0) { return }
    $block = @(" $ESC[0;36mLast seen, live (match it with Last Seen on TTC and ESO-Hub):$ESC[0m") + @(Format-SentLines $keep $now)
    $n = 0
    foreach ($b in $block) {
        $plain = [regex]::Replace($b, "$ESC\]8;;[^$ESC]*$ESC\\|$ESC\[[0-9;]*[A-Za-z]", "")
        $n += [math]::Max(1, [math]::Ceiling($plain.Length / $cols))
    }
    if ($global:LIVE_ROWS -gt 0) { [Console]::Write("`r$ESC[$($global:LIVE_ROWS)A") }
    [Console]::Write("`r$ESC[0J")
    foreach ($b in $block) { [Console]::Write("$b`n") }
    $global:LIVE_ROWS = $n
}
