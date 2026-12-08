$ESOHUB_API = if ($env:LTTC_ESOHUB_API) { $env:LTTC_ESOHUB_API } else { "https://data.eso-hub.com" }
$ESOHUB_V2_UA = "ESO-Hub Client v2"
$ESOHUB_V2_VERSION = "0.2.23"
$ESOHUB_V1_UA = "ESOHubClient/1.0.9"
$ESOHUB_LOGIN_PAGE = if ($env:LTTC_ESOHUB_LOGIN) { $env:LTTC_ESOHUB_LOGIN } else { "https://eso-hub.com/en/client-token-login?code=" }
$ESOHUB_CODE_SECONDS = 300
$ESOHUB_CODE_POLL = 2

function Invoke-EsoHubCurl($url, [string[]]$curlArgs, [string[]]$lines = @(), [string[]]$pre = @()) {
    $OutputEncoding = New-Object System.Text.ASCIIEncoding
    $cfg = (@($lines) | Where-Object { $_ }) -join "`n"
    return ("$cfg`n" | & curl.exe --http1.1 @pre -K - @curlArgs "$url" 2>$null)
}

function Format-EsoHubField($v) {
    if ($null -eq $v) { return "" }
    return ("$v" -replace '[|\t\r\n]', ' ')
}

function ConvertFrom-EsoHubV2($text) {
    $out = New-Object System.Collections.Generic.List[string]
    try { $data = $text | ConvertFrom-Json } catch { return ,$out.ToArray() }
    if ($null -eq $data -or $null -eq $data.addons) { return ,$out.ToArray() }
    foreach ($a in @($data.addons)) {
        $folder = Format-EsoHubField $a.folder_name
        if (!$folder) { continue }
        $file = Format-EsoHubField $a.file
        $id = if ($file -match '([0-9]+)$') { $matches[1] } else { Format-EsoHubField $a.id }
        if (!$id) { $id = "0" }
        $ver = ""
        if ($null -ne $a.version) {
            $ver = Format-EsoHubField $a.version.integer
            if (!$ver) { $ver = Format-EsoHubField $a.version.string }
        }
        $ep = ""; $sv = ""
        if ($null -ne $a.transfer) {
            $ep = Format-EsoHubField $a.transfer.endpoint
            $sv = (@($a.transfer.sv_file_names) | ForEach-Object { Format-EsoHubField $_ } | Where-Object { $_ }) -join ';'
        }
        $out.Add("$id|$folder|$ver|$file|$(Format-EsoHubField $a.checksum)|$ep|$sv")
    }
    return ,$out.ToArray()
}

