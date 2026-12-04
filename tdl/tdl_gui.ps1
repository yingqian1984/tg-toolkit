#requires -Version 5.1
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:TdlExe  = Join-Path $script:BaseDir 'tdl.exe'
$script:CfgFile = Join-Path $script:BaseDir 'tdl_gui.json'
$script:LogFile = Join-Path $env:TEMP 'tdl_gui_out.log'
$script:RunBat  = Join-Path $env:TEMP 'tdl_gui_run.cmd'
$script:Proc    = $null
$script:LastStatus = ''
$script:StallFrom = $null
$script:StallWarned = $false
$script:Clash = $null
$script:Fastest = $null

# 下载节奏控制：Telegram 对「短时间内大量取消息+取文件」会限流，
# 被限流后 tdl 默认 5 分钟重连超时 -> 界面表现为 0 B/s 长时间不动。
$script:CmdDelayMs  = 800    # 每个任务之间的间隔（毫秒）
$script:ReconnectTo = '90s'  # 单条连接无进展多久放弃并转到下一条

# ---------------- config ----------------
$cfg = @{
    dir = (Join-Path (Split-Path -Parent (Split-Path -Parent $script:BaseDir)) 'downloads\tdl')
    proxy = 'http://127.0.0.1:7890'
    ntp = 'ntp.aliyun.com'
    threads = 8
    conc = 2
    clash = 'http://127.0.0.1:9097'
    secret = ''
    group = ''
}
if (Test-Path $script:CfgFile) {
    try {
        $saved = Get-Content $script:CfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in 'dir','proxy','ntp','threads','conc','clash','secret','group') {
            if ($null -ne $saved.$k -and "$($saved.$k)" -ne '') { $cfg[$k] = $saved.$k }
        }
    } catch { }
}

function Save-Cfg {
    $o = [ordered]@{
        dir = $script:TxtDir.Text
        proxy = $script:TxtProxy.Text
        ntp = $script:TxtNtp.Text
        threads = [int]$script:NumThreads.Value
        conc = [int]$script:NumConc.Value
        clash = $script:TxtClash.Text
        secret = $script:TxtSecret.Text
        group = $(if ($script:CboGroup.SelectedItem) { "$($script:CboGroup.SelectedItem)" } else { $cfg.group })
    }
    try { ($o | ConvertTo-Json) | Set-Content -Path $script:CfgFile -Encoding UTF8 } catch { }
}

# ---------------- ui helpers ----------------
function New-Label($text, $x, $y, $w) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.Size = New-Object System.Drawing.Size($w, 20)
    $l.TextAlign = 'MiddleLeft'
    return $l
}

# ---------------- form ----------------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Telegram Downloader  -  tdl GUI'
$form.Size = New-Object System.Drawing.Size(828, 768)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'Sizable'
$form.MinimumSize = New-Object System.Drawing.Size(700, 660)
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$form.BackColor = [System.Drawing.Color]::FromArgb(250, 250, 252)

$lblLinks = New-Label '链接（每行一个；区间写 ...?comment=488484-488509）' 12 10 560
$txtLinks = New-Object System.Windows.Forms.TextBox
$txtLinks.Location = New-Object System.Drawing.Point(12, 32)
$txtLinks.Size = New-Object System.Drawing.Size(790, 86)
$txtLinks.Multiline = $true
$txtLinks.ScrollBars = 'Vertical'
$txtLinks.Anchor = 'Top,Left,Right'
$txtLinks.Font = New-Object System.Drawing.Font('Consolas', 9)
$txtLinks.Text = ''

$lblDir = New-Label '保存目录' 12 128 62
$txtDir = New-Object System.Windows.Forms.TextBox
$txtDir.Location = New-Object System.Drawing.Point(78, 125)
$txtDir.Size = New-Object System.Drawing.Size(644, 25)
$txtDir.Anchor = 'Top,Left,Right'
$txtDir.Text = $cfg.dir
$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Location = New-Object System.Drawing.Point(730, 124)
$btnBrowse.Size = New-Object System.Drawing.Size(72, 27)
$btnBrowse.Text = '浏览'
$btnBrowse.Anchor = 'Top,Right'

$lblProxy = New-Label '代理' 12 160 30
$txtProxy = New-Object System.Windows.Forms.TextBox
$txtProxy.Location = New-Object System.Drawing.Point(78, 157)
$txtProxy.Size = New-Object System.Drawing.Size(300, 25)
$txtProxy.Text = $cfg.proxy
$lblNtp = New-Label '校时' 392 160 34
$txtNtp = New-Object System.Windows.Forms.TextBox
$txtNtp.Location = New-Object System.Drawing.Point(428, 157)
$txtNtp.Size = New-Object System.Drawing.Size(200, 25)
$txtNtp.Text = $cfg.ntp

$lblThreads = New-Label '线程' 12 192 32
$numThreads = New-Object System.Windows.Forms.NumericUpDown
$numThreads.Location = New-Object System.Drawing.Point(48, 189)
$numThreads.Size = New-Object System.Drawing.Size(56, 25)
$numThreads.Minimum = 1
$numThreads.Maximum = 128
$numThreads.Value = [int]$cfg.threads
$lblConc = New-Label '并发' 116 192 32
$numConc = New-Object System.Windows.Forms.NumericUpDown
$numConc.Location = New-Object System.Drawing.Point(152, 189)
$numConc.Size = New-Object System.Drawing.Size(56, 25)
$numConc.Minimum = 1
$numConc.Maximum = 16
$numConc.Value = [int]$cfg.conc

$chkGroup = New-Object System.Windows.Forms.CheckBox
$chkGroup.Text = '相册整组 --group'
$chkGroup.Location = New-Object System.Drawing.Point(240, 190)
$chkGroup.Size = New-Object System.Drawing.Size(150, 24)
$chkTakeout = New-Object System.Windows.Forms.CheckBox
$chkTakeout.Text = '--takeout'
$chkTakeout.Location = New-Object System.Drawing.Point(398, 190)
$chkTakeout.Size = New-Object System.Drawing.Size(100, 24)
$chkServe = New-Object System.Windows.Forms.CheckBox
$chkServe.Text = '--serve'
$chkServe.Location = New-Object System.Drawing.Point(504, 190)
$chkServe.Size = New-Object System.Drawing.Size(90, 24)

# ---- Clash 节点测速行 ----
$lblClash = New-Label 'Clash' 12 258 40
$txtClash = New-Object System.Windows.Forms.TextBox
$txtClash.Location = New-Object System.Drawing.Point(52, 255)
$txtClash.Size = New-Object System.Drawing.Size(238, 25)
$txtClash.Text = $cfg.clash

$lblSecret = New-Label '密钥' 296 258 34
$txtSecret = New-Object System.Windows.Forms.TextBox
$txtSecret.Location = New-Object System.Drawing.Point(332, 255)
$txtSecret.Size = New-Object System.Drawing.Size(112, 25)
$txtSecret.Text = $cfg.secret

$lblGroup = New-Label '分组' 450 258 34
$cboGroup = New-Object System.Windows.Forms.ComboBox
$cboGroup.Location = New-Object System.Drawing.Point(486, 255)
$cboGroup.Size = New-Object System.Drawing.Size(158, 25)
$cboGroup.DropDownStyle = 'DropDownList'

