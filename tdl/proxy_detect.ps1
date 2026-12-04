#requires -Version 5.1
<#
    proxy_detect.ps1  ——  自动探测本机正在工作的 HTTP 代理
    ------------------------------------------------------------
    背景：Clash / mihomo 的混合端口用户随时会改（7897 改成 7890 之类），
          tdl.bat / tdl_gui.ps1 / tagstat.js 都不该硬编码端口，统一走这里。

    探测顺序（命中即返回，每一步都做真实握手校验，不是只看端口有没有开）：
      1. mihomo 控制接口（命名管道 \\.\pipe\verge-mihomo 等）读 /configs 的 mixed-port
      2. Clash Verge 配置文件里的 mixed-port / port
      3. 常见本地代理端口列表逐个试

    校验方式：对本机端口发起 HTTP CONNECT t.me:443，只有真的回 200 才算可用。
             这样能排除「端口开着但不是 HTTP 代理」（socks 口、别家服务）。

    用法一（命令行）：
      powershell -NoProfile -ExecutionPolicy Bypass -File proxy_detect.ps1
          → 打印可用代理地址，如 http://127.0.0.1:7890；找不到则无输出，退出码 1
      ... -File proxy_detect.ps1 -Test "http://127.0.0.1:7897"
          → 只校验这一个地址，可用则原样打印，不可用退出码 1
      ... -File proxy_detect.ps1 -Json
          → {"proxy":"...","source":"pipe|yaml|probe","ms":1234}
      ... -File proxy_detect.ps1 -Timeout 8
          → 单次 CONNECT 校验超时秒数，默认 6

    用法二（被 tdl_gui.ps1 当库用，不启子进程、不闪窗口、不会被 exit 打断）：
      . .\proxy_detect.ps1 -Library
      $r = Find-WorkingProxy          # @{ proxy=...; source=...; ms=... }
#>
[CmdletBinding()]
param(
    [string]$Test = '',
    [switch]$Json,
    [int]$Timeout = 6,
    [switch]$Library
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

# ---------------- 基础工具 ----------------

function Test-TcpQuick([string]$HostName, [int]$Port, [int]$Ms = 200) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect($HostName, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($Ms)) { return $false }
        $c.EndConnect($ar)
        return $true
    } catch { return $false } finally { try { $c.Close() } catch { } }
}

# 通过代理做一次真实 CONNECT t.me:443，成功返回毫秒数，失败返回 -1
function Test-HttpProxy([string]$HostName, [int]$Port, [int]$Ms = 6000) {
    if (-not (Test-TcpQuick $HostName $Port 200)) { return -1 }
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $c.Connect($HostName, $Port)
        $c.ReceiveTimeout = $Ms
        $ns = $c.GetStream()
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $req = "CONNECT t.me:443 HTTP/1.1`r`nHost: t.me:443`r`nProxy-Connection: keep-alive`r`n`r`n"
        $b = [System.Text.Encoding]::ASCII.GetBytes($req)
        $ns.Write($b, 0, $b.Length)
        $ns.Flush()
        $buf = New-Object 'byte[]' 128
        $n = $ns.Read($buf, 0, $buf.Length)
        $sw.Stop()
        if ($n -le 0) { return -1 }
        $line = [System.Text.Encoding]::ASCII.GetString($buf, 0, $n)
        if ($line -match '^HTTP/1\.[01]\s+200') { return [int]$sw.ElapsedMilliseconds }
        return -1
    } catch { return -1 } finally { try { $c.Close() } catch { } }
}

function Get-ProxyPortOf([string]$Url) {
    if ($Url -eq '') { return 0 }
    if ($Url -notmatch '^[a-z]+://') { $Url = "http://$Url" }
    try {
        $u = [uri]$Url
        if ($u.Port -gt 0) { return $u.Port }
    } catch { }
    return 0
}

function Get-YamlPaths {
    return @(
        (Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\config.yaml'),
        (Join-Path $env:APPDATA 'io.github.clash-verge-rev\config.yaml'),
        (Join-Path $env:APPDATA 'clash-verge\config.yaml'),
        (Join-Path $env:APPDATA 'clash-nyanpasu\config.yaml'),
        (Join-Path $env:USERPROFILE '.config\clash\config.yaml'),
        (Join-Path $env:USERPROFILE '.config\mihomo\config.yaml')
    )
}

# ---------------- 来源 1：mihomo 控制接口（命名管道） ----------------

function Get-VerbeSecret {
    foreach ($f in (Get-YamlPaths)) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        try {
            $t = Get-Content -LiteralPath $f -Raw -Encoding UTF8 -ErrorAction Stop
            $m = [regex]::Match($t, '(?m)^\s*secret\s*:\s*(\S+)\s*$')
            if ($m.Success) {
                $v = $m.Groups[1].Value.Trim().Trim('"').Trim("'")
                if ($v -ne '' -and $v -ne 'set-your-secret') { return $v }
            }
        } catch { }
    }
    return ''
}