function ConvertFrom-EsoHubV1($text) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in @("$text".Replace('{"folder_name"', "`n{`"folder_name`"") -split "`n" | Where-Object { $_ -match '"folder_name"' })) {
        $fname = if ($line -match '"folder_name":"([^"]+)"') { $matches[1] } else { "" }
        if (!$fname) { continue }
        $sv = if ($line -match '"sv_file_name":"([^"]+)"') { $matches[1] } else { "" }
        $ep = if ($line -match '"endpoint":"([^"]+)"') { $matches[1].Replace('\', '') } else { "" }
        $file = if ($line -match '"file":"([^"]+)"') { $matches[1].Replace('\', '') } else { "" }
        $ver = if ($line -match '"version":\{[^}]*"string":"([^"]+)"') { $matches[1] } else { "" }
        $id = if ($file -match '([0-9]+)$') { $matches[1] } else { "0" }
        $out.Add("$id|$fname|$ver|$file||$ep|$sv")
    }
    return ,$out.ToArray()
}

function Invoke-EsoHubRequest($body, $head, $url, [string[]]$curlArgs, [string[]]$lines = @(), [string[]]$pre = @()) {
    Remove-Item -LiteralPath $body, $head -Force -ErrorAction SilentlyContinue
    $code = (Invoke-EsoHubCurl $url (@("-s", "-m", "30", "-D", $head, "-o", $body, "-w", '%{http_code}') + $curlArgs) $lines $pre) -join ""
    if (!$code) { $code = "000" }
    return $code
}

function Test-EsoHubChallenge($head) {
    return ((Test-Path -LiteralPath $head) -and [bool](Select-String -LiteralPath $head -Pattern '^cf-mitigated: *challenge' -Quiet))
}

function Get-EsoHubReason($code, $head) {
    if (!$code -or $code -eq "000") { return "no connection" }
    if (Test-EsoHubChallenge $head) { return "HTTP $code (Cloudflare challenge)" }
    return "HTTP $code"
}

function Get-EsoHubAuthArgs {
    if ($global:EH_USER_TOKEN) { return @("-H", "Authorization: Bearer $global:EH_USER_TOKEN") }
    return @()
}

function Get-EsoHubV1List($body, $head) {
    return (Invoke-EsoHubRequest $body $head "$ESOHUB_API/v1/api/get-addon-versions" @("-X", "POST", "-H", "User-Agent: $ESOHUB_V1_UA", "-d", "user_token=&client_system=$SYS_ID&client_version=1.0.9&lang=en"))
}

function Get-EsoHubAddons {
    $global:ESOHUB_RECORDS = @(); $global:ESOHUB_API_USED = ""; $global:ESOHUB_FAIL = ""; $global:ESOHUB_BLOCKED = $false; $global:ESOHUB_V1_EPS = @{}
    if (!(Test-Path -LiteralPath $TEMP_DIR_ROOT)) { New-Item -ItemType Directory -Force -Path $TEMP_DIR_ROOT | Out-Null }
    $body = Join-Path $TEMP_DIR_ROOT "lttc_eh_list.json"; $head = Join-Path $TEMP_DIR_ROOT "lttc_eh_list.head"
    $v2 = @("-H", "User-Agent: $ESOHUB_V2_UA", "-H", "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION", "-H", "Accept:")
    $listUrl = "$ESOHUB_API/v2/api/get-addon-versions"

    $code = Invoke-EsoHubRequest $body $head $listUrl ($v2 + @(Get-EsoHubAuthArgs))
    if ($global:EH_USER_TOKEN -and $code -eq "401" -and !(Select-String -LiteralPath $head -Pattern '^cf-mitigated' -Quiet -ErrorAction SilentlyContinue)) {
        Log-Event "WARN" "ESO-Hub did not accept the saved token (HTTP 401); asking again without it."
        $code = Invoke-EsoHubRequest $body $head $listUrl $v2
    }
    if ($code -eq "200" -and (Test-Path -LiteralPath $body)) { $global:ESOHUB_RECORDS = ConvertFrom-EsoHubV2 ([System.IO.File]::ReadAllText($body)) }
    if (@($global:ESOHUB_RECORDS).Count -gt 0) {
        $global:ESOHUB_API_USED = "v2"
        $code = Get-EsoHubV1List $body $head
        if ($code -eq "200" -and (Test-Path -LiteralPath $body)) {
            foreach ($r in (ConvertFrom-EsoHubV1 ([System.IO.File]::ReadAllText($body)))) { $f = $r.Split('|'); if ($f[5]) { $global:ESOHUB_V1_EPS[$f[1]] = $f[5] } }
        }
        if ($global:ESOHUB_V1_EPS.Count -eq 0) { Log-Event "WARN" "ESO-Hub v1 add-on list failed ($(Get-EsoHubReason $code $head)), so the v1 uploads go to the v2 addresses." }
        Remove-Item -LiteralPath $body, $head -Force -ErrorAction SilentlyContinue
        return $true
    }
    $whyV2 = if ($code -eq "200") { "HTTP 200 without an add-on list" } else { Get-EsoHubReason $code $head }

    $code = Get-EsoHubV1List $body $head
    if ($code -eq "200" -and (Test-Path -LiteralPath $body)) { $global:ESOHUB_RECORDS = ConvertFrom-EsoHubV1 ([System.IO.File]::ReadAllText($body)) }
    if (@($global:ESOHUB_RECORDS).Count -gt 0) {
        $global:ESOHUB_API_USED = "v1"
        Remove-Item -LiteralPath $body, $head -Force -ErrorAction SilentlyContinue
        Log-Event "WARN" "ESO-Hub v2 add-on list failed ($whyV2); the v1 list answered."
        return $true
    }
    $whyV1 = if ($code -eq "200") { "HTTP 200 without an add-on list" } else { Get-EsoHubReason $code $head }
    Remove-Item -LiteralPath $body, $head -Force -ErrorAction SilentlyContinue

    $global:ESOHUB_FAIL = "v2: $whyV2, v1: $whyV1"
    $global:ESOHUB_BLOCKED = $global:ESOHUB_FAIL.Contains("Cloudflare")
    return $false
}

function Get-EsoHubLocalVersion($dir, $name) {
    foreach ($ext in @("txt", "addon")) {
        $f = Join-Path $dir "$name.$ext"
        if (!(Test-Path -LiteralPath $f)) { continue }
        foreach ($l in [System.IO.File]::ReadAllLines($f)) {
            if ($l -match 'IntVersion:[ \t]*([^ \t\r]*)') { return $matches[1] }
        }
        return ""
    }
    return ""
}

function Test-EsoHubNewer($srv, $loc) {
    if (!$srv) { return $false }
    if ("$srv$loc" -match '[^0-9]') { return ("$srv" -cne "$loc") }
    if (!$loc) { return $true }
    return ([decimal]::Parse($srv) -gt [decimal]::Parse($loc))
}

function Get-EsoHubFile($url, $out, $want) {
    Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
    $auth = @(Get-EsoHubAuthArgs)
    Invoke-EsoHubCurl $url (@("-s", "-f", "-L", "-m", "60", "-H", "User-Agent: $ESOHUB_V2_UA", "-H", "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION", "-H", "Accept:") + $auth + @("-o", $out)) | Out-Null
    if ($LASTEXITCODE -ne 0) { Invoke-EsoHubCurl $url @("-s", "-f", "-L", "-m", "30", "-A", $ESOHUB_V1_UA, "-o", $out) | Out-Null }
    if ($LASTEXITCODE -ne 0 -and $RAND_UA) { & curl.exe --http1.1 -s -f -L -m 30 -A "$RAND_UA" -o $out "$url" 2>$null }
    if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue; return 1 }
    if ($want) {
        $got = try { (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash } catch { "" }
        if ($got -and $got.ToLowerInvariant() -ne "$want".ToLowerInvariant()) {
            Log-Event "ERROR" "ESO-Hub download $url failed its checksum (expected $want, got $($got.ToLowerInvariant()))."
            Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
            return 2
        }
    }
    if (!(Test-ZipFile $out)) { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue; return 1 }
    return 0
}

function Get-EsoHubUploadResult([int]$rc, [string]$code, [string]$head, [string]$api) {
    if (!$code) { $code = "000" }
    $global:ESOHUB_UPLOAD_CODE = $code
    $n = 0; [void][int]::TryParse($code, [ref]$n)
    $hasHead = (Test-Path -LiteralPath $head)
    if ($rc -eq 0 -and $n -ge 200 -and $n -lt 300) { Remove-Item -LiteralPath $head -Force -ErrorAction SilentlyContinue; return $true }
    if ($rc -ne 0) { $why = "no answer (curl $rc)" }
    elseif ($n -ge 300 -and $n -lt 400) {
        $where = ""
        if ($hasHead) { $m = Select-String -LiteralPath $head -Pattern '^location: *(.+)$' | Select-Object -First 1; if ($m) { $where = $m.Matches[0].Groups[1].Value.Trim() } }
        $why = if ($where) { "HTTP $code, sent elsewhere ($where), so the scans never arrived" } else { "HTTP $code, sent elsewhere, so the scans never arrived" }
    } elseif ($code -eq "403" -and $hasHead -and (Select-String -LiteralPath $head -Pattern '^cf-mitigated:' -Quiet)) { $why = "HTTP 403, ESO-Hub's Cloudflare check" }
    elseif ($global:ESOHUB_UPLOAD_REPLY) { $why = "HTTP $code ($global:ESOHUB_UPLOAD_REPLY)" }
    else { $why = "HTTP $code" }
    $global:ESOHUB_UPLOAD_FAILS = if ($global:ESOHUB_UPLOAD_FAILS) { "$global:ESOHUB_UPLOAD_FAILS; API $api $why" } else { "API $api $why" }
    Remove-Item -LiteralPath $head -Force -ErrorAction SilentlyContinue
    return $false
}

function Read-EsoHubUploadReply([string]$reply) {
    $text = if (Test-Path -LiteralPath $reply) { [IO.File]::ReadAllText($reply) } else { "" }
    Remove-Item -LiteralPath $reply -Force -ErrorAction SilentlyContinue
    return (Get-ReplyExcerpt $text)
}

function Send-EsoHubUploadV2($url, [string[]]$files) {
    $found = @($files | ForEach-Object { Join-Path $SAVED_VAR_DIR $_ } | Where-Object { Test-Path -LiteralPath $_ })
    if ($found.Count -eq 0) { return $false }
    $zip = Join-Path $TEMP_DIR_ROOT "lttc_eh_upload.zip"
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    try {
        Compress-Archive -LiteralPath $found -DestinationPath $zip -Force -ErrorAction Stop
    } catch {
        Log-Event "WARN" "ESO-Hub v2 upload could not pack $($files -join ', ')."
        return $false
    }
    $auth = @(Get-EsoHubAuthArgs)
    $name = [guid]::NewGuid().ToString()
    $head = Join-Path $TEMP_DIR_ROOT "lttc_eh_head.txt"; $reply = Join-Path $TEMP_DIR_ROOT "lttc_eh_reply.txt"
    Remove-Item -LiteralPath $head, $reply -Force -ErrorAction SilentlyContinue
    $rb = New-Object byte[] 20
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb)
    $boundary = -join ($rb | ForEach-Object { $_.ToString("x2") })
    $form = Join-Path $TEMP_DIR_ROOT "lttc_eh_upload.form"
    $ascii = [Text.Encoding]::ASCII
    $fs = [IO.File]::Create($form)
    try {
        $b = $ascii.GetBytes("--$boundary`r`nContent-Disposition: form-data; name=`"server`"`r`n`r`nlive`r`n--$boundary`r`nContent-Disposition: form-data; name=`"archive`"; filename=`"$name.zip`"`r`nContent-Type: application/zip`r`n`r`n")
        $fs.Write($b, 0, $b.Length)
        $z = [IO.File]::ReadAllBytes($zip)
        $fs.Write($z, 0, $z.Length)
        $b = $ascii.GetBytes("`r`n--$boundary--`r`n")
        $fs.Write($b, 0, $b.Length)
    } finally { $fs.Close() }
    $size = (Get-Item -LiteralPath $form).Length
    $expect = if ($size -ge 1048576) { "Expect: 100-Continue" } else { "Expect:" }
    $code = (Invoke-EsoHubCurl $url (@("-s", "-m", "60", "-D", $head, "-o", $reply, "-w", '%{http_code}', "-H", "Accept:", "-H", "Content-Type: multipart/form-data; boundary=$boundary", "-H", "User-Agent: $ESOHUB_V2_UA", "-H", "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION") + $auth + @("-H", "Content-Length: $size", "-H", $expect, "--data-binary", "@$form"))) -join ""
    $rc = $LASTEXITCODE
    Remove-Item -LiteralPath $zip, $form -Force -ErrorAction SilentlyContinue
    $global:ESOHUB_UPLOAD_REPLY = Read-EsoHubUploadReply $reply; $global:ESOHUB_UPLOAD_API = "v2"; $global:ESOHUB_UPLOAD_URL = $url
    return (Get-EsoHubUploadResult $rc $code $head "v2")
}

function Get-EsoHubV1Target($url) {
    if ($global:EH_USER_TOKEN) { return "$url`?user_token=$global:EH_USER_TOKEN" }
    if ($global:ESOHUB_V1_EMPTY_TOKEN) { return "$url`?user_token=" }
    return "$url"
}

function Send-EsoHubUploadV1($url, [string[]]$files) {
    foreach ($f in $files) {
        while ($true) {
            $head = Join-Path $TEMP_DIR_ROOT "lttc_eh_head.txt"; $reply = Join-Path $TEMP_DIR_ROOT "lttc_eh_reply.txt"
            Remove-Item -LiteralPath $head, $reply -Force -ErrorAction SilentlyContinue
            $code = (Invoke-EsoHubCurl (Get-EsoHubV1Target $url) @("-s", "-m", "60", "-D", $head, "-o", $reply, "-w", '%{http_code}', "-A", $ESOHUB_V1_UA, "-F", "file=@$(Join-Path $SAVED_VAR_DIR $f)")) -join ""
            $rc = $LASTEXITCODE
            $global:ESOHUB_UPLOAD_REPLY = Read-EsoHubUploadReply $reply; $global:ESOHUB_UPLOAD_API = "v1"; $global:ESOHUB_UPLOAD_URL = $url
            $n = 0; [void][int]::TryParse("$code", [ref]$n)
            $cf = (Test-Path -LiteralPath $head) -and (Select-String -LiteralPath $head -Pattern '^cf-mitigated:' -Quiet)
            if ($rc -eq 0 -and -not $global:EH_USER_TOKEN -and -not $global:ESOHUB_V1_EMPTY_TOKEN -and -not ($n -ge 200 -and $n -lt 300) -and -not $cf) {
                $said = if ($global:ESOHUB_UPLOAD_REPLY) { ": $global:ESOHUB_UPLOAD_REPLY" } else { "" }
                $shown = if ($code) { $code } else { "000" }
                Log-Event "WARN" "ESO-Hub v1 refused $f without ?user_token= (HTTP $shown$said); sending it again with an empty ?user_token=, as the 6.0 script did."
                Remove-Item -LiteralPath $head -Force -ErrorAction SilentlyContinue
                $global:ESOHUB_V1_EMPTY_TOKEN = $true
                continue
            }
            break
        }
        if (-not (Get-EsoHubUploadResult $rc $code $head "v1")) { return $false }
    }
    return $true
}

function Send-EsoHubUpload($api, $endpoint, $send, $all, $folder = "") {
    $url = if ($endpoint -match '^https?://') { $endpoint } else { "$ESOHUB_API$endpoint" }
    $v1Ep = ""
    if ($api -ne "v1" -and $folder -and $global:ESOHUB_V1_EPS -and $global:ESOHUB_V1_EPS.ContainsKey($folder)) { $v1Ep = $global:ESOHUB_V1_EPS[$folder] }
    if (-not $v1Ep) { $v1Ep = $endpoint }
    $v1Url = if ($v1Ep -match '^https?://') { $v1Ep } else { "$ESOHUB_API$v1Ep" }
    $sendFiles = [string[]]@("$send".Split(';') | Where-Object { $_ })
    $allFiles = [string[]]@("$all".Split(';') | Where-Object { $_ })
    if ($sendFiles.Count -eq 0) { return $false }
    if ($allFiles.Count -eq 0) { $allFiles = $sendFiles }
    $global:ESOHUB_UPLOAD_FAILS = ""
    if ($api -ne "v1" -and (Send-EsoHubUploadV2 $url $allFiles)) { return $true }
    return (Send-EsoHubUploadV1 $v1Url $sendFiles)
}

function Get-EsoHubSentLines($lines) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($l in @($lines)) {
        $cut = "$l".IndexOf('|'); if ($cut -lt 1) { continue }
        $t = 0L; if (-not [long]::TryParse($l.Substring(0, $cut), [ref]$t) -or $t -le 0) { continue }
        $rest = $l.Substring($cut + 1)
        if ($rest.IndexOf("Listed$ESC[0m for ") -lt 0) { continue }
        $rest = $rest.Replace("Listed$ESC[0m for ", "Listing sent$ESC[0m for ").TrimEnd()
        $tag = " $ESC[34m[AVAILABLE]$ESC[0m"
        if ($rest.EndsWith($tag)) { $rest = $rest.Substring(0, $rest.Length - $tag.Length) }
        $out.Add("$t`tESO-Hub`t$rest")
    }
    return ,$out
}

function Get-EsoHubLoginReason($code, $head, $body) {
    if (!$code -or $code -eq "000") { return "no connection to ESO-Hub" }
    if (Test-EsoHubChallenge $head) { return "ESO-Hub's server answered with a Cloudflare check" }
    $msg = ""
    if ((Test-Path -LiteralPath $body) -and [System.IO.File]::ReadAllText($body) -match '"message" *: *"([^"]*)"') {
        $msg = $matches[1] -replace '[^\x20-\x7E]', '' -replace '\\', ''
        if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) }
    }
    $note = if ($msg) { " ($msg)" } else { "" }
    if ($code -in @("200", "401", "403", "422")) { return "ESO-Hub did not accept that username and password$note" }
    return "ESO-Hub answered HTTP $code$note"
}