$btnSpeed = New-Object System.Windows.Forms.Button
$btnSpeed.Location = New-Object System.Drawing.Point(652, 254)
$btnSpeed.Size = New-Object System.Drawing.Size(72, 27)
$btnSpeed.Text = '测速'

$btnFastest = New-Object System.Windows.Forms.Button
$btnFastest.Location = New-Object System.Drawing.Point(730, 254)
$btnFastest.Size = New-Object System.Drawing.Size(72, 27)
$btnFastest.Text = '用最快'
$btnFastest.Enabled = $false

$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Location = New-Object System.Drawing.Point(12, 222)
$btnStart.Size = New-Object System.Drawing.Size(122, 34)
$btnStart.Text = '开始下载'
$btnStart.BackColor = [System.Drawing.Color]::FromArgb(226, 241, 236)
$btnStart.FlatStyle = 'System'

$btnStop = New-Object System.Windows.Forms.Button
$btnStop.Location = New-Object System.Drawing.Point(144, 222)
$btnStop.Size = New-Object System.Drawing.Size(90, 34)
$btnStop.Text = '停止'
$btnStop.Enabled = $false

$btnOpenDir = New-Object System.Windows.Forms.Button
$btnOpenDir.Location = New-Object System.Drawing.Point(244, 222)
$btnOpenDir.Size = New-Object System.Drawing.Size(104, 34)
$btnOpenDir.Text = '打开目录'

# ---- 进度区：仿百度云的三段式（大小 / 状态+速度+剩余时间 / 胶囊进度条）----
# 表头行
$lblCapSize = New-Label '大小' 14 286 80
$lblCapSize.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.5)
$lblCapSize.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 168)

$lblCapState = New-Label '状态' 430 286 80
$lblCapState.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.5)
$lblCapState.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 168)

# 数值行
$lblSize = New-Label '0 MB / -- MB' 13 306 300
$lblSize.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10.5)
$lblSize.ForeColor = [System.Drawing.Color]::FromArgb(51, 51, 51)

$lblBolt = New-Label ([string][char]0x26A1) 430 306 20
$lblBolt.Font = New-Object System.Drawing.Font('Segoe UI Emoji', 10)
$lblBolt.ForeColor = [System.Drawing.Color]::FromArgb(255, 122, 69)

$lblSpeed = New-Label '0 B/S' 451 306 130
$lblSpeed.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10.5)
$lblSpeed.ForeColor = [System.Drawing.Color]::FromArgb(255, 122, 69)

$lblEta = New-Label '剩余时间: --:--:--' 590 306 212
$lblEta.Anchor = 'Top,Right'
$lblEta.TextAlign = 'MiddleRight'
$lblEta.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10.5)
$lblEta.ForeColor = [System.Drawing.Color]::FromArgb(51, 51, 51)

# 胶囊进度条（Panel + 自绘，标准 ProgressBar 上不了色）
$bar = New-Object System.Windows.Forms.Panel
$bar.Location = New-Object System.Drawing.Point(12, 336)
$bar.Size = New-Object System.Drawing.Size(790, 12)
$bar.Anchor = 'Top,Left,Right'
$bar.BackColor = [System.Drawing.Color]::FromArgb(250, 250, 252)

$lblPct = New-Label '0%' 700 284 100
$lblPct.Anchor = 'Top,Right'
$lblPct.TextAlign = 'MiddleRight'
$lblPct.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$lblPct.ForeColor = [System.Drawing.Color]::FromArgb(255, 122, 69)

$lblStatus = New-Label '就绪' 12 356 790
$lblStatus.Anchor = 'Top,Left,Right'
$lblStatus.ForeColor = [System.Drawing.Color]::FromArgb(90, 90, 100)
$lblStatus.AutoEllipsis = $true

$lblLog = New-Label '日志' 12 380 60

$btnClearLog = New-Object System.Windows.Forms.Button
$btnClearLog.Location = New-Object System.Drawing.Point(712, 376)
$btnClearLog.Size = New-Object System.Drawing.Size(90, 24)
$btnClearLog.Text = '清空日志'
$btnClearLog.Anchor = 'Top,Right'

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point(12, 402)
$txtLog.Size = New-Object System.Drawing.Size(790, 318)
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.ScrollBars = 'Vertical'
$txtLog.Anchor = 'Top,Bottom,Left,Right'
$txtLog.BackColor = [System.Drawing.Color]::White
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 9)

$form.Controls.AddRange(@(
    $lblLinks, $txtLinks, $lblDir, $txtDir, $btnBrowse,
    $lblProxy, $txtProxy, $lblNtp, $txtNtp,
    $lblThreads, $numThreads, $lblConc, $numConc,
    $chkGroup, $chkTakeout, $chkServe,
    $lblClash, $txtClash, $lblSecret, $txtSecret, $lblGroup, $cboGroup, $btnSpeed, $btnFastest,
    $btnStart, $btnStop, $btnOpenDir,
    $lblCapSize, $lblCapState, $lblSize, $lblBolt, $lblSpeed, $lblEta,
    $bar, $lblPct, $lblStatus, $lblLog, $btnClearLog, $txtLog
))

# ---------------- logic ----------------
function Add-Log($msg) {
    $ts = Get-Date -Format 'HH:mm:ss'
    $script:txtLog.AppendText("[$ts] $msg`r`n")
    $script:txtLog.SelectionStart = $script:txtLog.TextLength
    $script:txtLog.ScrollToCaret()
}

# ---------------- 进度区：格式化 / 绘制 ----------------
# 单位换算：统一到字节，再格式化回人类可读
function ConvertTo-ByteCount([double]$v, [string]$unit) {
    $u = $unit.ToUpper().Replace('IB', 'B').Replace(' ', '')
    switch -Regex ($u) {
        '^P' { return $v * 1PB }
        '^T' { return $v * 1TB }
        '^G' { return $v * 1GB }
        '^M' { return $v * 1MB }
        '^K' { return $v * 1KB }
        default { return $v }
    }
}

function Format-ByteCount([double]$b) {
    if ($b -lt 0) { return '-- MB' }
    # 刻意不用 N2：N2 会插千分位逗号（1,003.71 KB），和百度云那种写法不一致
    if ($b -ge 1TB) { return ('{0:0.00} TB' -f ($b / 1TB)) }
    if ($b -ge 1GB) { return ('{0:0.00} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:0.00} MB' -f ($b / 1MB)) }
    if ($b -ge 1KB) { return ('{0:0.00} KB' -f ($b / 1KB)) }
    return ('{0:0} B' -f $b)
}

# 速度串统一成 "6.65 MB/S" 的写法（tdl 给的是 xxx KB/s）
function Format-Speed([string]$s) {
    if ($s -eq '') { return '0 B/S' }
    $m = [regex]::Match($s, '([\d.]+)\s*([KMGTP]?i?B)', 'IgnoreCase')
    if (-not $m.Success) { return ($s -replace '\s+', ' ').ToUpper() }
    return ('{0} {1}/S' -f $m.Groups[1].Value, $m.Groups[2].Value.ToUpper().Replace('IB', 'B'))
}

