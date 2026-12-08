$TTC_BATCH_SIZE = 100
$TTC_CHECK_EVERY = 7200
$TTC_WEB_CLIENT_VERSION = "3.1.0.0"

function Get-TTCMethodKey([string]$m = "") {
    if (-not $m) { $m = "$global:TTC_UPLOAD_METHOD" }
    if ($m -eq "clientexe") { return "clientexe" }
    return "webclient"
}

function Get-TTCMethodName([string]$m = "") {
    if ((Get-TTCMethodKey $m) -eq "webclient") { return "WebClient (Listings)" }
    return "Client.exe (HTTP/1.1 + Guild Sales)"
}

function Get-TTCMethodOther([string]$m = "") {
    if ((Get-TTCMethodKey $m) -eq "webclient") { return "clientexe" }
    return "webclient"
}

function Get-TTCStepName([string]$step) {
    if ($step -eq "webclient_ua") { return "$(Get-TTCMethodName webclient) with a browser User-Agent" }
    return (Get-TTCMethodName $step)
}

function Get-TTCWebBrowserUa {
    return (Get-BrowserLocalUa)
}

function Set-TTCBlock([string]$code) {
    if (@("400", "401", "403", "406") -contains $code) { $global:TTC_WEB_BLOCKED = $true }
}

function Get-TTCPriceTableVersion([string]$path) {
    if (Test-Path -LiteralPath $path) {
        foreach ($l in (Get-Content -LiteralPath $path -TotalCount 2)) {
            if ($l -match '(?i)^--Version[ \t]*=[ \t]*([0-9]+)') { return $matches[1] }
        }
    }
    return "0"
}

function Get-TTCClientId {
    if ([string]::IsNullOrEmpty($global:TTC_CLIENT_ID)) {
        $global:TTC_CLIENT_ID = [guid]::NewGuid().ToString()
        $global:CONFIG_CHANGED = $true
    }
    return $global:TTC_CLIENT_ID
}

function ConvertFrom-TTCKey([string]$s) {
    $s = $s.Trim().TrimStart('[').TrimEnd(']')
    if ($s.Length -ge 2 -and $s.StartsWith('"') -and $s.EndsWith('"')) { $s = $s.Substring(1, $s.Length - 2) }
    return $s
}