function Get-EsoHubTokenFrom($body) {
    if (!(Test-Path -LiteralPath $body)) { return "" }
    if ([System.IO.File]::ReadAllText($body) -match '"token" *: *"([^"]*)"') { return $matches[1] }
    return ""
}

function Get-EsoHubToken($user, $pass) {
    $global:ESOHUB_TOKEN = ""; $global:ESOHUB_LOGIN_FAIL = ""; $global:ESOHUB_LOGIN_BLOCKED = $false
    $body = [System.IO.Path]::GetTempFileName(); $head = [System.IO.Path]::GetTempFileName()
    try {
        $basic = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("${user}:$pass"))
        $code = Invoke-EsoHubRequest $body $head "$ESOHUB_API/v2/api/request-token" @("-H", "Content-Length: 2", "-H", "Expect:", "--data-binary", "[]") @("header = `"Authorization: Basic $basic`"") @("-X", "POST", "-H", "Accept:", "-H", "Content-Type: application/json", "-H", "User-Agent: $ESOHUB_V2_UA", "-H", "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION")
        $token = Get-EsoHubTokenFrom $body
        $whyV2 = Get-EsoHubLoginReason $code $head $body
        if (!$token) {
            $form = "username=$([Uri]::EscapeDataString("$user"))&password=$([Uri]::EscapeDataString("$pass"))"
            $code = Invoke-EsoHubRequest $body $head "$ESOHUB_API/v1/api/login" @("-X", "POST", "-H", "User-Agent: $ESOHUB_V1_UA", "--data-urlencode", "client_system=$SYS_ID", "--data-urlencode", "client_version=1.0.9", "--data-urlencode", "client_version_int=1009", "--data-urlencode", "lang=en") @("data = `"$form`"")
            $token = Get-EsoHubTokenFrom $body
            if (!$token) {
                if ($whyV2.Contains("Cloudflare")) {
                    $global:ESOHUB_LOGIN_FAIL = Get-EsoHubLoginReason $code $head $body
                    $global:ESOHUB_LOGIN_BLOCKED = $global:ESOHUB_LOGIN_FAIL.Contains("Cloudflare")
                } else {
                    $global:ESOHUB_LOGIN_FAIL = $whyV2
                }
            }
        }
        $basic = $null; $form = $null
    } finally {
        Remove-Item -LiteralPath $body, $head -Force -ErrorAction SilentlyContinue
    }
    $global:ESOHUB_TOKEN = "$token"
    return $global:ESOHUB_TOKEN
}