# ETA 统一成 00:00:03（tdl 可能给 19s / 1m2s / 2h3m4s，也可能是 00:00:03）
function Format-Eta([string]$s) {
    if ($s -eq '') { return '--:--:--' }
    $t = $s.Trim()
    if ($t -match '^(\d{1,2}):(\d{1,2}):(\d{1,2})$') {
        return ('{0:00}:{1:00}:{2:00}' -f [int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
    }
    $sec = 0.0
    $ok = $false
    foreach ($p in @(@('(\d+(?:\.\d+)?)h', 3600), @('(\d+(?:\.\d+)?)m', 60), @('(\d+(?:\.\d+)?)s', 1))) {
        $mm = [regex]::Match($t, $p[0])
        if ($mm.Success) { $sec += [double]$mm.Groups[1].Value * $p[1]; $ok = $true }
    }
    if (-not $ok) { return '--:--:--' }
    $sec = [int][math]::Round($sec)
    return ('{0:00}:{1:00}:{2:00}' -f [int][math]::Floor($sec / 3600), [int][math]::Floor(($sec % 3600) / 60), [int]($sec % 60))
}

# 圆角矩形路径（胶囊条用，半径 = 高度一半）
function New-RoundRectPath([single]$x, [single]$y, [single]$w, [single]$h) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    if ($w -le 0 -or $h -le 0) { return $p }
    $d = $h
    if ($d -gt $w) { $d = $w }
    $r = $d / 2
    if ($w -le $h) {
        # 宽度不足时退化成竖条，避免 AddArc 参数反转
        $p.AddRectangle((New-Object System.Drawing.RectangleF($x, $y, $w, $h)))
        $p.CloseFigure()
        return $p
    }
    $p.AddArc($x, $y, $d, $h, 90, 180)
    $p.AddArc($x + $w - $d, $y, $d, $h, 270, 180)
    $p.CloseFigure()
    return $p
}

# 重绘胶囊进度条：轨道米色，进度橙→珊瑚渐变
function Update-Bar([double]$pct) {
    if ($null -eq $script:bar) { return }
    $w = $script:bar.Width
    $h = $script:bar.Height
    if ($w -lt 8 -or $h -lt 4) { return }
    if ($pct -lt 0) { $pct = 0 }
    if ($pct -gt 100) { $pct = 100 }
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear([System.Drawing.Color]::FromArgb(250, 250, 252))
        $track = New-RoundRectPath 0 0 $w $h
        $tb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(246, 236, 224))
        $g.FillPath($tb, $track)
        $tb.Dispose(); $track.Dispose()
        if ($pct -gt 0) {
            $fw = [single]($w * $pct / 100.0)
            if ($fw -lt $h) { $fw = [single]$h }
            if ($fw -gt $w) { $fw = [single]$w }
            $fp = New-RoundRectPath 0 0 $fw $h
            $rect = New-Object System.Drawing.RectangleF(0, 0, $fw, $h)
            $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                $rect,
                [System.Drawing.Color]::FromArgb(255, 209, 128),
                [System.Drawing.Color]::FromArgb(255, 128, 110),
                [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
            $g.FillPath($br, $fp)
            $br.Dispose(); $fp.Dispose()
        }
    } finally { $g.Dispose() }
    $old = $script:bar.BackgroundImage
    $script:bar.BackgroundImage = $bmp
    if ($null -ne $old) { try { $old.Dispose() } catch { } }
}

# 统一的进度入口：百分比数字 + 胶囊条 + 右上角百分比
function Set-Progress([double]$pct) {
    if ($pct -lt 0) { $pct = 0 }
    if ($pct -gt 100) { $pct = 100 }
    $script:BarPct = $pct
    Update-Bar $pct
    $script:lblPct.Text = ('{0:N1}%' -f $pct)
}

# 复位进度区（开始 / 停止时）
function Reset-ProgressArea {
    $script:TotalBytes = -1
    $script:TotalAtPct = -1
    $script:LastPctSeen = -1
    Set-Progress 0
    $script:lblSize.Text = '0 MB / -- MB'
    $script:lblSpeed.Text = '0 B/S'
    $script:lblEta.Text = '剩余时间: --:--:--'
}

# 解析一条 tdl 进度行，更新「已下载/总量、速度、剩余时间、百分比」
# 返回百分比（解析不到返回 -1）。GUI 与 PARSETEST 钩子共用同一份逻辑
function Apply-ProgressLine([string]$line) {
    $pct = -1.0

    # 完成行：done! [62.82 MB in 1m2s; 6.65 MB/s] —— 没有百分比，单独处理
    if ($line -match 'done!') {
        $dm0 = [regex]::Match($line, '([\d.]+)\s*([KMGTP]?i?B)')
        if ($dm0.Success) {
            $script:TotalBytes = ConvertTo-ByteCount -v ([double]$dm0.Groups[1].Value) -unit $dm0.Groups[2].Value
            $script:lblSize.Text = ('{0}/{0}' -f (Format-ByteCount $script:TotalBytes))
        }
        $script:lblSpeed.Text = '0 B/S'
        $script:lblEta.Text = '剩余时间: 00:00:00'
        $script:LastPctSeen = 100
        Set-Progress 100
        return 100.0
    }

    $pm = [regex]::Match($line, '(\d+(?:\.\d+)?)%\s*\[')
    if ($pm.Success) { $pct = [double]$pm.Groups[1].Value }

    # 百分比回落 = 换文件或重新开始，总量作废重估
    if ($pct -ge 0 -and $script:LastPctSeen -ge 0 -and $pct -lt $script:LastPctSeen - 1) {
        $script:TotalBytes = -1
        $script:TotalAtPct = -1
    }

    $inner = ''
    $im = [regex]::Match($line, '\]\s*\[([^\]]+)\]')
    if ($im.Success) { $inner = $im.Groups[1].Value }

    if ($inner -ne '') {
        # 已下载大小
        $doneB = -1.0
        $dm = [regex]::Match($inner, '([\d.]+)\s*([KMGTP]?i?B)')
        if ($dm.Success) {
            $doneB = ConvertTo-ByteCount -v ([double]$dm.Groups[1].Value) -unit $dm.Groups[2].Value
        }

        # 总量：优先用 tdl 明写的 "5.00 MB/62.82 MB"，否则反推
        $tm = [regex]::Match($inner, '[\d.]+\s*[KMGTP]?i?B\s*/\s*([\d.]+)\s*([KMGTP]?i?B)')
        if ($tm.Success) {
            $script:TotalBytes = ConvertTo-ByteCount -v ([double]$tm.Groups[1].Value) -unit $tm.Groups[2].Value
            $script:TotalAtPct = $pct
                    } elseif ($doneB -ge 0 -and $pct -ge 3) {
                        # 每涨 4% 才重估一次：反推误差 ∝ 1/百分比，频繁重估会让数字乱跳
                        # 百分比 < 3% 时反推误差太大（120KB/0.5% 会算出 23MB），宁可不显示
            if ($script:TotalBytes -lt 0 -or $pct -ge $script:TotalAtPct + 4) {
                $script:TotalBytes = $doneB * 100.0 / $pct
                $script:TotalAtPct = $pct
            }
        }

        # 速度
        $sm = [regex]::Match($inner, '([\d.]+\s*[KMGTP]?i?B/s)', 'IgnoreCase')
        if ($sm.Success) { $script:lblSpeed.Text = Format-Speed $sm.Groups[1].Value }

        # 剩余时间
        $em = [regex]::Match($inner, 'ETA[:：]?\s*([0-9hms.:]+)', 'IgnoreCase')
        if ($em.Success) { $script:lblEta.Text = '剩余时间: ' + (Format-Eta $em.Groups[1].Value) }

        # 大小 = 已下载/总量
        if ($doneB -ge 0) {
            $right = '-- MB'
            if ($script:TotalBytes -gt 0) { $right = Format-ByteCount $script:TotalBytes }
            $script:lblSize.Text = ('{0}/{1}' -f (Format-ByteCount $doneB), $right)
        }
    }

    if ($pct -ge 0) {
        $script:LastPctSeen = $pct
        Set-Progress $pct
    }
    return $pct
}