function Add-TTCJson([string]$json, [string]$name, $value) {
    if ([string]::IsNullOrEmpty($value) -or $value -eq "nil") { return $json }
    $sep = if ($json -eq "") { "" } else { "," }
    return "$json$sep`"$name`":$value"
}

function Get-TTCList($table) {
    $nums = @($table.Keys | Where-Object { $_ -like '#*' } | ForEach-Object { [double]$table[$_] } | Sort-Object)
    return "[" + (($nums | ForEach-Object { $_.ToString([Globalization.CultureInfo]::InvariantCulture) }) -join ",") + "]"
}

function Get-TTCNullable($v) { $v = "$v".Replace('"', ''); if ($v -eq "" -or $v -eq "nil") { return "null" }; return $v }

function Get-TTCZero($v) { $v = "$v".Replace('"', ''); if ($v -eq "" -or $v -eq "nil") { return "0" }; return $v }

function Get-TTCJsonText([string]$s) { return '"' + $s.Replace('/', '\/') + '"' }

function Get-TTCJsonLink($v) {
    $v = "$v"
    if ($v -eq "" -or $v -eq "nil") { return "null" }
    if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
    return Get-TTCJsonText $v
}

function Get-TTCClientItemJson($t) {
    $j = Add-TTCJson "" "Category2IDOverWrite" ("$($t['Category2IDOverWrite'])".Replace('"', ''))
    if ($j) { $j += "," }
    $j += "`"ID`":$(Get-TTCNullable $t['ID']),`"ItemLink`":$(Get-TTCJsonLink $t['ItemLink']),`"LevelTotal`":$(Get-TTCZero $t['Level'])"
    $j = Add-TTCJson $j "MasterWritInfo" $t['MasterWritInfo']
    $j = Add-TTCJson $j "PotionEffectIDs" $t['PotionEffects']
    $j += ",`"QualityID`":$(Get-TTCZero $t['QualityID'])"
    $j = Add-TTCJson $j "TraitID" ("$($t['TraitID'])".Replace('"', ''))
    return "{$j,`"UID`":$(Get-TTCZero $t['UID'])}"
}

function Get-TTCWebItemJson($t) {
    $j = ""
    foreach ($p in @(@("ID", "ID"), @("UID", "UID"), @("QualityID", "QualityID"), @("Category2IDOverWrite", "Category2IDOverWrite"),
                     @("TraitID", "TraitID"), @("LevelTotal", "Level"), @("PotionEffectIDs", "PotionEffects"))) {
        $j = Add-TTCJson $j $p[0] "$($t[$p[1]])"
    }
    $mw = if ($t['MasterWritInfoWeb']) { $t['MasterWritInfoWeb'] } else { "null" }
    return "{" + (Add-TTCJson $j "MasterWritInfo" $mw) + "}"
}

function Get-TTCWebOrder($batch) {
    $list = New-Object System.Collections.Generic.List[object]
    $i = 0
    foreach ($e in $batch) { $e.Order = $i++; $list.Add($e) }
    $cmp = [Comparison[object]]{
        param($x, $y)
        $c = [string]::CompareOrdinal($x.Player.ToLowerInvariant(), $y.Player.ToLowerInvariant()); if ($c) { return $c }
        $c = [string]::CompareOrdinal($y.Player, $x.Player); if ($c) { return $c }
        foreach ($k in @("ItemId", "Amount", "Price", "Expire", "Gid", "Order")) { $c = ([long]$x[$k]).CompareTo([long]$y[$k]); if ($c) { return $c } }
        return 0
    }
    $list.Sort($cmp)
    return ,$list
}

function Read-TTCUpload([string]$path, [string]$region, [long]$now, [string]$cache, [string]$saleCache = "", [string]$shape = "client") {
    $web = ($shape -eq "web")
    $sent = @{}
    if ($cache -and (Test-Path -LiteralPath $cache)) {
        foreach ($l in [IO.File]::ReadLines($cache)) { $p = $l.Split("`t"); if ($p.Count -ge 3 -and $p[0] -ne "" -and [long]("0" + $p[2]) -ge $now - 86400) { $d = [long]("0" + $p[1]); if (-not $sent.ContainsKey($p[0]) -or $d -gt $sent[$p[0]]) { $sent[$p[0]] = $d } } }
    }
    $saleSent = @{}
    if ($saleCache -and (Test-Path -LiteralPath $saleCache)) {
        foreach ($l in [IO.File]::ReadLines($saleCache)) { $p = $l.Split("`t"); if ($p[0] -ne "" -and $p.Count -ge 3 -and [long]("0" + $p[2]) -ge $now - 86400) { $saleSent[$p[0]] = $true } }
    }
    $stack = New-Object System.Collections.Generic.List[string]
    $tables = New-Object System.Collections.Generic.List[hashtable]
    $pending = ""
    $self = New-Object System.Collections.Generic.List[object]
    $auto = New-Object System.Collections.Generic.List[object]
    $saleRows = New-Object System.Collections.Generic.List[object]
    $guildInfo = @{}; $autoGuild = @{}; $saleGuild = @{}; $settings = @{}; $accounts = @{}
    $dataKey = "${region}Data"

    foreach ($raw in [IO.File]::ReadLines($path)) {
        $t = $raw.Trim()
        if ($t -eq "{") { $stack.Add($pending); $tables.Add(@{}); $pending = ""; continue }
        if ($t -eq "}" -or $t -eq "},") {
            $d = $stack.Count
            $key = $stack[$d - 1]; $tbl = $tables[$d - 1]
            $s = { param($i) if ($stack.Count -gt $i) { $stack[$i] } else { "" } }
            if ($d -ge 2 -and ($key -eq "PotionEffects" -or $key -eq "RequiredPotionEffectIDs")) {
                $tables[$d - 2][$key] = Get-TTCList $tbl
            } elseif ($key -eq "MasterWritInfo") {
                $j = ""
                foreach ($k in @("NumVoucher", "RequiredItemID", "RequiredPotionEffectIDs", "RequiredQualityID", "RequiredSetID", "RequiredStyleID", "RequiredTraitID")) {
                    $v = "$($tbl[$k])"
                    if ($k -ne "RequiredPotionEffectIDs") { $v = $v.Replace('"', '') }
                    $j = Add-TTCJson $j $k $v
                }
                $tables[$d - 2]["MasterWritInfo"] = "{$j}"
                $j = ""
                foreach ($k in @("RequiredItemID", "RequiredQualityID", "RequiredTraitID", "RequiredSetID", "RequiredStyleID", "RequiredPotionEffectIDs", "NumVoucher")) {
                    $j = Add-TTCJson $j $k "$($tbl[$k])"
                }
                $tables[$d - 2]["MasterWritInfoWeb"] = "{$j}"
            } elseif ($d -eq 9 -and (& $s 4) -eq $dataKey -and (& $s 5) -eq "Guilds" -and (& $s 7) -eq "Entries") {
                $self.Add(@{ Acct = $stack[2]; Guild = $stack[6]; Table = $tbl })
            } elseif ($d -eq 7 -and (& $s 4) -eq $dataKey -and (& $s 5) -eq "Guilds") {
                $guildInfo["$($stack[2])`t$($stack[6])"] = $tbl
            } elseif ($d -eq 11 -and (& $s 4) -eq $dataKey -and (& $s 5) -eq "AutoRecordEntries" -and (& $s 8) -eq "PlayerListings") {
                $auto.Add(@{ Acct = $stack[2]; Guild = $stack[7]; Player = $stack[9]; Table = $tbl })
            } elseif ($d -eq 8 -and (& $s 4) -eq $dataKey -and (& $s 5) -eq "AutoRecordEntries" -and (& $s 6) -eq "Guilds") {
                $autoGuild["$($stack[2])`t$($stack[7])"] = $tbl
            } elseif ($d -eq 11 -and (& $s 4) -eq $dataKey -and (& $s 5) -eq "SaleHistoryEntries" -and (& $s 8) -eq "PlayerListings") {
                $saleRows.Add(@{ Acct = $stack[2]; Guild = $stack[7]; Player = $stack[9]; Table = $tbl })
            } elseif ($d -eq 8 -and (& $s 4) -eq $dataKey -and (& $s 5) -eq "SaleHistoryEntries" -and (& $s 6) -eq "Guilds") {
                $saleGuild["$($stack[2])`t$($stack[7])"] = $tbl
            } elseif ($d -eq 5 -and $key -eq "Settings") {
                $settings[$stack[2]] = $tbl
            } elseif ($d -eq 4 -and $key -eq '$AccountWide') {
                $accounts[$stack[2]] = $tbl
            }
            $stack.RemoveAt($d - 1); $tables.RemoveAt($d - 1)
            continue
        }
        $eq = $t.IndexOf("=")
        if ($eq -lt 0) { continue }
        $k = ConvertFrom-TTCKey $t.Substring(0, $eq)
        $v = $t.Substring($eq + 1).Trim().TrimEnd(',').Trim()
        if ($v -eq "") { $pending = $k; continue }
        if ($k -match '^\d+$') { $k = "#$k" }
        if ($tables.Count -gt 0) { $tables[$tables.Count - 1][$k] = $v }
    }

    $best = @{}; $noId = New-Object System.Collections.Generic.List[string]; $kiosks = @{}; $culture = ""
    $seen = @{ Newest = [long]0; seen = [long]0; own = [long]0; sale = [long]0 }
    $stat = @{}
    $skip = { param($cat, $why) $stat["$cat`t$why"] = 1 + [long]$stat["$cat`t$why"] }
    $keep = {
        param($cat, $guild, $player, $tbl, $discover, $expire, $kiosk)
        if ([string]::IsNullOrEmpty($discover) -or [string]::IsNullOrEmpty($expire)) { & $skip $cat "notime"; return }
        $dv = [long][double]$discover; $ev = [long][double]$expire
        if ($dv -le $now -and $dv -gt $seen.Newest) { $seen.Newest = $dv }
        if ($dv -le $now -and $dv -gt $seen[$cat]) { $seen[$cat] = $dv }
        $uid = "$($tbl['UID'])".Replace('"', '')
        if ($uid -eq "" -or $uid -eq "0") { & $skip $cat "uid"; return }
        if ($dv -gt $now) { & $skip $cat "future"; return }
        if ($now -gt $ev) { & $skip $cat "expired"; return }
        if ($now - $dv -gt 21600) { & $skip $cat "old"; return }
        if ($sent.ContainsKey($uid) -and $sent[$uid] -ge $dv) { & $skip $cat "sent"; return }
        if ((Get-TTCNullable $tbl['ID']) -eq "null") {
            $link = "$($tbl['ItemLink'])".Replace('"', '')
            if ($link -ne "" -and $link -ne "nil") { $noId.Add($link) }
            & $skip $cat "noid"; return
        }
        $show = ""
        if ($web) {
            $show = "{`"DiscoverUnixTime`":$dv,`"ExpireUnixTime`":$ev,`"GuildID`":@@"
            if (-not [string]::IsNullOrEmpty($kiosk)) { $show += ",`"GuildKioskLocationID`":$kiosk" }
            $show += ",`"PlayerID`":$(Get-TTCJsonText $player),`"TradeAsset`":{`"Amount`":$(Get-TTCZero $tbl['Amount'])," +
                "`"Item`":$(Get-TTCClientItemJson $tbl),`"TotalPrice`":$(Get-TTCZero $tbl['TotalPrice'])}}"
            $json = "{`"TradeAsset`":{`"Amount`":$(Get-TTCZero $tbl['Amount']),`"TotalPrice`":$(Get-TTCZero $tbl['TotalPrice']),`"Item`":$(Get-TTCWebItemJson $tbl)}," +
                "`"PlayerID`":$(Get-TTCJsonText $player),`"GuildID`":@@"
            if (-not [string]::IsNullOrEmpty($kiosk)) { $json += ",`"GuildKioskLocationID`":$kiosk" }
            $json += ",`"DiscoverUnixTime`":$dv,`"ExpireUnixTime`":$ev}"
        } else {
            $json = "{`"DiscoverUnixTime`":$dv,`"ExpireUnixTime`":$ev,`"GuildID`":@@"
            if (-not [string]::IsNullOrEmpty($kiosk)) { $json += ",`"GuildKioskLocationID`":$kiosk" }
            $json += ",`"PlayerID`":$(Get-TTCJsonText $player),`"TradeAsset`":{`"Amount`":$(Get-TTCZero $tbl['Amount'])," +
                "`"Item`":$(Get-TTCClientItemJson $tbl),`"TotalPrice`":$(Get-TTCZero $tbl['TotalPrice'])}}"
        }
        if ($best.ContainsKey($uid) -and $best[$uid].Discover -ge $dv) { & $skip $cat "dupe"; return }
        if ($best.ContainsKey($uid)) { & $skip $best[$uid].Cat "dupe" }
        $best[$uid] = @{ Discover = $dv; Guild = $guild; Json = $json; Show = $show; Uid = $uid; Cat = $cat; Player = "$player"; ItemId = [long][double](Get-TTCZero $tbl['ID'])
                         Amount = [long][double](Get-TTCZero $tbl['Amount']); Price = [long][double](Get-TTCZero $tbl['TotalPrice']); Expire = $ev }
    }
    $sales = New-Object System.Collections.Generic.List[object]; $saleSeen = @{}
    $keepSale = {
        param($e, $kiosk)
        $tbl = $e.Table
        $tv = [long][double](Get-TTCZero $tbl["SaleTime"])
        if ($tv -le $now -and $tv -gt $seen.sale) { $seen.sale = $tv }
        $uid = Get-TTCZero $tbl["UID"]
        if ($uid -eq "" -or $uid -eq "0") { & $skip "sale" "uid"; return }
        if ($tv -gt $now) { & $skip "sale" "future"; return }
        if ($now - $tv -gt 86400) { & $skip "sale" "old"; return }
        if ($saleSent.ContainsKey($uid)) { & $skip "sale" "sent"; return }
        if ((Get-TTCNullable $tbl["ID"]) -eq "null") { & $skip "sale" "noid"; return }
        if ($saleSeen.ContainsKey($uid)) { & $skip "sale" "dupe"; return }
        $saleSeen[$uid] = $true
        & $skip "sale" "ready"
        $json = "{`"GuildID`":@@,`"GuildKioskLocationID`":$kiosk,`"PlayerID`":$(Get-TTCJsonText $e.Player),`"SaleUnixTime`":$tv," +
            "`"TradeAsset`":{`"Amount`":$(Get-TTCZero $tbl['Amount']),`"Item`":$(Get-TTCClientItemJson $tbl),`"TotalPrice`":$(Get-TTCZero $tbl['TotalPrice'])}}"
        $sales.Add(@{ Guild = $e.Guild; Json = $json; Uid = $uid; Time = $tv })
    }

    $needGuild = @{}; $kioskAt = @{}
    foreach ($acct in $accounts.Keys) {
        $info = $accounts[$acct]
        $version = [double]("0" + "$($info['ActualVersion'])")
        $old = if ($web) { $version -lt 7 } else { $version -lt 10 }
        if ($culture -eq "" -and -not $old) { $culture = "$($info['ClientCulture'])".Trim('"') }
        $set = $settings[$acct]
        $autoOn = [bool]($set -and $set["EnableAutoRecordStoreEntries"] -eq "true")
        $selfOn = [bool]($set -and $set["EnableSelfEntriesUpload"] -eq "true")
        if (-not $old) {
            foreach ($k in @($autoGuild.Keys)) {
                $p = $k.Split("`t")
                if ($p[0] -ne $acct -or -not $autoOn) { continue }
                $needGuild[$p[1]] = $true
                $g = $autoGuild[$k]
                $at = [double]("0" + "$($g['LastUpdate'])")
                if (-not $kioskAt.ContainsKey($p[1]) -or $at -gt $kioskAt[$p[1]]) { $kioskAt[$p[1]] = $at; $kiosks[$p[1]] = @($g["KioskLocationID"], $g["LastUpdate"]) }
            }
            foreach ($k in @($guildInfo.Keys)) { $p = $k.Split("`t"); if ($p[0] -eq $acct -and $selfOn) { $needGuild[$p[1]] = $true } }
            if (-not $web) { foreach ($k in @($saleGuild.Keys)) { $p = $k.Split("`t"); if ($p[0] -eq $acct) { $needGuild[$p[1]] = $true } } }
        }
        foreach ($e in $auto) {
            if ($e.Acct -ne $acct) { continue }
            & $skip "seen" "total"
            $g = $autoGuild["$acct`t$($e.Guild)"]
            if ($old) { & $skip "seen" "version" }
            elseif (-not $autoOn) { & $skip "seen" "off" }
            elseif (-not $g -or [string]::IsNullOrEmpty($g["KioskLocationID"])) { & $skip "seen" "notrader" }
            else { & $keep "seen" $e.Guild $e.Player $e.Table $e.Table["DiscoverTime"] $e.Table["ExpireTime"] $g["KioskLocationID"] }
        }
        foreach ($e in $self) {
            if ($e.Acct -ne $acct) { continue }
            & $skip "own" "total"
            if ($old) { & $skip "own" "version"; continue }
            if (-not $selfOn) { & $skip "own" "off"; continue }
            $g = $guildInfo["$acct`t$($e.Guild)"]
            $kiosk = if ($g) { $g["KioskLocationID"] } else { "" }
            if ([string]::IsNullOrEmpty($kiosk)) { & $skip "own" "notrader"; continue }
            $scan = $g["LastFullScan"]
            $expire = if ($scan) { [string]([long][double]$scan + 604800) } else { "" }
            & $keep "own" $e.Guild $acct $e.Table $scan $expire $kiosk
        }
        foreach ($e in $saleRows) {
            if ($web -or $e.Acct -ne $acct) { continue }
            & $skip "sale" "total"
            $g = $saleGuild["$acct`t$($e.Guild)"]
            if ($old) { & $skip "sale" "version" }
            elseif (-not $g -or [string]::IsNullOrEmpty($g["KioskLocationID"])) { & $skip "sale" "notrader" }
            else { & $keepSale $e $g["KioskLocationID"] }
        }
    }
    foreach ($e in $best.Values) { & $skip $e.Cat "ready" }
    $newest = @{}
    foreach ($c in @("seen", "own", "sale")) { if ($seen[$c] -gt 0) { $newest[$c] = $seen[$c] } }
    return @{ Entries = @($best.Values); Sales = $sales; NoId = $noId; Kiosks = $kiosks; Culture = $culture; Newest = $seen.Newest
              Stats = $stat; CatNewest = $newest; NeedGuild = @($needGuild.Keys) }
}

function Get-TTCHttpReason([int]$rc, [string]$code, [string]$headers) {
    if ($rc -eq 6) { return "couldn't find the server (DNS)" }
    if ($rc -eq 7) { return "couldn't connect to the server" }
    if ($rc -eq 28) { return "no answer within the time limit" }
    if ($rc -eq 35 -or $rc -eq 60) { return "secure connection failed (TLS or certificate)" }
    if ($rc -ne 0) { return "connection error (curl $rc)" }
    if ($code -eq "403" -and $headers -and (Test-Path -LiteralPath $headers) -and (Select-String -LiteralPath $headers -Pattern '^cf-mitigated:' -Quiet)) {
        return "TTC's Cloudflare check blocked it (HTTP 403)"
    }
    if (-not $code) { $code = "000" }
    return "TTC answered HTTP $code"
}

function Add-TTCUploadError([string]$text) {
    if ($global:TTC_UPLOAD_ERRORS -notcontains $text) { $global:TTC_UPLOAD_ERRORS += $text }
}

function Get-TTCUploadErrorText { return (@($global:TTC_UPLOAD_ERRORS) -join "; ") }

function Get-TTCReplyNote([string]$reply, [long]$n) {
    if ($n -le 0) { return "" }
    if ($reply) { return " TTC replied: $reply" }
    if ($n -eq 1) { return " TTC's reply was empty." }
    return " TTC's replies were empty."
}

function Get-TTCClientHeaders([switch]$Post, [string]$File = "") {
    if ($global:TTC_SEND_AS -eq "webclient") {
        $h = if ($global:TTC_WEB_UA) { @("-A", $global:TTC_WEB_UA) } else { @("-H", "User-Agent:") }
        if ($Post) { $h += @("-H", "Content-Type: application/json; charset=UTF-8") }
        return $h + @("-H", "WebClientVersion: $TTC_WEB_CLIENT_VERSION", "-H", "ClientID: $(Get-TTCClientId)")
    }
    $h = @("--http1.1", "--no-alpn", "-H", "User-Agent:", "-H", "Accept:")
    if ($global:TTC_CLIENT_VERSION) { $h += @("-H", "ClientVersion: $global:TTC_CLIENT_VERSION") }
    $h += @("-H", "ClientID: $(Get-TTCClientId)")
    if ($Post) {
        $h += @("-H", "Content-Type: application/json; charset=utf-8")
        if ($File -and (Test-Path -LiteralPath $File)) { $h += @("-H", "Content-Length: $((Get-Item -LiteralPath $File).Length)") }
        $h += @("-H", "Expect: 100-continue", "--expect100-timeout", "0.35")
    }
    return $h + @("-H", "Connection: Keep-Alive")
}

function Get-TTCUrlEncode([string]$text) {
    $sb = New-Object System.Text.StringBuilder
    $webEnc = ($global:TTC_SEND_AS -eq "webclient")
    foreach ($b in [Text.Encoding]::UTF8.GetBytes($text)) {
        $c = [char]$b
        if ($webEnc) {
            if (($b -ge 0x30 -and $b -le 0x39) -or ($b -ge 0x41 -and $b -le 0x5a) -or ($b -ge 0x61 -and $b -le 0x7a) -or "-_.!~*'()".IndexOf($c) -ge 0) { [void]$sb.Append($c) }
            else { [void]$sb.Append('%').Append($b.ToString('X2')) }
            continue
        }
        if (($b -ge 0x30 -and $b -le 0x39) -or ($b -ge 0x41 -and $b -le 0x5a) -or ($b -ge 0x61 -and $b -le 0x7a) -or "-_.!*()".IndexOf($c) -ge 0) { [void]$sb.Append($c) }
        elseif ($b -eq 0x20) { [void]$sb.Append('+') }
        else { [void]$sb.Append('%').Append($b.ToString('x2')) }
    }
    return $sb.ToString()
}

function Send-TTCJson([string]$domain, [string]$file, [string]$route) {
    $global:TTC_HTTP_REASON = ""
    $stem = Join-Path $TEMP_DIR_ROOT ("lttc_http_" + [guid]::NewGuid().ToString("N"))
    $h = Get-TTCClientHeaders -Post -File $file
    $code = & curl.exe -s -m 60 -X POST @h `
        -D "$stem.h" -o "$stem.b" -w '%{http_code}' --data-binary "@$file" "https://$domain$route" 2>$null
    $rc = $LASTEXITCODE
    $code = "$code".Trim()
    $global:TTC_HTTP_CODE = if ($rc -eq 0) { if ($code) { $code } else { "000" } } else { "curl $rc" }
    if ($rc -eq 0) { Set-TTCBlock $code }
    $good = ($rc -eq 0 -and $code -match '^2\d\d$')
    if (-not $good) { $global:TTC_HTTP_REASON = Get-TTCHttpReason $rc $code "$stem.h" }
    $global:TTC_HTTP_BODY = if (Test-Path -LiteralPath "$stem.b") { Get-ReplyExcerpt ([IO.File]::ReadAllText("$stem.b")) } else { "" }
    Remove-Item -LiteralPath "$stem.h", "$stem.b" -Force -ErrorAction SilentlyContinue
    return $good
}

function Get-TTCVersionNewer([string]$a, [string]$b) {
    $x = $a.Split('.'); $y = $b.Split('.')
    $n = [Math]::Max($x.Count, $y.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $xi = if ($i -lt $x.Count) { [long]("0" + $x[$i]) } else { 0 }
        $yi = if ($i -lt $y.Count) { [long]("0" + $y[$i]) } else { 0 }
        if ($xi -gt $yi) { return $a }
        if ($xi -lt $yi) { return $b }
    }
    return $a
}

function Get-TTCClientVersion([string]$domain) {
    $global:TTC_CLIENT_VERSION_FROM = ""; $global:TTC_CLIENT_VERSION_INSTALLED = ""; $global:TTC_CLIENT_VERSION_SERVER = ""
    $v = ""; $s = ""
    $exe = if ("$ADDON_DIR") { Join-Path "$ADDON_DIR" "TamrielTradeCentre\Client\Client.exe" } else { "" }
    if ($exe -and (Test-Path -LiteralPath $exe)) {
        try { $v = [Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString() } catch { $v = "" }
        $global:TTC_CLIENT_VERSION_INSTALLED = $v
    }
    if ($domain) {
        $global:TTC_CLIENT_VERSION = $v
        $h = Get-TTCClientHeaders
        $resp = & curl.exe -s -m 20 @h "https://$domain/api/GetTradeClientVersion" 2>$null
        if ("$resp" -match '"ClientVersion":"([0-9.]+)"') { $s = $Matches[1] }
        $global:TTC_CLIENT_VERSION_SERVER = $s
    }
    if ($v -and $s) {
        if ((Get-TTCVersionNewer $v $s) -eq $v) {
            if ($v -eq $s) { $global:TTC_CLIENT_VERSION_FROM = "the installed Client.exe, the same version TTC's server asks for" }
            else { $global:TTC_CLIENT_VERSION_FROM = "the installed Client.exe; TTC's server asks for $s" }
        } else {
            $global:TTC_CLIENT_VERSION_FROM = "TTC's server; the installed Client.exe is $v, and Client.exe updates itself to $s before it sends anything"
            $v = $s
        }
    } elseif ($s) {
        $v = $s
        $global:TTC_CLIENT_VERSION_FROM = "TTC's server; no Client.exe in the TamrielTradeCentre folder"
    } elseif ($v) {
        $global:TTC_CLIENT_VERSION_FROM = "the installed Client.exe; TTC's version check didn't answer"
    }
    $global:TTC_CLIENT_VERSION = $v
    return [bool]$v
}

function Get-TTCItemNames {
    $names = @{}
    if (-not $DB_FILE -or -not (Test-Path -LiteralPath $DB_FILE)) { return $names }
    foreach ($l in [IO.File]::ReadLines($DB_FILE)) {
        $p = $l.Split('|')
        if ($p.Count -ge 6 -and $p[0] -match '^\d+$') { $names[$p[0]] = $p[5] }
    }
    return $names
}

function Get-TTCAgo([long]$s) {
    if ($s -lt 0) { return "ahead of this clock" }
    if ($s -lt 3600) { return "$([long][math]::Floor($s / 60))m ago" }
    if ($s -lt 86400) { return "$([long][math]::Floor($s / 3600))h $([long][math]::Floor(($s % 3600) / 60))m ago" }
    return "$([long][math]::Floor($s / 86400))d ago"
}

function Add-TTCSentUi($entries, $names) {
    foreach ($e in $entries) {
        $j = if ($e.Show) { $e.Show } else { $e.Json }
        $num = { param($k) if ($j -match ('"' + $k + '":(-?\d+)')) { $Matches[1] } else { "" } }
        $link = if ($j -match '"ItemLink":"([^"]*)"') { $Matches[1] } else { "" }
        $gid = if ($link -match 'item:(\d+)') { $Matches[1] } else { "" }
        $known = ($gid -and $names.ContainsKey($gid))
        $nm = if ($known) { $names[$gid] } elseif ($gid) { "item $gid" } else { "TTC item $(& $num 'ID')" }
        $amt = [long]("0" + (& $num "Amount")); $price = [long]("0" + (& $num "TotalPrice"))
        $t = & $num "SaleUnixTime"; $what = "Sale"
        if (-not $t) { $t = & $num "DiscoverUnixTime"; $what = "Listing" }
        $shown = $nm
        if ($known -and $what -eq "Listing") {
            $url = "https://us.tamrieltradecentre.com/pc/Trade/SearchResult?SearchType=Sell&ItemNamePattern=" + $nm.Replace(" ", "+").Replace("'", "%27")
            $shown = "$ESC]8;;$url$ESC\$nm$ESC]8;;$ESC\"
        }
        $player = if ($j -match '"PlayerID":"([^"]*)"') { $Matches[1] } else { "" }
        $global:TTC_SENT_UI.Add("$t`tTTC`t $ESC[36m$what sent$ESC[0m for $ESC[32m$price$ESC[33mgold$ESC[0m - $ESC[32m${amt}x$ESC[0m $shown by $ESC[36m$player$ESC[0m in $ESC[35m$($e.Guild)$ESC[0m")
    }
}

function Write-TTCEntryLog($entries, $ids, [string]$label, [long]$now, $names) {
    if ($global:LOG_MODE -ne "detailed") { return }
    foreach ($e in $entries) {
        $j = if ($e.Show) { $e.Show } else { $e.Json }
        $num = { param($k) if ($j -match ('"' + $k + '":(-?\d+)')) { $Matches[1] } else { "" } }
        $str = { param($k) if ($j -match ('"' + $k + '":"([^"]*)"')) { $Matches[1].Replace('\/', '/') } else { "" } }
        $link = & $str "ItemLink"
        $gid = if ($link -match 'item:(\d+)') { $Matches[1] } else { "" }
        $nm = if ($gid -and $names.ContainsKey($gid)) { $names[$gid] } elseif ($gid) { "item $gid" } else { "TTC item $(& $num 'ID')" }
        $k = & $num "GuildKioskLocationID"
        $kt = if ($k) { ", kiosk $k" } else { ", no kiosk" }
        $line = "${label}: $(& $num 'Amount')x $nm for $(& $num 'TotalPrice')g by $(& $str 'PlayerID') in $($e.Guild) (TTC guild ID $($ids[$e.Guild])$kt)"
        $t = & $num "SaleUnixTime"
        if ($t) { $line += ", sold $(Get-TTCAgo ($now - [long]$t))" } else { $line += ", scanned $(Get-TTCAgo ($now - [long](& $num 'DiscoverUnixTime')))" }
        $line += ". TTC item ID $(& $num 'ID'), UID $(& $num 'UID')"
        if ($link) { $line += ", link $link" }
        Log-Event "ITEM" $line
    }
}

function Get-TTCGuildId([string]$domain, [string]$guild) {
    $global:TTC_HTTP_REASON = ""
    $stem = Join-Path $TEMP_DIR_ROOT ("lttc_http_" + [guid]::NewGuid().ToString("N"))
    $h = Get-TTCClientHeaders
    $code = & curl.exe -s -m 30 @h -D "$stem.h" -o "$stem.b" -w '%{http_code}' `
        "https://$domain/api/PC/Trade/GetGuildID?guildName=$(Get-TTCUrlEncode $guild)" 2>$null
    $rc = $LASTEXITCODE
    $code = "$code".Trim()
    $id = $null
    if ($rc -eq 0) { Set-TTCBlock $code }
    if ($rc -eq 0 -and $code -eq "200") {
        $body = if (Test-Path -LiteralPath "$stem.b") { [IO.File]::ReadAllText("$stem.b") } else { "" }
        if ($body -match '"GuildID":(\d+)') { $id = $Matches[1] } else { $global:TTC_HTTP_REASON = "TTC sent no guild ID" }
    } else {
        $global:TTC_HTTP_REASON = Get-TTCHttpReason $rc $code "$stem.h"
    }
    Remove-Item -LiteralPath "$stem.h", "$stem.b" -Force -ErrorAction SilentlyContinue
    return $id
}

function Get-TTCUploadCache([string]$region) { return (Join-Path $DB_DIR "LTTC_TTC_Uploaded_$region.txt") }

function Get-TTCSaleCache([string]$region) { return (Join-Path $DB_DIR "LTTC_TTC_Sales_$region.txt") }

function Get-TTCStat($parsed, [string[]]$cats, [string]$key) {
    $n = 0
    foreach ($c in $cats) { $n += [long]$parsed.Stats["$c`t$key"] }
    return $n
}

function Get-TTCSkipText($parsed, [string[]]$cats, [string]$age, [string]$dupe = "listed twice (newest kept)") {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($p in @(@("sent", "already sent to TTC in the last 24 hours"), @("old", "older than $age"), @("expired", "expired"),
                     @("future", "dated ahead of this PC clock"), @("noid", "with no item ID"), @("notrader", "from guilds without a trader"),
                     @("off", "turned off in TTC settings"), @("version", "from an account with old TTC data"), @("notime", "with no scan time"),
                     @("uid", "with no item UID"), @("dupe", $dupe))) {
        $n = Get-TTCStat $parsed $cats $p[0]
        if ($n -gt 0) { $parts.Add("$n $($p[1])") }
    }
    return ($parts -join ", ")
}

function Get-TTCBatchText($sent, $batches, $fails, $codes, $reason) {
    $word = if ($batches -eq 1) { "batch" } else { "batches" }
    if ($batches -eq 0) { return "nothing new to send" }
    if ($fails -eq 0) { return "$sent sent in $batches $word (HTTP $codes)" }
    return "$sent sent; TTC refused $fails of $batches $word ($reason)"
}

function Get-TTCClock([long]$ts) { return [DateTimeOffset]::FromUnixTimeSeconds($ts).ToLocalTime().ToString("HH:mm") }

function Get-TTCUploadSummary([string]$r, $parsed, [long]$now) {
    $out = New-Object System.Collections.Generic.List[string]
    $seenN = Get-TTCStat $parsed @("seen") "total"; $ownN = Get-TTCStat $parsed @("own") "total"; $salesN = Get-TTCStat $parsed @("sale") "total"
    $out.Add("TTC ${r}: TamrielTradeCentre.lua holds $seenN listings seen at traders, $ownN of your own listings and $salesN guild sales.")
    $line = "TTC $r listings: $(Get-TTCBatchText ([long]$global:TTC_UPLOAD_COUNT) ([long]$global:TTC_LIST_BATCHES) ([long]$global:TTC_LIST_FAILS) $global:TTC_LIST_CODES $global:TTC_LIST_REASON)."
    $skips = Get-TTCSkipText $parsed @("seen", "own") "6 hours"
    if ($skips) { $line += " Skipped: $skips." }
    $newest = [long]0
    foreach ($c in @("seen", "own")) { if ($parsed.CatNewest[$c] -gt $newest) { $newest = $parsed.CatNewest[$c] } }
    if ($newest -gt 0) { $line += " Newest scan: $(Get-TTCClock $newest) ($(Get-AgeShort ($now - $newest)) ago)." }
    if ($global:TTC_SEND_AS -eq "webclient") {
        if ([long]$global:TTC_LIST_BATCHES -gt 0) { $line += " Sent as WebClient $TTC_WEB_CLIENT_VERSION." }
    } elseif ([long]$global:TTC_LIST_BATCHES -gt 0 -and $global:TTC_CLIENT_VERSION) { $line += " Sent as Client.exe $global:TTC_CLIENT_VERSION (from $global:TTC_CLIENT_VERSION_FROM)." }
    $line += Get-TTCReplyNote $global:TTC_LIST_REPLY ([long]$global:TTC_LIST_REPLIES)
    $out.Add($line)
    if ($global:TTC_SEND_AS -eq "webclient") {
        $out.Add("TTC $r sales: not sent, $(Get-TTCMethodName webclient) sends listings only.")
    } elseif ($salesN -eq 0) {
        $out.Add("TTC $r sales: none in TamrielTradeCentre.lua (TTC records them only with its guild sales setting on).")
    } else {
        $line = "TTC $r sales: $(Get-TTCBatchText ([long]$global:TTC_SALE_COUNT) ([long]$global:TTC_SALE_BATCHES) ([long]$global:TTC_SALE_FAILS) $global:TTC_SALE_CODES $global:TTC_SALE_REASON)"
        $line += "."
        $skips = Get-TTCSkipText $parsed @("sale") "24 hours" "recorded twice (sent once)"
        if ($skips) { $line += " Skipped: $skips." }
        $newest = [long]$parsed.CatNewest["sale"]
        if ($newest -gt 0) { $line += " Newest sale: $(Get-TTCClock $newest) ($(Get-AgeShort ($now - $newest)) ago)." }
        $line += Get-TTCReplyNote $global:TTC_SALE_REPLY ([long]$global:TTC_SALE_REPLIES)
        $out.Add($line)
    }
    if ([long]$global:TTC_GUILD_LOOKUPS -gt 0) {
        $line = "TTC $r guild IDs: $global:TTC_GUILD_LOOKUPS looked up"
        if ([long]$global:TTC_GUILD_FAILS -gt 0) { $line += ", $global:TTC_GUILD_FAILS failed ($global:TTC_GUILD_REASON)" }
        $out.Add("$line.")
    }
    return $out.ToArray()
}

function Add-TTCCode([string]$codes, [string]$code) {
    if ((" " + $codes.Replace(",", "") + " ").Contains(" $code ")) { return $codes }
    if ($codes) { return "$codes, $code" }
    return $code
}

function Write-TTCCachePrune([string]$path, [long]$now, $utf8) {
    if (Test-Path -LiteralPath $path) {
        $cut = $now - 172800
        $keepLines = @([IO.File]::ReadAllLines($path) | Where-Object { $p = $_.Split("`t"); $p.Count -ge 3 -and [long]("0" + $p[2]) -ge $cut })
        [IO.File]::WriteAllText($path, $(if ($keepLines.Count) { ($keepLines -join "`n") + "`n" } else { "" }), $utf8)
    }
}

function Invoke-TTCUpload([string]$domain, [string]$region, [string]$sv) {
    $first = Get-TTCMethodKey
    $steps = if ($first -eq "webclient") { @("webclient", "webclient_ua", "clientexe") } else { @("clientexe", "webclient", "webclient_ua") }
    $global:TTC_UPLOAD_FALLBACK = ""
    $ok = $false; $prev = ""; $err = ""; $label = ""; $count = 0; $sales = 0; $tried = ""
    $all = New-Object System.Collections.Generic.List[string]
    $ui = New-Object System.Collections.Generic.List[string]
    foreach ($step in $steps) {
        if ($prev) {
            if ($ok -or $global:TTC_UPLOAD_PARSE_FAILED) { break }
            if ($step -eq "webclient_ua" -and ($prev -ne "webclient" -or -not $global:TTC_WEB_BLOCKED)) { continue }
            Log-Event "WARN" "TTC ${region}: upload method $label failed ($err); trying $(Get-TTCStepName $step)."
            $tried = if ($tried) { "$tried, then $label failed ($err)" } else { "$label failed ($err)" }
            $all.Add("${label}: $err")
        }
        $label = Get-TTCStepName $step
        $global:TTC_SEND_AS = if ($step -eq "webclient_ua") { "webclient" } else { $step }
        $global:TTC_WEB_UA = if ($step -eq "webclient_ua") { Get-TTCWebBrowserUa } else { "" }
        $ok = Invoke-TTCUploadOnce $domain $region $sv
        $err = Get-TTCUploadErrorText
        $count += [long]$global:TTC_UPLOAD_COUNT; $sales += [long]$global:TTC_SALE_COUNT
        foreach ($l in @($global:TTC_SENT_UI)) { $ui.Add($l) }
        $prev = $step
    }
    $global:TTC_UPLOAD_COUNT = $count; $global:TTC_SALE_COUNT = $sales; $global:TTC_SENT_UI = $ui
    if ($tried) { $global:TTC_UPLOAD_FALLBACK = "$tried, so $label ran" }
    if (-not $ok -and $all.Count -gt 0) { $all.Add("${label}: $err"); $global:TTC_UPLOAD_ERRORS = @($all) }
    $global:TTC_SEND_AS = ""; $global:TTC_WEB_UA = ""
    return $ok
}

function Invoke-TTCUploadOnce([string]$domain, [string]$region, [string]$sv) {
    $web = ($global:TTC_SEND_AS -eq "webclient"); $shape = if ($web) { "web" } else { "client" }
    $global:TTC_UPLOAD_PARSE_FAILED = $false
    $global:TTC_SENT_UI = New-Object System.Collections.Generic.List[string]
    $global:TTC_UPLOAD_COUNT = 0; $global:TTC_SALE_COUNT = 0; $global:TTC_UPLOAD_NEWEST = 0
    $global:TTC_UPLOAD_ERRORS = @(); $global:TTC_UPLOAD_OTHER_NEWEST = 0
    $global:TTC_LIST_BATCHES = 0; $global:TTC_LIST_FAILS = 0; $global:TTC_LIST_CODES = ""; $global:TTC_LIST_REASON = ""
    $global:TTC_LIST_REPLY = ""; $global:TTC_LIST_REPLIES = 0; $global:TTC_SALE_REPLY = ""; $global:TTC_SALE_REPLIES = 0
    $global:TTC_SALE_BATCHES = 0; $global:TTC_SALE_FAILS = 0; $global:TTC_SALE_CODES = ""; $global:TTC_SALE_REASON = ""
    $global:TTC_GUILD_LOOKUPS = 0; $global:TTC_GUILD_FAILS = 0; $global:TTC_GUILD_REASON = ""; $global:TTC_WEB_BLOCKED = $false
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $cache = Get-TTCUploadCache $region
    $saleCache = Get-TTCSaleCache $region
    try { $parsed = Read-TTCUpload $sv $region $now $cache $saleCache $shape } catch { $global:TTC_UPLOAD_PARSE_FAILED = $true; Add-TTCUploadError "couldn't read TamrielTradeCentre.lua"; return $false }
    $global:TTC_UPLOAD_NEWEST = $parsed.Newest
    if ([long]$parsed.Newest -le 0) {
        $other = if ($region -eq "EU") { "NA" } else { "EU" }
        try { $global:TTC_UPLOAD_OTHER_NEWEST = (Read-TTCUpload $sv $other $now "" "" $shape).Newest } catch { }
    }
    if (-not $web -and -not (Get-TTCClientVersion $domain)) {
        Add-TTCUploadError "couldn't find TTC's client version, so nothing was sent"
        foreach ($l in (Get-TTCUploadSummary $region $parsed $now)) { Log-Event "INFO" $l }
        return $false
    }
    $work = Join-Path $TEMP_DIR_ROOT ("lttc_upload_" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $ok = $true; $count = 0; $saleCount = 0
    try {
        $ids = @{}
        $guilds = 0; $guildFails = 0; $guildReason = ""
        foreach ($guild in @($parsed.NeedGuild | Sort-Object -Unique)) {
            $guilds++
            $id = Get-TTCGuildId $domain $guild
            if ($id) { $ids[$guild] = $id } else { $guildFails++; $guildReason = $global:TTC_HTTP_REASON }
        }
        $global:TTC_GUILD_LOOKUPS = $guilds; $global:TTC_GUILD_FAILS = $guildFails; $global:TTC_GUILD_REASON = $guildReason
        foreach ($g in @($ids.Keys | Sort-Object)) { Log-Event "ITEM" "TTC $region guild ID: $g = $($ids[$g])" }
        if ($web) {
            Log-Event "INFO" "TTC ${region}: upload method $(Get-TTCMethodName webclient), WebClientVersion $TTC_WEB_CLIENT_VERSION, $(if ($global:TTC_WEB_UA) { "User-Agent $global:TTC_WEB_UA, " })ClientID set."
        } else {
            $inst = if ($global:TTC_CLIENT_VERSION_INSTALLED) { $global:TTC_CLIENT_VERSION_INSTALLED } else { "not found" }
            $srv = if ($global:TTC_CLIENT_VERSION_SERVER) { $global:TTC_CLIENT_VERSION_SERVER } else { "didn't answer" }
            Log-Event "INFO" "TTC ${region}: upload method $(Get-TTCMethodName clientexe), ClientVersion $global:TTC_CLIENT_VERSION (installed Client.exe $inst, TTC's server $srv), ClientID set."
        }
        $names = Get-TTCItemNames
        if ($guildFails -gt 0) { Add-TTCUploadError "guild lookup failed for $guildFails of $guilds guild(s): $guildReason" }
        $batches = 0; $batchFails = 0; $batchReason = ""; $codes = ""; $reply = ""
        $ready = New-Object System.Collections.Generic.List[object]
        foreach ($e in $parsed.Entries) {
            if ($ids.ContainsKey($e.Guild)) { $ready.Add($e) } else { $ok = $false }
        }
        for ($i = 0; $i -lt $ready.Count; $i += $TTC_BATCH_SIZE) {
            $batch = $ready.GetRange($i, [Math]::Min($TTC_BATCH_SIZE, $ready.Count - $i))
            if ($web) { foreach ($e in $batch) { $e.Gid = [long]$ids[$e.Guild] }; $batch = Get-TTCWebOrder $batch }
            $file = Join-Path $work "batch.json"
            [IO.File]::WriteAllText($file, "[" + (($batch | ForEach-Object { $_.Json.Replace("@@", $ids[$_.Guild]) }) -join ",") + "]", $utf8)
            $batches++
            if (Send-TTCJson $domain $file "/api/PC/Trade/PostAutoRecordedEntry") {
                $count += $batch.Count
                [IO.File]::AppendAllText($cache, (($batch | ForEach-Object { "$($_.Uid)`t$($_.Discover)`t$now`n" }) -join ""), $utf8)
                Write-TTCEntryLog $batch $ids "TTC $region listing sent (HTTP $global:TTC_HTTP_CODE)" $now $names
                Add-TTCSentUi $batch $names
            } else {
                $ok = $false; $batchFails++; $batchReason = $global:TTC_HTTP_REASON
                Write-TTCEntryLog $batch $ids "TTC $region listing refused ($global:TTC_HTTP_REASON)" $now $names
            }
            if (-not $reply) { $reply = $global:TTC_HTTP_BODY }
            $codes = Add-TTCCode $codes $global:TTC_HTTP_CODE
        }
        if ($batchFails -gt 0) { Add-TTCUploadError "TTC refused $batchFails of $batches batch(es): $batchReason" }
        $global:TTC_LIST_BATCHES = $batches; $global:TTC_LIST_FAILS = $batchFails; $global:TTC_LIST_CODES = $codes; $global:TTC_LIST_REASON = $batchReason
        $global:TTC_LIST_REPLY = $reply; $global:TTC_LIST_REPLIES = $batches
        $noIdCount = Get-TTCStat $parsed @("seen", "own") "noid"
        $links = @($parsed.NoId)
        if ($parsed.Culture -eq "en" -and $noIdCount -lt [Math]::Floor(@($parsed.Entries).Count / 5)) {
            for ($i = 0; $i -lt $links.Count; $i += $TTC_BATCH_SIZE) {
                $part = @($links[$i..([Math]::Min($i + $TTC_BATCH_SIZE, $links.Count) - 1)])
                $file = Join-Path $work "links.json"
                [IO.File]::WriteAllText($file, "[" + (($part | ForEach-Object { "`"$_`"" }) -join ",") + "]", $utf8)
                Send-TTCJson $domain $file "/api/PC/Trade/RecordItemLinks" | Out-Null
            }
        }
        foreach ($guild in @($parsed.Kiosks.Keys)) {
            if (-not $ids.ContainsKey($guild)) { continue }
            $k = $parsed.Kiosks[$guild]
            $kid = if ([string]::IsNullOrEmpty($k[0])) { "null" } else { $k[0] }
            $stamp = if ($k[1]) { $k[1] } else { 0 }
            $file = Join-Path $work "kiosk.json"
            [IO.File]::WriteAllText($file, "{`"GuildID`":$($ids[$guild]),`"GuildKioskLocationID`":$kid,`"Timestamp`":$stamp}", $utf8)
            Send-TTCJson $domain $file "/api/PC/Trade/VerifyKioskLocation" | Out-Null
        }
        if (-not $web -and $parsed.Sales.Count -gt 0) {
            $sb = 0; $sf = 0; $sr = ""; $sc = ""; $sreply = ""
            $readySales = New-Object System.Collections.Generic.List[object]
            foreach ($e in $parsed.Sales) { if ($ids.ContainsKey($e.Guild)) { $readySales.Add($e) } else { $ok = $false } }
            for ($i = 0; $i -lt $readySales.Count; $i += $TTC_BATCH_SIZE) {
                $batch = $readySales.GetRange($i, [Math]::Min($TTC_BATCH_SIZE, $readySales.Count - $i))
                $file = Join-Path $work "sales.json"
                [IO.File]::WriteAllText($file, "[" + (($batch | ForEach-Object { $_.Json.Replace("@@", $ids[$_.Guild]) }) -join ",") + "]", $utf8)
                $sb++
                if (Send-TTCJson $domain $file "/api/PC/Trade/PostSaleEntry") {
                    $saleCount += $batch.Count
                    [IO.File]::AppendAllText($saleCache, (($batch | ForEach-Object { "$($_.Uid)`t$($_.Time)`t$now`n" }) -join ""), $utf8)
                    Write-TTCEntryLog $batch $ids "TTC $region sale sent (HTTP $global:TTC_HTTP_CODE)" $now $names
                    Add-TTCSentUi $batch $names
                } else {
                    $ok = $false; $sf++; $sr = $global:TTC_HTTP_REASON
                    Write-TTCEntryLog $batch $ids "TTC $region sale refused ($global:TTC_HTTP_REASON)" $now $names
                }
                if (-not $sreply) { $sreply = $global:TTC_HTTP_BODY }
                $sc = Add-TTCCode $sc $global:TTC_HTTP_CODE
            }
            if ($sf -gt 0) { Add-TTCUploadError "TTC refused $sf of $sb sales batch(es): $sr" }
            $global:TTC_SALE_BATCHES = $sb; $global:TTC_SALE_FAILS = $sf; $global:TTC_SALE_CODES = $sc; $global:TTC_SALE_REASON = $sr
            $global:TTC_SALE_REPLY = $sreply; $global:TTC_SALE_REPLIES = $sb
        }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-TTCCachePrune $cache $now $utf8
    Write-TTCCachePrune $saleCache $now $utf8
    $global:TTC_UPLOAD_COUNT = $count; $global:TTC_SALE_COUNT = $saleCount
    foreach ($l in (Get-TTCUploadSummary $region $parsed $now)) { Log-Event "INFO" $l }
    return $ok
}

function Get-TTCNothingNewReason {
    $newest = [long]$global:TTC_UPLOAD_NEWEST
    if ($newest -le 0 -and [long]$global:TTC_UPLOAD_OTHER_NEWEST -gt 0) {
        return "TamrielTradeCentre.lua has listings for the other server only"
    }
    if ($newest -le 0) { return "no listings in TamrielTradeCentre.lua yet" }
    $clock = [DateTimeOffset]::FromUnixTimeSeconds($newest).ToLocalTime().ToString("HH:mm")
    if ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $newest -gt 21600) {
        return "newest scan saved is $clock, TTC takes the last 6 hours"
    }
    return "every listing up to $clock was already uploaded"
}

function Get-TTCRegions {
    switch ("$AUTO_SRV") {
        "1" { return @("NA") }
        "2" { return @("EU") }
        "3" { return @("NA", "EU") }
    }
    if ("$TTC_DOMAIN".StartsWith("eu.")) { return @("EU") }
    return @("NA")
}

function Reset-TTCStatus {
    $global:TTC_UP = @{ NA = ""; EU = "" }
    $global:TTC_DL = @{ NA = ""; EU = "" }
}

function Set-TTCMark($kind, $regions, $value) {
    if ($null -eq $global:TTC_UP -or $null -eq $global:TTC_DL) { Reset-TTCStatus }
    foreach ($r in @($regions)) {
        if ($kind -eq "up") { $global:TTC_UP[$r] = $value } else { $global:TTC_DL[$r] = $value }
    }
}

function Get-TTCVerDisp($v) { if ("$v" -eq "0" -or [string]::IsNullOrEmpty("$v")) { return "None" } return "$v" }

function Get-TTCRegionState($r) {
    if ($null -eq $global:TTC_UP -or $null -eq $global:TTC_DL) { Reset-TTCStatus }
    $up = "$($global:TTC_UP[$r])"; $dl = "$($global:TTC_DL[$r])"
    $st = @{}
    $st.Up = switch ($up) { "Skipped" { "Skipped" } "Local" { "Extracted (No Upload)" } "Uploaded" { "Data Uploaded" } "Failed" { "Upload Failed" } "NoNew" { "No New Data" } default { "" } }
    $st.Dl = switch ($dl) { "Cooldown" { "Download Cooldown" } "Failed" { "Download Error" } "RateLimit" { "TTC Rate Limit" } default { "" } }
    $st.S = To-Num (Get-Variable -Name "TTC_SRV_VER_$r" -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $st.L = if ("$ADDON_DIR") { To-Num (Get-TTCPriceTableVersion (Join-Path (Join-Path "$ADDON_DIR" "TamrielTradeCentre") "PriceTable$r.lua")) } else { 0 }
    $st.Ver = if ($st.S -gt $st.L) { "Out-of-date" } elseif ($st.L -eq 0) { "" } elseif ($dl -eq "Updated") { "Updated" } elseif ($st.S -gt 0) { "Up-to-date" } else { "" }
    return $st
}

function Get-TTCRegionStatus($r) {
    $st = Get-TTCRegionState $r
    if ($st.Up -eq "Skipped") { return "Skipped" }
    $ver = switch ($st.Ver) {
        "Out-of-date" { "Version $(Get-TTCVerDisp $st.L) [Server Version $($st.S)] (Out-of-date)" }
        "" { "Local Version $(Get-TTCVerDisp $st.L)" }
        default { "Local Version $($st.L) ($($st.Ver))" }
    }
    return ((@($st.Up, $st.Dl, $ver) | Where-Object { $_ }) -join ", ")
}

function Get-TTCStatusText {
    return ((Get-TTCRegions | ForEach-Object { "TTC ${_}: $(Get-TTCRegionStatus $_)" }) -join "`n")
}

function Show-TTCStatusLines {
    foreach ($r in (Get-TTCRegions)) {
        $st = Get-TTCRegionState $r
        $parts = @(@($st.Up, $st.Dl) | Where-Object { $_ } | ForEach-Object { "$(Get-StatusColor $_)$_" })
        if ($st.Up -ne "Skipped") {
            $parts += switch ($st.Ver) {
                "Out-of-date" { "Version $ESC[31m$(Get-TTCVerDisp $st.L)$ESC[0m [Server Version $ESC[92m$($st.S)$ESC[0m] $ESC[31m(Out-of-date)" }
                "" { if ($st.L -eq 0) { "$ESC[31mLocal Version None" } else { "$ESC[92mLocal Version $($st.L)" } }
                default { "$ESC[92mLocal Version $($st.L) ($($st.Ver))" }
            }
        }
        UIEcho " TTC ${r}: $($parts -join "$ESC[0m, ")$ESC[0m $ESC[90m($(Get-StatusClock))$ESC[0m"
    }
    UIEcho ""
}

function Invoke-TTCLocalStage {
    $global:TTC_FOUND_NEW = $false
    UIEcho "$ESC[1m$ESC[97m [1/4] Uploading your Local TTC Data $ESC[0m"
    $ttcSv = (Join-Path $SAVED_VAR_DIR "TamrielTradeCentre.lua")
    $ttcSnap = "$SNAP_DIR\lttc_ttc_snapshot.lua"
    $global:TTC_SAVE_TRIED = if (Test-Path -LiteralPath $ttcSv) { (Get-Item -LiteralPath $ttcSv).LastWriteTimeUtc.Ticks } else { 0 }

    if (Test-Path $ttcSv) {
        if (!(Test-FileNewer $ttcSv $ttcSnap)) {
            UIEcho " $ESC[90mNo TTC local changes detected. $ESC[35mSkipping upload.$ESC[0m`n"
        } else {
            $ttcExtracted = $false; $ttcRawCount = 0
            if ($global:ENABLE_DISPLAY -and !$global:SILENT) {
                Start-Spinner "Parsing TamrielTradeCentre.lua..."
                [System.IO.File]::AppendAllText($TEMP_SCAN_FILE, "`n$ESC[0;35m--- TTC Extracted Data ---$ESC[0m`n", [System.Text.Encoding]::UTF8)
                $res = Invoke-TtcExtraction $ttcSv $global:TTC_LAST_SALE $CURRENT_TIME
                Stop-Spinner 0 "Extraction complete"
                $ttcExtracted = $true; $ttcRawCount = $res.Lines.Count

                if ($ttcRawCount -gt 0) {
                    $global:TTC_FOUND_NEW = $true
                    Write-ScanItemLog "TTC" $res.Lines
                    foreach ($l in $res.Lines) {
                        $cut = $l.IndexOf('|'); $ts = $l.Substring(0, $cut); $rest = $l.Substring($cut + 1)
                        $rawLine = if ($ts -eq "0") { " [$ESC[90mListing$ESC[0m]$rest" } else { " [TS:$ts]$rest" }
                        UIEcho $rawLine
                        [System.IO.File]::AppendAllText($TEMP_SCAN_FILE, "$rawLine`n", [System.Text.Encoding]::UTF8)
                    }
                } else {
                    UIEcho " $ESC[90mNo new TTC items found.$ESC[0m"
                }

                Merge-HistoryReport $res.History
                Apply-DB-Updates $res.DbUpdates
                if ("$($res.MaxTime)" -ne "$global:TTC_LAST_SALE") { $global:TTC_LAST_SALE = $res.MaxTime; $global:CONFIG_CHANGED = $true }
            } else {
                UIEcho " $ESC[90mExtraction disabled by user. Proceeding instantly...$ESC[0m"
            }

            if ($global:ENABLE_LOCAL_MODE) {
                UIEcho "`n $ESC[90m[Local Mode] Skipping TTC Upload.$ESC[0m`n"
                Set-TTCMark up (Get-TTCRegions) "Local"
                Copy-Item -LiteralPath $ttcSv -Destination $ttcSnap -Force -ErrorAction SilentlyContinue
            } else {
                $uploadDomains = if ($AUTO_SRV -eq "3") { @("us.tamrieltradecentre.com", "eu.tamrieltradecentre.com") } else { @($TTC_DOMAIN) }
                $uploadOk = $true
                UIEcho " $ESC[90mUpload method: $(Get-TTCMethodName) (if it fails, $(Get-TTCMethodName (Get-TTCMethodOther)) runs)$ESC[0m"
                foreach ($upDomain in $uploadDomains) {
                    $upRegion = if ($upDomain.StartsWith("eu.")) { "EU" } else { "NA" }
                    Start-Spinner "Uploading to TTC $upRegion (https://$upDomain)..."
                    if (Invoke-TTCUpload $upDomain $upRegion $ttcSv) {
                        if ($global:TTC_UPLOAD_COUNT -gt 0 -or $global:TTC_SALE_COUNT -gt 0) { Set-TTCMark up $upRegion "Uploaded"; Stop-Spinner 0 "Upload finished ($upRegion, $($global:TTC_UPLOAD_COUNT) listings, $($global:TTC_SALE_COUNT) sales)"; foreach ($sentLine in @(Format-SentLines $global:TTC_SENT_UI ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()))) { UIEcho $sentLine }; Add-LiveSent $global:TTC_SENT_UI }
                        else { Set-TTCMark up $upRegion "NoNew"; Stop-Spinner 0 "Nothing new for $upRegion ($(Get-TTCNothingNewReason))" }
                        if ($global:TTC_UPLOAD_FALLBACK) { UIEcho " $ESC[33m[!] $global:TTC_UPLOAD_FALLBACK.$ESC[0m" }
                    } else {
                        $uploadOk = $false; Set-TTCMark up $upRegion "Failed"; Stop-Spinner 1 "Upload failed ($upRegion): $(Get-TTCUploadErrorText)"
                        if ($global:TTC_UPLOAD_FALLBACK) { UIEcho " $ESC[33m[!] $global:TTC_UPLOAD_FALLBACK.$ESC[0m" }
                    }
                }
                if ($uploadOk) {
                    Copy-Item -LiteralPath $ttcSv -Destination $ttcSnap -Force -ErrorAction SilentlyContinue
                }
            }
        }
    } else {
        UIEcho " $ESC[33m[-] No TamrielTradeCentre.lua found. $ESC[35mSkipping.$ESC[0m`n"
    }
}

function Invoke-TTCGameClosedUpload {
    if (!$HAS_TTC) { return }
    $sv = (Join-Path $SAVED_VAR_DIR "TamrielTradeCentre.lua")
    if (!(Test-Path -LiteralPath $sv)) { return }
    if (!(Test-FileNewer $sv "$SNAP_DIR\lttc_ttc_snapshot.lua")) { return }
    UIEcho "`n`n $ESC[33mGame closed. Uploading the TTC listings and sales ESO saved on exit...$ESC[0m"
    Log-Event "INFO" "Game closed with unsent TTC data; running the TTC upload before exit."
    $settle = if ($null -ne $env:TTC_EXIT_SETTLE) { [int]$env:TTC_EXIT_SETTLE } else { 3 }
    if ($settle -gt 0) { Start-Sleep -Seconds $settle }
    Invoke-TTCUploadNow
}

function Invoke-TTCSavedUpload {
    $global:TTC_SAVE_RAN = $false
    if (!$HAS_TTC) { return }
    $sv = (Join-Path $SAVED_VAR_DIR "TamrielTradeCentre.lua")
    if (!(Test-Path -LiteralPath $sv)) { return }
    if (!(Test-FileNewer $sv "$SNAP_DIR\lttc_ttc_snapshot.lua")) { return }
    $m = (Get-Item -LiteralPath $sv).LastWriteTimeUtc
    if ($m.Ticks -eq $global:TTC_SAVE_TRIED) { return }
    $settle = if ($null -ne $env:TTC_SAVE_SETTLE) { [int]$env:TTC_SAVE_SETTLE } else { 3 }
    if (([DateTime]::UtcNow - $m).TotalSeconds -lt $settle) { return }
    $global:TTC_SAVE_TRIED = $m.Ticks
    UIEcho "`n`n $ESC[33mESO saved TamrielTradeCentre.lua. Uploading the new TTC listings and sales now...$ESC[0m"
    Log-Event "INFO" "TamrielTradeCentre.lua was saved during the countdown (/reloadui, logout or character switch); running the TTC upload now."
    Invoke-TTCUploadNow
    $global:TTC_SAVE_RAN = $true
}

function Invoke-TTCUploadNow {
    New-Item -ItemType Directory -Force -Path $TEMP_DIR_ROOT, $SNAP_DIR -ErrorAction SilentlyContinue | Out-Null
    $CURRENT_TIME = [int][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $TEMP_SCAN_FILE = Join-Path $TEMP_DIR_ROOT "LTTC_TempScan.log"
    $global:CONFIG_CHANGED = $false
    Reset-TTCStatus
    Invoke-TTCLocalStage | Out-Host
    Show-TTCStatusLines
    if ($global:CONFIG_CHANGED) { save_config }
    Remove-Item -LiteralPath $TEMP_SCAN_FILE -Force -ErrorAction SilentlyContinue
    if ("$($global:TTC_UP.NA)$($global:TTC_UP.EU)" -and $global:ENABLE_NOTIFS) {
        Send-Notification "Windows Tamriel Trade Center v$APP_VERSION" (Get-TTCStatusText)
    }
}