function Get-EsoHubStatusText($uploaded, $uploadFails, $updated, $held, $wait, $dlFails) {
    $up = "No New Data"; $dl = "Up-to-date"
    if ($uploaded -gt 0) { $up = "Data Uploaded" }
    if ($uploadFails -gt 0) { $up = "Upload Failed" }
    if ($global:ENABLE_LOCAL_MODE) { $up = "Extracted (No Upload)" }
    if ($updated -gt 0) { $dl = "Updated" }
    if ($held) { $dl = "Out-of-date" }
    if ("$wait") { $dl = "Download Cooldown ($wait min)" }
    if ($dlFails -gt 0) { $dl = "Download Error" }
    return "$up, $dl"
}

function Open-EsoHubUrl($url) {
    try { Start-Process $url -ErrorAction Stop } catch { Log-Event "WARN" "Windows couldn't open $url in a browser ($($_.Exception.Message))." }
}

function Invoke-EsoHubCodePoll($code, $body, $head) {
    return (Invoke-EsoHubRequest $body $head "$ESOHUB_API/v2/api/request-token-with-code" @("-X", "POST", "-H", "User-Agent: $ESOHUB_V2_UA", "-H", "X-ESO-Hub-Client-Version: $ESOHUB_V2_VERSION", "-H", "Accept: application/json", "-H", "Content-Type: application/json") @('data = "{\"code\":\"' + $code + '\"}"'))
}