# 把 "...?comment=488484-488509" 这类区间行展开成逐条链接；其余行原样保留
function Expand-LinkLines([string[]]$lines) {
    $out = New-Object System.Collections.ArrayList
    foreach ($raw in $lines) {
        $t = $raw.Trim()
        if ($t -eq '') { continue }
        # 只有 ID 区间、没有链接前缀：原样保留，交给上层给出明确提示
        if ($t -match '^\d+\s*-\s*\d+$') { [void]$out.Add($t); continue }
        if ($t -match '^(.*?)(\d+)\s*-\s*(\d+)\s*$') {
            $pre = $Matches[1]
            $a = [long]$Matches[2]
            $b = [long]$Matches[3]
            if ($a -gt $b) { $x = $a; $a = $b; $b = $x }
            if (($b - $a) -gt 1000) { $b = $a + 1000 }   # 单行最多 1001 条，防止手滑
            for ($n = $a; $n -le $b; $n++) { [void]$out.Add($pre + $n) }
        } else {
            [void]$out.Add($t)
        }
    }
    return $out.ToArray()
}

function Remove-Ansi([string]$s) {
    if ([string]::IsNullOrEmpty($s)) { return '' }
    $e = [char]27
    # CSI 序列：ESC [ 参数 结束符（tdl 的 ESC[A / ESC[K 就属于这类）
    $s = [regex]::Replace($s, "$e\[[0-9;?]*[ -/]*[@-~]", '')
    # OSC 序列：ESC ] ... BEL 或 ST
    $s = [regex]::Replace($s, "$e\][^`a`r`n]*(?:`a|$e\\)?", '')
    # 其余两字节 ESC 序列
    $s = [regex]::Replace($s, "$e.", '')
    # 残余控制字符，保留 \r \n \t
    $s = [regex]::Replace($s, '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]', '')
    return $s
}

function Get-TailText {
    if (-not (Test-Path $script:LogFile)) { return '' }
    try {
        $fs = [System.IO.File]::Open($script:LogFile, 'Open', 'Read', 'ReadWrite')
        try {
            $len = $fs.Length
            if ($len -le 0) { return '' }
            $read = [Math]::Min($len, 8192)
            $fs.Position = $len - $read
            $buf = [byte[]]::new($read)
            [void]$fs.Read($buf, 0, $read)
        } finally { $fs.Close() }
        # 从任意字节偏移开始读，首行可能是半个 UTF-8 字符，丢到第一个换行为止
        $text = [System.Text.Encoding]::UTF8.GetString($buf)
        $nl = $text.IndexOf("`n")
        if ($nl -ge 0) { $text = $text.Substring($nl + 1) } else { $text = '' }
        return (Remove-Ansi $text)
    } catch { return '' }
}

# ---------------- Clash / mihomo control API ----------------
# 两种通道：HTTP 外部控制器（需在 Verge 里开启），或 mihomo 的命名管道（默认就有）

function Invoke-ClashHttp([string]$base, [string]$secret, [string]$method, [string]$path, [string]$body = '') {
    $req = [System.Net.HttpWebRequest]::Create("$base$path")
    $req.Method = $method
    $req.Timeout = 4000
    $req.ReadWriteTimeout = 12000
    $req.Proxy = $null          # 本机接口，绝不能走系统代理
    if ($secret -ne '') { $req.Headers.Add('Authorization', "Bearer $secret") }
    if ($body -ne '') {
        $bb = [System.Text.Encoding]::UTF8.GetBytes($body)
        $req.ContentType = 'application/json'
        $req.ContentLength = $bb.Length
        $st = $req.GetRequestStream()
        $st.Write($bb, 0, $bb.Length)
        $st.Close()
    }
    $code = 0
    $txt = ''
    try {
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd()
        $sr.Close(); $resp.Close()
    } catch [System.Net.WebException] {
        $er = $_.Exception.Response
        if ($null -eq $er) { throw }
        $code = [int]$er.StatusCode
        $sr = New-Object System.IO.StreamReader($er.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd()
        $sr.Close(); $er.Close()
    }
    return @{ code = $code; body = $txt }
}

function Invoke-ClashPipe([string]$pipeName, [string]$secret, [string]$method, [string]$path, [string]$body = '') {
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipeName, [System.IO.Pipes.PipeDirection]::InOut)
    $pipe.Connect(600)
    # 必须用 HTTP/1.0：mihomo 对 1.1 回 chunked，自己解分块容易出错
    $req = "$method $path HTTP/1.0`r`nHost: localhost`r`nContent-Type: application/json`r`nConnection: close`r`n"
    if ($secret -ne '') { $req += "Authorization: Bearer $secret`r`n" }
    if ($body -ne '') { $req += "Content-Length: $([System.Text.Encoding]::UTF8.GetByteCount($body))`r`n" }
    $req += "`r`n$body"
    $bb = [System.Text.Encoding]::UTF8.GetBytes($req)
    $pipe.Write($bb, 0, $bb.Length)
    $pipe.Flush()
    $ms = New-Object System.IO.MemoryStream
    $buf = New-Object 'byte[]' 16384
    while ($true) {
        $n = $pipe.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        $ms.Write($buf, 0, $n)
    }
    $pipe.Dispose()
    $raw = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
    $sep = $raw.IndexOf("`r`n`r`n")
    if ($sep -lt 0) { return @{ code = 0; body = $raw } }
    $head = $raw.Substring(0, $sep)
    $code = 0
    $parts = $head -split ' '
    if ($parts.Count -ge 2) { [void][int]::TryParse($parts[1], [ref]$code) }
    return @{ code = $code; body = $raw.Substring($sep + 4) }
}

function Find-ClashSecret {
    $cands = @(
        (Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\config.yaml'),
        (Join-Path $env:APPDATA 'io.github.clash-verge-rev\config.yaml'),
        (Join-Path $env:APPDATA 'clash-verge\config.yaml'),
        (Join-Path $env:USERPROFILE '.config\clash\config.yaml')
    )
    foreach ($f in $cands) {
        if (-not (Test-Path $f)) { continue }
        try {
            $line = Select-String -LiteralPath $f -Pattern '^secret:\s*(\S+)' -Encoding UTF8 | Select-Object -First 1
            if ($line) { return $line.Matches[0].Groups[1].Value.Trim('"', "'") }
        } catch { }
    }
    return ''
}

function Test-TcpPort([string]$hostName, [int]$port, [int]$ms = 400) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect($hostName, $port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($ms)) { return $false }
        $c.EndConnect($ar)
        return $true
    } catch { return $false } finally { $c.Close() }
}