function Invoke-MihomoPipe {
    param([string]$PipeName, [string]$Secret, [string]$Path)
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PipeName, [System.IO.Pipes.PipeDirection]::InOut)
    try { $pipe.Connect(400) } catch { try { $pipe.Dispose() } catch { }; return $null }
    try {
        # mihomo 对 HTTP/1.1 回 chunked，这里固定 1.0 让服务端直接给裸 body
        $req = "GET $Path HTTP/1.0`r`nHost: localhost`r`nConnection: close`r`n"
        if ($Secret -ne '') { $req += "Authorization: Bearer $Secret`r`n" }
        $req += "`r`n"
        $bb = [System.Text.Encoding]::UTF8.GetBytes($req)
        $pipe.Write($bb, 0, $bb.Length)
        $pipe.Flush()
        $ms = New-Object System.IO.MemoryStream
        $buf = New-Object 'byte[]' 8192
        while ($true) {
            $n = $pipe.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            if ($ms.Length -gt 262144) { break }
        }
        $txt = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
        $i = $txt.IndexOf("`r`n`r`n")
        if ($i -lt 0) { return $null }
        $head = $txt.Substring(0, $i)
        if ($head -notmatch '^HTTP/1\.[01]\s+200') { return $null }
        return $txt.Substring($i + 4)
    } catch { return $null } finally { try { $pipe.Dispose() } catch { } }
}

function Get-PortsFromMihomo {
    $secret = Get-VerbeSecret
    foreach ($pn in @('verge-mihomo', 'clash-verge', 'mihomo', 'clash')) {
        foreach ($sec in @($secret, '')) {
            $body = Invoke-MihomoPipe -PipeName $pn -Secret $sec -Path '/configs'
            if ($null -eq $body) { continue }
            $ports = @()
            foreach ($k in @('mixed-port', 'port')) {
                $m = [regex]::Match($body, '"' + $k + '"\s*:\s*(\d+)')
                if ($m.Success) {
                    $p = [int]$m.Groups[1].Value
                    if ($p -gt 0 -and $ports -notcontains $p) { $ports += $p }
                }
            }
            if ($ports.Count -gt 0) { return $ports }
        }
    }
    return @()
}

# ---------------- 来源 2：配置文件 ----------------

function Get-PortsFromYaml {
    $ports = @()
    foreach ($f in (Get-YamlPaths)) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        try {
            $t = Get-Content -LiteralPath $f -Raw -Encoding UTF8 -ErrorAction Stop
            foreach ($k in @('mixed-port', 'port')) {
                $m = [regex]::Match($t, '(?m)^\s*' + $k + '\s*:\s*(\d+)')
                if ($m.Success) {
                    $p = [int]$m.Groups[1].Value
                    if ($p -gt 0 -and $ports -notcontains $p) { $ports += $p }
                }
            }
        } catch { }
    }
    return $ports
}

# ---------------- 来源 3：常见端口扫描 ----------------

$CommonProxyPorts = @(
    7890, 7891, 7897, 7898, 7899,   # Clash / Verge / mihomo 常见段
    1080, 1081,                     # 通用 HTTP 代理
    10808, 10809,                   # v2rayN
    2080, 2081,                     # nekoray / v2rayA
    8889,                           # Clash for Windows 老默认
    20171, 20172,                   # 部分客户端
    6152, 6153                      # Surge 风格
)

# ---------------- 统一入口：返回 @{ proxy; source; ms } ----------------

function Find-WorkingProxy([int]$TimeoutSec = 6) {
    $ms = $TimeoutSec * 1000
    $candidates = @()
    $fromApi = 0
    foreach ($p in (Get-PortsFromMihomo)) { if ($candidates -notcontains $p) { $candidates += $p } }
    $fromApi = $candidates.Count
    foreach ($p in (Get-PortsFromYaml)) { if ($candidates -notcontains $p) { $candidates += $p } }

    for ($i = 0; $i -lt $candidates.Count; $i++) {
        $p = $candidates[$i]
        $r = Test-HttpProxy '127.0.0.1' $p $ms
        if ($r -ge 0) {
            $src = 'yaml'
            if ($i -lt $fromApi) { $src = 'pipe' }
            return @{ proxy = "http://127.0.0.1:$p"; source = $src; ms = $r }
        }
    }
    foreach ($p in $CommonProxyPorts) {
        if ($candidates -contains $p) { continue }
        $r = Test-HttpProxy '127.0.0.1' $p $ms
        if ($r -ge 0) { return @{ proxy = "http://127.0.0.1:$p"; source = 'probe'; ms = $r } }
    }
    return @{ proxy = ''; source = 'not-found'; ms = -1 }
}

# ---------------- 命令行主流程（-Library 时整段跳过） ----------------

if (-not $Library) {

    function Emit([string]$Proxy, [string]$Source, [int]$Ms) {
        if ($Json) {
            $o = [ordered]@{ proxy = $Proxy; source = $Source; ms = $Ms }
            Write-Output ($o | ConvertTo-Json -Compress)
        } elseif ($Proxy -ne '') {
            Write-Output $Proxy
        }
        if ($Proxy -eq '') { exit 1 }
        exit 0
    }

    if ($Test -ne '') {
        $p = Get-ProxyPortOf $Test
        if ($p -le 0) { Emit '' 'invalid' -1 }
        $hostName = '127.0.0.1'
        try {
            $u = if ($Test -match '^[a-z]+://') { $Test } else { "http://$Test" }
            $hostName = ([uri]$u).Host
        } catch { }
        $ms = Test-HttpProxy $hostName $p ($Timeout * 1000)
        if ($ms -ge 0) { Emit ("http://{0}:{1}" -f $hostName, $p) 'given' $ms }
        Emit '' 'given-dead' -1
    }

    $r = Find-WorkingProxy $Timeout
    Emit $r.proxy $r.source $r.ms
}