function Wait-EsoHubCodePoll($seconds) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $seconds) {
        $key = $null
        try { if ([Console]::KeyAvailable) { $key = [Console]::ReadKey($true) } } catch { }
        if ($null -ne $key -and $key.Key -eq [ConsoleKey]::Enter) { return $true }
        Start-Sleep -Milliseconds 100
    }
    return $false
}

function Get-EsoHubWaitText($seconds) {
    if ($seconds -ge 120) { return "$([int][Math]::Floor($seconds / 60)) minutes" }
    return "$seconds seconds"
}

function Get-EsoHubJsonText($body, $field, $max) {
    if (!(Test-Path -LiteralPath $body)) { return "" }
    if ([System.IO.File]::ReadAllText($body) -notmatch ('"' + $field + '" *: *"([^"]*)"')) { return "" }
    $v = $matches[1] -replace '[^\x20-\x7E]', '' -replace '\\', ''
    if ($v.Length -gt $max) { $v = $v.Substring(0, $max) }
    return $v
}

function Get-EsoHubCodeAnswer($code, $body) {
    if (!$code -or $code -eq "000") { return "no connection" }
    $msg = Get-EsoHubJsonText $body "message" 120
    if ($msg) { return "HTTP $code, $msg" }
    return "HTTP $code"
}