# 依次尝试：配置的 HTTP 地址 → 命名管道；密钥先用手填的，再试配置文件里的
function Connect-Clash {
    $secret = $script:TxtSecret.Text.Trim()
    if ($secret -eq '') { $secret = Find-ClashSecret }
    $url = $script:TxtClash.Text.Trim()
    $targets = @()
    if ($url -ne '') {
        if ($url -notmatch '^https?://') { $url = "http://$url" }
        $url = $url.ToLower().TrimEnd('/')
        try {
            $u = [uri]$url
            $port = $u.Port
            if ($port -le 0) { $port = 80 }
            # 先花 400ms 探一下端口，没开就直接跳过，避免每个 HTTP 尝试等满超时
            if (Test-TcpPort $u.Host $port 400) { $targets += @{ mode = 'http'; target = $url } }
        } catch { }
    }
    foreach ($pn in @('verge-mihomo', 'clash-verge', 'mihomo', 'clash')) {
        $targets += @{ mode = 'pipe'; target = $pn }
    }
    foreach ($t in $targets) {
        foreach ($sec in @($secret, '')) {
            try {
                if ($t.mode -eq 'http') { $r = Invoke-ClashHttp $t.target $sec 'GET' '/version' }
                else { $r = Invoke-ClashPipe $t.target $sec 'GET' '/version' }
                if ($r.code -eq 200) {
                    $t.secret = $sec
                    return $t
                }
            } catch { }
        }
    }
    return $null
}

function Invoke-Clash([string]$method, [string]$path, [string]$body = '') {
    $ep = $script:Clash
    if ($null -eq $ep) { throw 'Clash 控制接口未连接' }
    if ($ep.mode -eq 'http') { return Invoke-ClashHttp $ep.target $ep.secret $method $path $body }
    return Invoke-ClashPipe $ep.target $ep.secret $method $path $body
}

# 切完节点后，真实测一次能不能打通 Telegram（Clash 的 204 测速不代表 TG 可用）
function Test-TelegramViaProxy([string]$proxyUrl) {
    try {
        $req = [System.Net.HttpWebRequest]::Create('https://t.me/')
        $req.Proxy = New-Object System.Net.WebProxy($proxyUrl)
        $req.Timeout = 10000
        $req.AllowAutoRedirect = $false
        $req.UserAgent = 'Mozilla/5.0'
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try { $resp = $req.GetResponse() } catch [System.Net.WebException] {
            if ($null -eq $_.Exception.Response) { throw }
            $resp = $_.Exception.Response
        }
        $sw.Stop()
        $code = [int]$resp.StatusCode
        $resp.Close()
        return @{ ok = $true; ms = $sw.ElapsedMilliseconds; code = $code }
    } catch {
        return @{ ok = $false; msg = $_.Exception.Message }
    }
}

$script:TxtDir = $txtDir
$script:TxtProxy = $txtProxy
$script:TxtNtp = $txtNtp
$script:NumThreads = $numThreads
$script:NumConc = $numConc
$script:txtLog = $txtLog
$script:lblStatus = $lblStatus
$script:lblPct = $lblPct
$script:bar = $bar
$script:lblSize = $lblSize
$script:lblSpeed = $lblSpeed
$script:lblEta = $lblEta
# 进度区状态：TotalBytes = 当前文件的估算总大小（-1 未知）
#             TotalAtPct = 上次估算时的百分比；LastPctSeen = 上次百分比（用于识别换文件）
$script:TotalBytes = -1
$script:TotalAtPct = -1
$script:LastPctSeen = -1
$script:BarPct = 0
$script:btnStart = $btnStart
$script:btnStop = $btnStop
$script:BtnOpenDir = $btnOpenDir
$script:ChkGroup = $chkGroup
$script:ChkTakeout = $chkTakeout
$script:ChkServe = $chkServe
$script:TxtLinks = $txtLinks
$script:TxtClash = $txtClash
$script:TxtSecret = $txtSecret
$script:CboGroup = $cboGroup
$script:btnSpeed = $btnSpeed
$script:btnFastest = $btnFastest
$script:btnClearLog = $btnClearLog
$script:Batches = @()
$script:BatchNo = 0

# ---------------- 代理端口自愈 ----------------
# Clash / mihomo 的混合端口用户随时会改，配置里存下来的固定值迟早失效。
# 启动时先看端口在不在听；不在听就调 proxy_detect.ps1 自动探测一次
# （mihomo 命名管道里的 mixed-port → Verge config.yaml → 扫常见端口，
#   每个候选都对 t.me 做真实 CONNECT 校验），探到就回写界面 + 配置文件。
function Get-ProxyPortOf([string]$u) {
    if ($u -eq '') { return 0 }
    if ($u -notmatch '^[a-z]+://') { $u = "http://$u" }
    try {
        $x = [uri]$u
        if ($x.Port -gt 0) { return $x.Port }
    } catch { }
    return 0
}

function Repair-Proxy([string]$cur) {
    $p = Get-ProxyPortOf $cur
    if ($p -le 0) { return '' }                          # 空 = 用户主动选直连，不动
    if (Test-TcpPort '127.0.0.1' $p 150) { return '' }   # 端口在听，尊重用户填的值
    $det = Join-Path $script:BaseDir 'proxy_detect.ps1'
    if (-not (Test-Path $det)) { return '' }
    try {
        # 当库用：直接点引入，不启子进程（无黑窗、无 1.2 秒启动开销，也不会被脚本里的 exit 带死）
        . $det -Library
        $r = Find-WorkingProxy 6
        if ($null -ne $r -and "$($r.proxy)" -ne '') { return "$($r.proxy)" }
    } catch { }
    return ''
}

$autoProxy = Repair-Proxy $script:TxtProxy.Text
if ($autoProxy -ne '' -and $autoProxy -ne $script:TxtProxy.Text) {
    $oldProxy = $script:TxtProxy.Text
    $script:TxtProxy.Text = $autoProxy
    Save-Cfg
    Add-Log ("代理端口已自动探测：{0} -> {1}（原端口无监听，多半是 Clash 改过端口）" -f $oldProxy, $autoProxy)
}

$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '选择保存目录'
    if (Test-Path $script:TxtDir.Text) { $dlg.SelectedPath = $script:TxtDir.Text }
    if ($dlg.ShowDialog() -eq 'OK') { $script:TxtDir.Text = $dlg.SelectedPath }
})

$BtnOpenDir.Add_Click({
    $d = $script:TxtDir.Text
    if (Test-Path $d) { Start-Process 'explorer.exe' $d }
    else { [System.Windows.Forms.MessageBox]::Show('目录不存在：' + $d) }
})