function Invoke-EsoHubCodeLogin {
    $global:ESOHUB_TOKEN = ""; $global:ESOHUB_LOGIN_USER = ""; $global:ESOHUB_LOGIN_FAIL = ""; $global:ESOHUB_LOGIN_BLOCKED = $false
    $code = [guid]::NewGuid().ToString()
    $body = [System.IO.Path]::GetTempFileName(); $head = [System.IO.Path]::GetTempFileName()
    try {
        $url = "$ESOHUB_LOGIN_PAGE$code"
        $http = Invoke-EsoHubCodePoll $code $body $head
        if (!$http -or $http -eq "000") {
            $global:ESOHUB_LOGIN_FAIL = "no connection to ESO-Hub"
            return $false
        }
        if (Test-EsoHubChallenge $head) {
            $global:ESOHUB_LOGIN_FAIL = "ESO-Hub's server answered with a Cloudflare check"; $global:ESOHUB_LOGIN_BLOCKED = $true
            return $false
        }
        Write-Host " $ESC[0;33mLog in to ESO-Hub in your browser $ESC[90m(opening it now)$ESC[0;33m and link this device when ESO-Hub asks.$ESC[0m"
        Write-Host " $ESC[90mIf no browser opens, open this address yourself:$ESC[0m $ESC[0;35m$url$ESC[0m"
        Open-EsoHubUrl $url
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        Write-Host " $ESC[36mWaiting for ESO-Hub to confirm the login $ESC[90m(up to $(Get-EsoHubWaitText $ESOHUB_CODE_SECONDS), Enter stops waiting)$ESC[36m...$ESC[0m"
        while ($true) {
            $http = Invoke-EsoHubCodePoll $code $body $head
            $token = Get-EsoHubTokenFrom $body
            if ($token) {
                $global:ESOHUB_TOKEN = $token
                $global:ESOHUB_LOGIN_USER = Get-EsoHubJsonText $body "username" 60
                break
            }
            if (Test-EsoHubChallenge $head) {
                $global:ESOHUB_LOGIN_FAIL = "ESO-Hub's server answered with a Cloudflare check"; $global:ESOHUB_LOGIN_BLOCKED = $true
                break
            }
            if ($sw.Elapsed.TotalSeconds -ge $ESOHUB_CODE_SECONDS) {
                $global:ESOHUB_LOGIN_FAIL = "ESO-Hub didn't confirm the login within $(Get-EsoHubWaitText $ESOHUB_CODE_SECONDS) (last answer: $(Get-EsoHubCodeAnswer $http $body))"
                break
            }
            if (Wait-EsoHubCodePoll $ESOHUB_CODE_POLL) {
                $global:ESOHUB_LOGIN_FAIL = "you stopped waiting"
                break
            }
        }
        $token = $null
    } finally {
        Remove-Item -LiteralPath $body, $head -Force -ErrorAction SilentlyContinue
    }
    return [bool]$global:ESOHUB_TOKEN
}