$btnClearLog.Add_Click({
    $script:txtLog.Clear()
    $ts = Get-Date -Format 'HH:mm:ss'
    $script:txtLog.AppendText("[$ts] 日志已清空`r`n")
})

# 启动当前批次（$script:BatchNo 从 0 起）。分批是为了避开 cmd 命令行 8191 字符上限
function Start-Batch {
    $urls = @($script:Batches[$script:BatchNo])
    $no = $script:BatchNo + 1
    $total = $script:Batches.Count
    $script:BatchNo = $no

    $dir = $script:TxtDir.Text.Trim()
    if ($dir -eq '') { $dir = '.' }

    $parts = @('dl')
    foreach ($u in $urls) { $parts += '-u'; $parts += "`"$u`"" }
    $parts += '-d'; $parts += "`"$dir`""
    $parts += '-t'; $parts += "$([int]$script:NumThreads.Value)"
    $parts += '-l'; $parts += "$([int]$script:NumConc.Value)"
    $parts += '--skip-same'
    # 主动降速 + 缩短重连超时，见文件头部注释
    $parts += '--delay'; $parts += "$($script:CmdDelayMs)ms"
    $parts += '--reconnect-timeout'; $parts += $script:ReconnectTo
    if ($script:TxtNtp.Text.Trim() -ne '') { $parts += '--ntp'; $parts += $script:TxtNtp.Text.Trim() }
    if ($script:TxtProxy.Text.Trim() -ne '') { $parts += '--proxy'; $parts += "`"$($script:TxtProxy.Text.Trim())`"" }
    if ($script:ChkGroup.Checked)   { $parts += '--group' }
    if ($script:ChkTakeout.Checked) { $parts += '--takeout' }
    if ($script:ChkServe.Checked)   { $parts += '--serve' }
    $argStr = $parts -join ' '

    # 第一批覆盖日志，后面几批追加
    $redir = '>'
    if ($no -gt 1) { $redir = '>>' }
    $bat = "@echo off`r`n`"$($script:TdlExe)`" $argStr $redir `"$($script:LogFile)`" 2>&1`r`n"
    try { $bat | Set-Content -Path $script:RunBat -Encoding Default } catch { }

    if ($total -gt 1) { Add-Log "—— 第 $no/$total 批（$($urls.Count) 条）——" }
    Add-Log "命令：tdl.exe $argStr"

    $script:LastStatus = ''
    $script:LastDone = ''
    $script:StallFrom = $null
    $script:StallWarned = $false
    Reset-ProgressArea
    $script:lblStatus.Text = "启动中...（$no/$total）"

    try {
        $script:Proc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "`"$($script:RunBat)`"" -WindowStyle Hidden -PassThru
    } catch {
        Add-Log "启动失败：$($_.Exception.Message)"
        $script:btnStart.Enabled = $true
        $script:btnStop.Enabled = $false
        return
    }
    $script:btnStart.Enabled = $false
    $script:btnStop.Enabled = $true
    $script:Timer.Start()
}

$btnStart.Add_Click({
    if ($script:Proc -and -not $script:Proc.HasExited) { return }

    $lines = @()
    foreach ($line in ($script:TxtLinks.Text -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -ne '') { $lines += $t }
    }
    if ($lines.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show('请先填入至少一个链接。', '提示')
        return
    }
    if (-not (Test-Path $script:TdlExe)) {
        [System.Windows.Forms.MessageBox]::Show("找不到 tdl.exe：`r`n$($script:TdlExe)", '错误')
        return
    }

    # 只有数字区间、没有链接前缀，多半是漏粘了 URL
    $bare = @($lines | Where-Object { $_ -match '^\d+\s*-\s*\d+$' })
    if ($bare.Count -gt 0) {
        [System.Windows.Forms.MessageBox]::Show("下面这行只有 ID 区间，缺少链接：`r`n$($bare -join "`r`n")`r`n`r`n请写成完整形式，例如：`r`nhttps://t.me/example_channel/4639?comment=488484-488509", '提示')
        return
    }

    $urls = @(Expand-LinkLines $lines)
    if ($urls.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show('没有解析出有效链接。', '提示')
        return
    }
    if ($urls.Count -gt 1000) {
        [System.Windows.Forms.MessageBox]::Show("展开后共 $($urls.Count) 条，超过 1000 条上限，请缩小范围。", '提示')
        return
    }

    $dir = $script:TxtDir.Text.Trim()
    if ($dir -eq '') { $dir = '.' }
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    # 50 条一批实测会在取消息阶段被限流（3 分钟一条都下不来），25 条稳定
    $CHUNK = 25
    $script:Batches = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $urls.Count; $i += $CHUNK) {
        $j = [Math]::Min($i + $CHUNK - 1, $urls.Count - 1)
        [void]$script:Batches.Add(@($urls[$i..$j]))
    }
    $script:BatchNo = 0

    if (Test-Path $script:LogFile) { Remove-Item $script:LogFile -Force -ErrorAction SilentlyContinue }

    $script:txtLog.Clear()
    Add-Log "开始：$($urls.Count) 个链接"
    if ($urls.Count -ne $lines.Count) { Add-Log "区间已展开：$($lines.Count) 行 → $($urls.Count) 条" }
    Add-Log "目录：$dir"
    Add-Log "分批：$($script:Batches.Count) 批（每批 ≤ $CHUNK 条）"

    Start-Batch
    Save-Cfg
})

$btnStop.Add_Click({
    if ($script:Proc -and -not $script:Proc.HasExited) {
        & taskkill /PID $script:Proc.Id /T /F 2>$null | Out-Null
        Add-Log '已请求停止'
    }
    $script:Timer.Stop()
    $script:Batches = @()
    $script:BatchNo = 0
    Reset-ProgressArea
    $script:lblStatus.Text = '已停止'
    $script:btnStart.Enabled = $true
    $script:btnStop.Enabled = $false
})

# ---------------- Clash 测速 / 选节点 ----------------
$btnSpeed.Add_Click({
    $script:Fastest = $null
    $script:btnFastest.Enabled = $false
    $script:Clash = $null
    $script:lblStatus.Text = '正在连接 Clash 控制接口...'
    [System.Windows.Forms.Application]::DoEvents()

    $ep = Connect-Clash
    if ($null -eq $ep) {
        Add-Log 'Clash 控制接口连接失败'
        Add-Log '检查：Clash Verge → 设置 → 外部控制 是否开启（端口默认 9097）；Verge 是否在运行'
        $script:lblStatus.Text = 'Clash 未连接'
        return
    }
    $script:Clash = $ep
    if ($ep.mode -eq 'http') { Add-Log "Clash 已连接：HTTP $($ep.target)" }
    else { Add-Log "Clash 已连接：命名管道 $($ep.target)" }

    try { $r = Invoke-Clash 'GET' '/proxies' } catch {
        Add-Log "读取分组失败：$($_.Exception.Message)"
        $script:lblStatus.Text = '读取分组失败'
        return
    }
    if ($r.code -ne 200) {
        Add-Log "读取分组失败：HTTP $($r.code)"
        $script:lblStatus.Text = '读取分组失败'
        return
    }
    $d = $r.body | ConvertFrom-Json

    $names = @()
    foreach ($pr in $d.proxies.PSObject.Properties) {
        if ($pr.Value.type -eq 'Selector') { $names += $pr.Name }
    }
    if ($names.Count -eq 0) {
        Add-Log '没有找到 Selector 分组，无法测速'
        return
    }
    $prev = "$($script:CboGroup.SelectedItem)"
    $script:CboGroup.Items.Clear()
    foreach ($n in ($names | Sort-Object)) { [void]$script:CboGroup.Items.Add($n) }
    $want = $prev
    if ($want -eq '' -or -not $script:CboGroup.Items.Contains($want)) {
        $want = $cfg.group
        if ($want -eq '' -or -not $script:CboGroup.Items.Contains($want)) {
            if ($script:CboGroup.Items.Contains('Proxy')) { $want = 'Proxy' }
            else { $want = $script:CboGroup.Items[0] }
        }
    }
    $script:CboGroup.SelectedItem = $want
    $g = "$($script:CboGroup.SelectedItem)"

    $nowNode = ''
    try { $nowNode = "$($d.proxies.PSObject.Properties[$g].Value.now)" } catch { }

    $tu = [uri]::EscapeDataString('http://www.gstatic.com/generate_204')
    $script:lblStatus.Text = "正在测速：$g（内核并发，约 2-5 秒）..."
    [System.Windows.Forms.Application]::DoEvents()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try { $r2 = Invoke-Clash 'GET' "/group/$([uri]::EscapeDataString($g))/delay?url=$tu&timeout=3000" }
    catch {
        Add-Log "测速请求失败：$($_.Exception.Message)"
        $script:lblStatus.Text = '测速请求失败'
        return
    }
    $sw.Stop()
    if ($r2.code -ne 200) {
        Add-Log "测速失败：HTTP $($r2.code) $($r2.body)"
        if ($r2.code -eq 404) { Add-Log '当前内核不支持 /group/delay，请升级 Clash Verge 内核' }
        $script:lblStatus.Text = '测速失败'
        return
    }

    $map = $r2.body | ConvertFrom-Json
    $rows = @()
    foreach ($p in $map.PSObject.Properties) {
        $v = 0
        [void][int]::TryParse("$($p.Value)", [ref]$v)
        $rows += [pscustomobject]@{ name = $p.Name; ms = $v }
    }
    $alive = @($rows | Where-Object { $_.ms -gt 0 } | Sort-Object ms)
    $dead = @($rows | Where-Object { $_.ms -le 0 }).Count
    Add-Log ("测速分组 [$g]：{0} 个可用，{1} 个超时，耗时 {2:N1}s" -f $alive.Count, $dead, ($sw.Elapsed.TotalSeconds))
    foreach ($x in ($alive | Select-Object -First 10)) {
        Add-Log ("  {0,5} ms   {1}" -f $x.ms, $x.name)
    }
    if ($alive.Count -eq 0) {
        Add-Log '全部节点超时，可能是节点全挂或本地网络中断'
        $script:lblStatus.Text = '全部节点超时'
        return
    }

    $top = $alive[0]
    $script:Fastest = @{ group = $g; name = $top.name; ms = $top.ms }
    $script:btnFastest.Enabled = $true
    $script:lblStatus.Text = ("最快：{0}  ({1} ms)   当前：{2}" -f $top.name, $top.ms, $nowNode)
})

$btnFastest.Add_Click({
    if ($null -eq $script:Fastest) {
        [System.Windows.Forms.MessageBox]::Show('请先点「测速」。', '提示')
        return
    }
    $f = $script:Fastest
    $body = (@{ name = $f.name } | ConvertTo-Json -Compress)
    try { $r = Invoke-Clash 'PUT' "/proxies/$([uri]::EscapeDataString($f.group))" $body }
    catch {
        Add-Log "切换失败：$($_.Exception.Message)"
        return
    }
    if ($r.code -ne 204 -and $r.code -ne 200) {
        Add-Log "切换失败：HTTP $($r.code) $($r.body)"
        return
    }

    $now = $f.name
    try {
        $rr = Invoke-Clash 'GET' "/proxies/$([uri]::EscapeDataString($f.group))"
        $now = "$(($rr.body | ConvertFrom-Json).now)"
    } catch { }
    Add-Log ("已切换 [{0}] → {1}（{2} ms）" -f $f.group, $now, $f.ms)

    $purl = $script:TxtProxy.Text.Trim()
    if ($purl -ne '') {
        $t = Test-TelegramViaProxy $purl
        if ($t.ok) {
            Add-Log ("Telegram 连通性：正常，HTTP {0}，{1} ms" -f $t.code, $t.ms)
            $script:lblStatus.Text = "已切换：$now（$($f.ms) ms）｜Telegram $($t.ms) ms"
        } else {
            Add-Log "Telegram 连通性：失败（$($t.msg)）——节点可能只对 204 探测有效"
            $script:lblStatus.Text = "已切换：$now，但 Telegram 连不上，建议换一个节点"
        }
    } else {
        $script:lblStatus.Text = "已切换：$now（$($f.ms) ms）"
    }
})

# ---------------- poll timer ----------------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 300

$timer.Add_Tick({
    try {
        $tail = Get-TailText
        if ($tail -ne '') {
            $segs = $tail -split "[\r\n]"
            $line = ''
            for ($i = $segs.Count - 1; $i -ge 0; $i--) {
                if ($segs[$i] -match '\d+(?:\.\d+)?%\s*\[|done!') { $line = $segs[$i]; break }
            }

            if ($line -ne '') {
                # ---- 解析进度行 ----
                # tdl 实际格式（mpb 渲染）：27.8% [====>   ] [5.00 MB in 7.085s; ~ETA: 19s; 722.63 KB/s]
                # 只有「已下载」，没有总量，所以总量用 已下载/百分比 反推（见下）
                $pct = Apply-ProgressLine $line
                # ---- 状态行（保留原来的文本化展示）----
                $txt = $line.Trim()
                if ($txt -match '(\d+(?:\.\d+)?)%\s*\[[^\]]*\]\s*\[([^\]]+)\]') {
                    $txt = ('{0}%    {1}' -f $Matches[1], ($Matches[2] -replace '\s+', ' '))
                } elseif ($txt -match 'done!\s*\[([^\]]+)\]') {
                    $txt = ('已完成    ' + ($Matches[1] -replace '\s+', ' '))
                } else {
                    $txt = ($txt -replace '\s{2,}', '  ')
                }
                if ($txt.Length -gt 150) { $txt = $txt.Substring(0, 150) }
                if ($txt -ne $script:LastStatus) {
                    $script:LastStatus = $txt
                    $script:lblStatus.Text = $txt
                }
                if ($line -match 'done!' -and $script:LastDone -ne $line) {
                    $script:LastDone = $line
                    Set-Progress 100
                    if ($script:TotalBytes -gt 0) {
                        $all = Format-ByteCount $script:TotalBytes
                        $script:lblSize.Text = ('{0}/{0}' -f $all)
                    }
                    $script:lblSpeed.Text = '0 B/S'
                    $script:lblEta.Text = '剩余时间: 00:00:00'
                    Add-Log (($line -replace '\s+', ' ').Trim())
                }
            }
        }

        # ---- 停滞检测：速度长期 0 B/s 基本就是当前节点不通 ----
        if ($script:Proc -and -not $script:Proc.HasExited -and $tail -match '(?<![\d.])0(?:\.0+)?\s*B/s') {
            if ($null -eq $script:StallFrom) { $script:StallFrom = Get-Date }
            $stall = [int]((Get-Date) - $script:StallFrom).TotalSeconds
            if ($stall -ge 60) {
                $script:lblStatus.Text = "停滞 ${stall}s（0 B/s）—— 建议点「测速」换节点"
                if (-not $script:StallWarned) {
                    $script:StallWarned = $true
                    Add-Log '检测到 60 秒没有任何下载速度，多半是当前节点不通。可以点「测速」→「用最快」，再重新点「开始下载」（已下的文件会被跳过）。'
                }
            }
        } else {
            $script:StallFrom = $null
        }

        if ($script:Proc -and $script:Proc.HasExited) {
            $script:Timer.Stop()
            $code = $script:Proc.ExitCode
            if ($code -eq 0) {
                Set-Progress 100
                if ($script:TotalBytes -gt 0) {
                    $all = Format-ByteCount $script:TotalBytes
                    $script:lblSize.Text = ('{0}/{0}' -f $all)
                }
                $script:lblSpeed.Text = '0 B/S'
                $script:lblEta.Text = '剩余时间: 00:00:00'
                if ($script:LastStatus -eq '') { $script:lblStatus.Text = '全部完成' }
                Add-Log '完成，退出码 0'
            } else {
                $script:lblStatus.Text = "失败，退出码 $code"
                Add-Log "失败，退出码 $code（时钟偏差 / 代理不通 / 链接失效 是常见原因）"
            }
            # 还有下一批就接着跑，按钮状态先不动
            if ($script:BatchNo -lt @($script:Batches).Count) {
                Add-Log "第 $($script:BatchNo) 批结束（退出码 $code），继续下一批"
                Start-Batch
                return
            }

            $script:btnStart.Enabled = $true
            $script:btnStop.Enabled = $false
        }
    } catch {
        try { "TICKERR: $($_.Exception.Message)" | Out-File (Join-Path $env:TEMP 'tdl_gui_debug.txt') -Append -Encoding UTF8 } catch { }
    }
})

$script:Timer = $timer

$form.Add_FormClosing({
    if ($script:Proc -and -not $script:Proc.HasExited) {
        & taskkill /PID $script:Proc.Id /T /F 2>$null | Out-Null
    }
    Save-Cfg
})

$txtLinks.Focus() | Out-Null

# 截图/演示用：灌一条假的进度行，界面直接呈现下载中状态（不联网、不下载）
if ($env:TDL_GUI_DEMO) {
    $null = Apply-ProgressLine '37.4% [=========>     ] [37.75 MB in 5.7s; ~ETA: 3s; 6.65 MB/s]'
    $script:lblStatus.Text = '37.4%    37.75 MB in 5.7s; ~ETA: 3s; 6.65 MB/s'
}

# 进度条是自绘的位图，初始化和窗口拉伸时都要重画（否则是空白窗体色，或位图被拉伸糊掉）
$bar.Add_Resize({ try { Update-Bar $script:BarPct } catch { } })
try { Update-Bar 0 } catch { }

if ($env:TDL_GUI_LAYOUTTEST -eq '1') {
    # 打印关键控件的实际边界，用来核对进度区排版有没有压字/出界（不显示窗口）
    Write-Output ("CLIENT = {0} x {1}" -f $form.ClientSize.Width, $form.ClientSize.Height)
    $names = @('大小表头', '状态表头', '大小值', '闪电', '速度', '剩余时间', '进度条', '百分比', '状态行', '日志标题', '清空日志', '日志框')
    $ctrls = @($lblCapSize, $lblCapState, $lblSize, $lblBolt, $lblSpeed, $lblEta, $bar, $lblPct, $lblStatus, $lblLog, $btnClearLog, $txtLog)
    for ($i = 0; $i -lt $ctrls.Count; $i++) {
        $c = $ctrls[$i]
        Write-Output ("{0,-8} L={1,4} T={2,4} R={3,4} B={4,4}  {5}x{6}" -f $names[$i], $c.Left, $c.Top, ($c.Left + $c.Width), ($c.Top + $c.Height), $c.Width, $c.Height)
    }
    try { $form.Dispose() } catch { }
    return
}

if ($env:TDL_GUI_PARSETEST) {
    # 用假进度行验证解析/格式化，不联网、不下载
    #   $env:TDL_GUI_PARSETEST = '27.8% [==>  ] [5.00 MB in 7.085s; ~ETA: 19s; 722.63 KB/s]'
    # 多行用 || 分隔；会依次喂给同一个会话，便于验证总量估算与换文件复位
    foreach ($one in @($env:TDL_GUI_PARSETEST -split '\|\|')) {
        if ($one.Trim() -eq '') { continue }
        $null = Apply-ProgressLine $one.Trim()   # 必须接住返回值，否则它会混进输出流
        Write-Output ("IN   : " + $one.Trim())
        Write-Output ("PCT  : " + $script:BarPct)
        Write-Output ("SIZE : " + $script:lblSize.Text)
        Write-Output ("SPEED: " + $script:lblSpeed.Text)
        Write-Output ("ETA  : " + $script:lblEta.Text)
        Write-Output ''
    }
    try { $form.Dispose() } catch { }
    return
}

if ($env:TDL_GUI_SELFTEST -eq '1') {
    Write-Output 'SELFTEST OK'
    try { $form.Dispose() } catch { }
    return
}

if ($env:TDL_GUI_RANGETEST) {
    $lines = @($env:TDL_GUI_RANGETEST -split ';')
    $r = @(Expand-LinkLines $lines)
    Write-Output "COUNT=$($r.Count)"
    if ($r.Count -gt 0) {
        Write-Output ("FIRST=" + $r[0])
        Write-Output ("LAST="  + $r[$r.Count - 1])
    }
    try { $form.Dispose() } catch { }
    return
}

if ($env:TDL_GUI_SPEEDTEST -eq '1') {
    $st = New-Object System.Windows.Forms.Timer
    $st.Interval = 900
    $st.Add_Tick({ $script:STimer.Stop(); $script:btnSpeed.PerformClick() })
    $script:STimer = $st
    $st.Start()
}

if ($env:TDL_GUI_AUTOTEST) {
    $script:form = $form
    if ($env:TDL_GUI_AUTOTEST -eq '1') { $script:TxtLinks.Text = 'https://t.me/telegram/193' }
    else { $script:TxtLinks.Text = $env:TDL_GUI_AUTOTEST }
    $at = New-Object System.Windows.Forms.Timer
    $at.Interval = 700
    $at.Add_Tick({ $script:ATimer.Stop(); $script:btnStart.PerformClick() })
    $script:ATimer = $at
    $at.Start()
    $ct = New-Object System.Windows.Forms.Timer
    $ct.Interval = 45000
    $ct.Add_Tick({ $script:CTimer.Stop(); $script:form.Close() })
    $script:CTimer = $ct
    $ct.Start()
}

[void]$form.ShowDialog()
