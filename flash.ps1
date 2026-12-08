# -*- coding: utf-8 -*-
<#
    一键刷固件 —— 自动识别端口、板子型号，并检查所选固件与板子是否匹配

    用法：
      双击 一键刷固件.cmd                       打开界面
      powershell -File flash.ps1 -List          列出端口 / 固件包 / 匹配情况
      powershell -File flash.ps1 -Probe         连上去问芯片型号
      powershell -File flash.ps1 -Port COM5     自动挑匹配的固件刷入
      powershell -File flash.ps1 -Port COM5 -Fw firmware\card   指定固件包
      加 -Force 可强行忽略型号不匹配
#>

param(
    [string]$Port = "",
    [string]$Fw = "",
    [switch]$List,
    [switch]$Probe,
    [switch]$Force,
    [string]$Shot = "",
    [string]$Import = ""
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Definition
$FwRoot = Join-Path $Root "firmware"

$script:LogCb = $null

function Log([string]$msg) {
    if ($script:LogCb) { & $script:LogCb $msg }
    else { Write-Host $msg }
}

# ---------------------------------------------------------------- 端口枚举
function Get-EspPorts {
    $out = @()
    try {
        $devs = Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object { $_.Name -match '\(COM\d+\)' }
    } catch {
        $devs = @()
    }
    foreach ($d in $devs) {
        if ($d.Name -match '\((COM\d+)\)') {
            $com = $Matches[1]
            $pid4 = ""
            if ($d.DeviceID -match 'VID_303A&PID_([0-9A-Fa-f]{4})') { $pid4 = $Matches[1].ToUpper() }
            $chip = ""
            if ($pid4 -eq "1001") { $chip = "ESP32C3" }
            if ($pid4 -eq "4001") { $chip = "ESP32S3" }
            $out += [pscustomobject]@{
                Port = $com
                Chip = $chip
                Pid  = $pid4
                Name = $d.Name
                Dev  = $d.DeviceID
            }
        }
    }
    return $out
}

function Test-EspPort($p) {
    if ($p.Name -match "蓝牙") { return $false }
    if ($p.Dev -and $p.Dev.StartsWith("BTHENUM")) { return $false }
    return $true
}

# ---------------------------------------------------------------- 固件包
function Get-Manifest([string]$dir) {
    $m = [pscustomobject]@{
        Dir    = $dir
        Name   = (Split-Path $dir -Leaf)
        Chip   = ""
        Expect = @()
        Note   = ""
        HasMf  = $false
    }
    $mf = Join-Path $dir "manifest.json"
    if (Test-Path $mf) {
        try {
            $j = Get-Content $mf -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.name) { $m.Name = [string]$j.name }
            if ($j.chip) { $m.Chip = [string]$j.chip }
            if ($j.expect) { $m.Expect = @($j.expect) }
            if ($j.note) { $m.Note = [string]$j.note }
            $m.HasMf = $true
        } catch {
            throw "manifest.json 格式有误：$mf（$($_.Exception.Message)）"
        }
    }
    return $m
}

# 没有 manifest 时，从代码里猜目标芯片
# 只是提示：猜不准就留空（标「未标注」），不做型号检查，刷完再按实测芯片补 manifest
function Guess-Chip([string]$dir) {
    $txt = ""
    foreach ($f in Get-ChildItem $dir -Filter *.py) {
        $txt += [IO.File]::ReadAllText($f.FullName)
        if ($txt.Length -gt 200000) { break }
    }
    if ($txt -match 'ESP32-S3|esp32s3|ESP32_S3') { return "ESP32S3" }
    if ($txt -match 'ESP32-C3|esp32c3|ESP32_C3') { return "ESP32C3" }
    return ""
}

function Import-FwPack([string]$src) {
    if (-not (Test-Path $src)) { throw "文件夹不存在：$src" }
    $py = @(Get-ChildItem $src -Filter *.py -File -ErrorAction SilentlyContinue)
    if ($py.Count -eq 0) { throw "这个文件夹里没有 .py 文件：$src" }
    $base = Split-Path $src -Leaf
    $name = $base
    $n = 2
    while (Test-Path (Join-Path $FwRoot $name)) { $name = "$base-$n"; $n++ }
    $dst = Join-Path $FwRoot $name
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    foreach ($f in $py) { Copy-Item $f.FullName (Join-Path $dst $f.Name) -Force }
    # 复制后统一写一份 manifest.json：名字用文件夹名，芯片优先沿用原来的，没有就按代码猜
    $chip = ""
    $expect = @()
    $mfSrc = Join-Path $src "manifest.json"
    if (Test-Path $mfSrc) {
        try {
            $j0 = Get-Content $mfSrc -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j0.chip) { $chip = [string]$j0.chip }
            if ($j0.expect) { $expect = @($j0.expect) }
        } catch { }
    }
    if ($chip -eq "") { $chip = Guess-Chip $dst }
    $expJson = "[], "
    if ($expect.Count -gt 0) { $expJson = "[" + (($expect | ForEach-Object { "`"$_`"" }) -join ", ") + "], " }
    $jj = "{`n  `"name`": `"$name`",`n  `"chip`": `"$chip`",`n  `"expect`": $expJson`n  `"note`": `"导入时生成`"`n}"
    [IO.File]::WriteAllText((Join-Path $dst "manifest.json"), $jj, (New-Object Text.UTF8Encoding($false)))
    return [pscustomobject]@{ Dir = $dst; Name = $name; Files = $py.Count; Chip = $chip }
}

function Get-FwPacks {
    $packs = @()
    if (-not (Test-Path $FwRoot)) { return $packs }
    foreach ($d in Get-ChildItem $FwRoot -Directory) {
        $py = @(Get-ChildItem $d.FullName -Filter *.py)
        if ($py.Count -eq 0) { continue }
        $m = Get-Manifest $d.FullName
        if ($m.Chip -eq "") { $m.Chip = Guess-Chip $d.FullName }
        $m | Add-Member -NotePropertyName Files -NotePropertyValue $py.Count -Force
        $packs += $m
    }
    return $packs
}

function Get-Files([string]$dir) {
    return @(Get-ChildItem $dir -Filter *.py | Sort-Object Name)
}

# ---------------------------------------------------------------- 串口助手
function Open-Port([string]$name) {
    $sp = New-Object System.IO.Ports.SerialPort $name, 115200, "None", 8, "One"
    $sp.ReadTimeout = 200
    $sp.WriteTimeout = 2000
    $sp.Open()
    Start-Sleep -Milliseconds 300
    $sp.DiscardInBuffer()
    $sp.DiscardOutBuffer()
    return $sp
}

function Send-Bytes($sp, [byte[]]$bytes) {
    for ($t = 1; $t -le 3; $t++) {
        try {
            $sp.Write($bytes, 0, $bytes.Length)
            return
        } catch {
            if ($t -eq 3) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

function Read-Until($sp, [string]$pattern, [int]$ms) {
    $sb = New-Object System.Text.StringBuilder
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $ms) {
        if ($sp.BytesToRead -gt 0) {
            $buf = New-Object byte[] $sp.BytesToRead
            $n = $sp.Read($buf, 0, $buf.Length)
            [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
            if ($pattern -ne "" -and $sb.ToString() -match $pattern) { break }
        } else {
            Start-Sleep -Milliseconds 15
        }
    }
    return $sb.ToString()
}

function Read-All($sp, [int]$ms) {
    return Read-Until $sp "" $ms
}

# IO0(DTR)=低，EN(RTS) 低脉冲 —— 让板子重新上电
function Pulse-Reset($sp) {
    $sp.DtrEnable = $false
    $sp.RtsEnable = $true
    Start-Sleep -Milliseconds 150
    $sp.RtsEnable = $false
    Start-Sleep -Milliseconds 650
}

function Enter-Raw($sp) {
    for ($round = 1; $round -le 2; $round++) {
        $sb = New-Object System.Text.StringBuilder
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $seen = $false
        try {
            while ($sw.ElapsedMilliseconds -lt 3000) {
                Send-Bytes $sp ([byte[]](3))
                Start-Sleep -Milliseconds 150
                if ($sp.BytesToRead -gt 0) {
                    $buf = New-Object byte[] $sp.BytesToRead
                    $n = $sp.Read($buf, 0, $buf.Length)
                    [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
                }
                if ($sb.ToString() -match ">>>") { $seen = $true; break }
            }
        } catch {
            $seen = $false
        }

        try {
            Send-Bytes $sp ([byte[]](2))
            Start-Sleep -Milliseconds 120
            Send-Bytes $sp ([byte[]](1))
            $r = Read-Until $sp "raw REPL" 2000
            if ($r -match "raw REPL") { return $true }
        } catch { }

        if (-not $seen) {
            Log "  复位板子后重试 ..."
            Pulse-Reset $sp
        }
    }
    return $false
}

function Raw-Exec($sp, [string]$code, [int]$timeout = 15000) {
    $sp.DiscardInBuffer()
    $bytes = [Text.Encoding]::UTF8.GetBytes($code + "`n" + [char]4)
    Send-Bytes $sp $bytes

    $sb = New-Object System.Text.StringBuilder
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $got = $false
    while ($sw.ElapsedMilliseconds -lt $timeout) {
        if ($sp.BytesToRead -gt 0) {
            $buf = New-Object byte[] $sp.BytesToRead
            $n = $sp.Read($buf, 0, $buf.Length)
            [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
            $s = $sb.ToString()
            if ($s.Length -ge 2 -and $s[$s.Length - 1] -eq '>' -and $s[$s.Length - 2] -eq [char]4) { $got = $true; break }
        } else {
            Start-Sleep -Milliseconds 10
        }
    }
    if (-not $got) { throw "等待板子回应超时（$timeout ms）" }

    $all = $sb.ToString()
    $parts = $all.Split([char]4)
    $head = $parts[0]
    $res = @{ Ok = $head.StartsWith("OK"); Out = ""; Err = "" }
    if ($head.StartsWith("OK")) { $res.Out = $head.Substring(2) }
    if ($parts.Count -ge 2) { $res.Err = $parts[1] }
    return $res
}

# 读板子的芯片型号，返回 ESP32C3 / ESP32S3 / 其它字符串
function Get-ChipId($sp) {
    try {
        $r = Raw-Exec $sp "import os`nprint(os.uname().machine)" 5000
        $m = $r.Out.Trim()
        if ($m -match 'ESP32-C3|ESP32C3') { return "ESP32C3" }
        if ($m -match 'ESP32-S3|ESP32S3') { return "ESP32S3" }
        if ($m -match 'ESP32-C6|ESP32C6') { return "ESP32C6" }
        if ($m -match 'ESP32-S2|ESP32S2') { return "ESP32S2" }
        if ($m -match 'ESP32') { return "ESP32" }
        if ($m -match 'RP2040|Pico') { return "RP2040" }
        return $m
    } catch {
        return ""
    }
}

function Put-File($sp, [string]$local, [string]$remote) {
    $bytes = [IO.File]::ReadAllBytes($local)
    $b64 = [Convert]::ToBase64String($bytes)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("import ubinascii")
    [void]$sb.AppendLine("f=open('$remote','wb')")
    $i = 0
    while ($i -lt $b64.Length) {
        $len = [Math]::Min(300, $b64.Length - $i)
        [void]$sb.AppendLine("f.write(ubinascii.a2b_base64(b'" + $b64.Substring($i, $len) + "'))")
        $i += $len
    }
    [void]$sb.AppendLine("f.close()")
    [void]$sb.AppendLine("print(__import__('os').stat('$remote')[6])")

    $r = Raw-Exec $sp $sb.ToString() 30000
    if ($r.Err.Trim().Length -gt 0) { throw "写入 $remote 出错：$($r.Err.Trim())" }
    $sz = 0
    if ([int]::TryParse($r.Out.Trim(), [ref]$sz)) {
        if ($sz -ne $bytes.Length) { throw "写入 $remote 大小不符：本地 $($bytes.Length)，板上 $sz" }
        return $sz
    }
    throw "写入 $remote 后没有读到文件大小"
}

function Soft-Reset($sp, [int]$waitMs = 2800) {
    Send-Bytes $sp ([byte[]](2))
    Start-Sleep -Milliseconds 150
    Send-Bytes $sp ([byte[]](4))
    return Read-All $sp $waitMs
}

# ---------------------------------------------------------------- 刷写流程
function Flash-Port([string]$name, [string]$dir, [bool]$force = $false) {
    if (-not (Test-Path $dir)) { throw "固件目录不存在：$dir" }
    $mf = Get-Manifest $dir
    if ($mf.Chip -eq "") { $mf.Chip = Guess-Chip $dir }
    $files = Get-Files $dir
    if ($files.Count -eq 0) { throw "固件目录里没有 .py 文件：$dir" }

    Log "连接 $name ..."
    try { $sp = Open-Port $name } catch {
        $m = $_.Exception.Message
        if ($m -match 'denied|access|拒绝') { throw "$name 被别的程序占用了（Thonny / 串口助手 / 另一个刷写窗口），先关掉再刷新重试" }
        throw "连接 $name 失败：$m"
    }
    try {
        Log "进入 raw REPL ..."
        if (-not (Enter-Raw $sp)) {
            $hit = Get-EspPorts | Where-Object { $_.Port -eq $name } | Select-Object -First 1
            $desc = ""
            if ($hit) { $desc = $hit.Name }
            if ($desc -match 'JTAG|debug|下载') {
                throw "这块板子还停在 USB 下载模式，里面没有 MicroPython。先用 Thonny 给它装一次 MicroPython，之后本工具就能直接刷"
            }
            throw "板子没有回应。可能原因：① 里面不是 MicroPython（新板子要先用 Thonny 装一次）；② 程序卡死；③ 串口被别的软件占用。建议拔掉 USB 重插再试"
        }

        Log "读取芯片型号 ..."
        $chip = Get-ChipId $sp
        if ($chip -eq "") { $chip = "未知" }
        Log "板子芯片：$chip"

        if ($mf.Chip -ne "" -and $chip -ne "未知") {
            if ($mf.Chip -ne $chip) {
                $msg = "固件不匹配：这个固件包是给 $($mf.Chip) 的，而这块板子是 $chip。已停止，没有写任何文件。"
                if (-not $force) { Soft-Reset $sp 800 | Out-Null; throw $msg }
                Log "!! $msg（-Force 已指定，继续）"
            } else {
                Log "固件匹配：$($mf.Name)（$($mf.Chip)）"
            }
        } elseif ($mf.Chip -eq "") {
            Log "!! 这个固件包没有标注芯片型号，无法做匹配检查"
        }

        Log "开始写入 $($mf.Name)，共 $($files.Count) 个文件"
        $n = 0
        foreach ($f in $files) {
            $n++
            Log ("  [{0}/{1}] {2}" -f $n, $files.Count, $f.Name)
            $sz = Put-File $sp $f.FullName $f.Name
            Log ("        已写入 {0} 字节" -f $sz)
        }

        Log "软复位，等板子启动 ..."
        $boot = (Soft-Reset $sp) -replace "`r", ""
        foreach ($line in ($boot -split "`n")) {
            if ($line.Trim().Length -gt 0) { Log ("  | " + $line.Trim()) }
        }

        $expect = @($mf.Expect)
        if ($expect.Count -gt 0) {
            $miss = @()
            foreach ($e in $expect) {
                if ($boot -notmatch [regex]::Escape($e)) { $miss += $e }
            }
            if ($miss.Count -gt 0) {
                Log ("!! 警告：刷完后没看到预期输出「{0}」，固件可能不对，或者板子没正常启动" -f ($miss -join " / "))
            } else {
                Log "启动自检通过：看到了 $(($expect -join " / "))"
            }
        }
        # 没带 manifest 的固件包，刷成功后自动记下芯片型号，下次就能自动匹配
        if (-not $mf.HasMf -and $mf.Chip -ne "") {
            $j = "{`n  `"name`": `"$($mf.Name)`",`n  `"chip`": `"$($mf.Chip)`",`n  `"expect`": [],`n  `"note`": `"自动生成`"`n}"
            try {
                [IO.File]::WriteAllText((Join-Path $dir "manifest.json"), $j, (New-Object Text.UTF8Encoding($false)))
                Log "已为该固件包生成 manifest.json（记录芯片：$($mf.Chip)），下次会自动匹配"
            } catch { Log "!! 写 manifest.json 失败：$($_.Exception.Message)" }
        }
        Log "完成：$($mf.Name) 刷写成功"
        return $true
    } finally {
        if ($sp -and $sp.IsOpen) { $sp.Close() }
        if ($sp) { $sp.Dispose() }
    }
}

# ---------------------------------------------------------------- 命令行模式
if ($Import -ne "") {
    try {
        $r = Import-FwPack $Import
        Write-Host ("已导入固件包：" + $r.Name + "（" + $r.Files + " 个 .py）→ " + $r.Dir)
    } catch { Write-Host ("错误：" + $_.Exception.Message) -ForegroundColor Red }
    return
}

if ($List -or $Probe -or $Port -ne "") {
    $ports = @(Get-EspPorts | Where-Object { Test-EspPort $_ })
    $packs = @(Get-FwPacks)

    if ($List -or $Probe) {
        Write-Host "== 串口 =="
        foreach ($p in $ports) {
            $tag = "未知"
            if ($p.Chip -eq "ESP32C3") { $tag = "ESP32-C3" }
            if ($p.Chip -eq "ESP32S3") { $tag = "ESP32-S3" }
            Write-Host ("{0,-6} {1,-10} {2}" -f $p.Port, $tag, $p.Name)
        }
        Write-Host ""
        Write-Host "== 固件包 =="
        foreach ($k in $packs) {
            Write-Host ("{0,-26} {1,-10} {2} 个文件" -f $k.Name, $k.Chip, $k.Files)
        }
    }

    if ($Probe) {
        foreach ($p in $ports) {
            try {
                $sp = Open-Port $p.Port
                try { $c = Get-ChipId $sp } finally { Soft-Reset $sp 800 | Out-Null }
                Write-Host ("探测 {0}: {1}" -f $p.Port, $c)
            } catch {
                Write-Host ("探测 {0}: 失败（{1}）" -f $p.Port, $_.Exception.Message)
            } finally {
                if ($sp -and $sp.IsOpen) { $sp.Close() }
                if ($sp) { $sp.Dispose() }
            }
        }
        return
    }

    if ($Port -ne "") {
        $dir = $Fw
        if ($dir -eq "") {
            $hit = $ports | Where-Object { $_.Port -eq $Port } | Select-Object -First 1
            $want = ""
            if ($hit) { $want = $hit.Chip }
            # PnP 认不出来就现场问板子
            if ($want -eq "") {
                $sp = Open-Port $Port
                try { $want = Get-ChipId $sp } finally { Soft-Reset $sp 800 | Out-Null; $sp.Close(); $sp.Dispose() }
            }
            $pick = $packs | Where-Object { $_.Chip -eq $want } | Select-Object -First 1
            if (-not $pick) { throw "没有找到给 $want 用的固件包，请用 -Fw 指定目录" }
            $dir = $pick.Dir
        } elseif (-not (Test-Path $dir)) {
            $dir = Join-Path $Root $dir
        }
        try { Flash-Port $Port $dir ([bool]$Force) | Out-Null }
        catch { Write-Host ("错误：" + $_.Exception.Message) -ForegroundColor Red }
    }
    return
}

# ---------------------------------------------------------------- 界面
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object Windows.Forms.Form
$form.Text = "一键刷固件"
$form.Size = New-Object Drawing.Size(780, 620)
$form.StartPosition = "CenterScreen"
$form.BackColor = [Drawing.Color]::FromArgb(30, 32, 38)
$form.ForeColor = [Drawing.Color]::FromArgb(235, 238, 245)
$form.Font = New-Object Drawing.Font("Microsoft YaHei UI", 9.5)

function New-Label($text, $x, $y, $w, $h) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object Drawing.Point($x, $y)
    $l.Size = New-Object Drawing.Size($w, $h)
    $form.Controls.Add($l)
    return $l
}

[void](New-Label "端口（自动识别芯片型号）" 18 16 360 20)
$cmb = New-Object Windows.Forms.ComboBox
$cmb.Location = New-Object Drawing.Point(18, 38)
$cmb.Size = New-Object Drawing.Size(380, 26)
$cmb.DropDownStyle = "DropDownList"
$form.Controls.Add($cmb)

$btnScan = New-Object Windows.Forms.Button
$btnScan.Text = "重新检测"
$btnScan.Location = New-Object Drawing.Point(408, 36)
$btnScan.Size = New-Object Drawing.Size(100, 30)
$form.Controls.Add($btnScan)

[void](New-Label "固件包" 18 76 360 20)
$cmbFw = New-Object Windows.Forms.ComboBox
$cmbFw.Location = New-Object Drawing.Point(18, 98)
$cmbFw.Size = New-Object Drawing.Size(380, 26)
$cmbFw.DropDownStyle = "DropDownList"
$form.Controls.Add($cmbFw)

$btnBrowse = New-Object Windows.Forms.Button
    $btnBrowse.Text = "导入固件…"
$btnBrowse.Location = New-Object Drawing.Point(408, 96)
    $btnBrowse.Size = New-Object Drawing.Size(132, 30)
$form.Controls.Add($btnBrowse)

$btnFlash = New-Object Windows.Forms.Button
$btnFlash.Text = "开始刷写"
    $btnFlash.Location = New-Object Drawing.Point(544, 36)
    $btnFlash.Size = New-Object Drawing.Size(206, 90)
$btnFlash.BackColor = [Drawing.Color]::FromArgb(58, 110, 90)
$btnFlash.FlatStyle = "Flat"
$form.Controls.Add($btnFlash)

$lblInfo = New-Object Windows.Forms.Label
$lblInfo.Location = New-Object Drawing.Point(18, 136)
$lblInfo.Size = New-Object Drawing.Size(730, 24)
$lblInfo.Text = "点「重新检测」开始"
$lblInfo.ForeColor = [Drawing.Color]::FromArgb(255, 214, 102)
$form.Controls.Add($lblInfo)

$lblMatch = New-Object Windows.Forms.Label
$lblMatch.Location = New-Object Drawing.Point(18, 160)
$lblMatch.Size = New-Object Drawing.Size(730, 24)
$lblMatch.Text = ""
$form.Controls.Add($lblMatch)

$pb = New-Object Windows.Forms.ProgressBar
$pb.Location = New-Object Drawing.Point(18, 188)
$pb.Size = New-Object Drawing.Size(732, 10)
$form.Controls.Add($pb)

$txt = New-Object Windows.Forms.TextBox
$txt.Multiline = $true
$txt.ScrollBars = "Vertical"
$txt.ReadOnly = $true
$txt.Location = New-Object Drawing.Point(18, 206)
$txt.Size = New-Object Drawing.Size(732, 360)
$txt.BackColor = [Drawing.Color]::FromArgb(22, 24, 29)
$txt.ForeColor = [Drawing.Color]::FromArgb(200, 208, 220)
$txt.Font = New-Object Drawing.Font("Consolas", 9.5)
$form.Controls.Add($txt)

$script:LogCb = {
    param($m)
    $txt.AppendText($m + "`r`n")
    $txt.SelectionStart = $txt.TextLength
    $txt.ScrollToCaret()
    [Windows.Forms.Application]::DoEvents()
}

$script:Ports = @()
$script:Packs = @()
$script:CurDir = ""
$script:CurChip = ""

function Update-Match {
    $portChip = ""
    if ($cmb.SelectedIndex -ge 0) { $portChip = $script:Ports[$cmb.SelectedIndex].Chip }
    $packChip = ""
    if ($script:CurDir -ne "") {
        $pk = $script:Packs | Where-Object { $_.Dir -eq $script:CurDir } | Select-Object -First 1
        if ($pk) { $packChip = $pk.Chip }
        else { $packChip = Guess-Chip $script:CurDir }
    }

    if ($script:CurDir -eq "") { $lblInfo.Text = "还没选固件包"; return }
    $pname = Split-Path $script:CurDir -Leaf
    $pshow = $portChip
    if ($pshow -eq "") { $pshow = "待探测" }
    $fshow = $packChip
    if ($fshow -eq "") { $fshow = "未标注" }
    $lblInfo.Text = "板子：$pshow    固件：$pname（$fshow）"

    if ($portChip -ne "" -and $packChip -ne "" -and $portChip -ne $packChip) {
        $lblMatch.Text = "× 不匹配：这个固件是给 $fshow 的，板子是 $pshow，直接刷会刷坏"
        $lblMatch.ForeColor = [Drawing.Color]::FromArgb(255, 120, 110)
    } elseif ($packChip -eq "") {
        $lblMatch.Text = "? 这个固件包没标注芯片型号，刷写时会先问板子再提示"
        $lblMatch.ForeColor = [Drawing.Color]::FromArgb(255, 214, 102)
    } else {
        $lblMatch.Text = "√ 匹配：$fshow 的固件 → $pshow 的板子"
        $lblMatch.ForeColor = [Drawing.Color]::FromArgb(120, 220, 160)
    }
}

function Refresh-Ports {
    $cmb.Items.Clear()
    $script:Ports = @(Get-EspPorts | Where-Object { Test-EspPort $_ })
    foreach ($p in $script:Ports) {
        $tag = "型号待探测"
        if ($p.Chip -eq "ESP32C3") { $tag = "ESP32-C3" }
        if ($p.Chip -eq "ESP32S3") { $tag = "ESP32-S3" }
        [void]$cmb.Items.Add("$($p.Port) — $tag")
    }
    if ($cmb.Items.Count -gt 0) { $cmb.SelectedIndex = 0 }
    Update-Match
}

function Refresh-Packs {
    $cmbFw.Items.Clear()
    $script:Packs = @(Get-FwPacks)
    foreach ($k in $script:Packs) {
        $chip = $k.Chip
        if ($chip -eq "") { $chip = "未标注" }
        [void]$cmbFw.Items.Add("$($k.Name)（$chip，$($k.Files) 个文件）")
    }
    if ($cmbFw.Items.Count -gt 0) { $cmbFw.SelectedIndex = 0 }
}

function Pick-FwForPort {
    # 端口已知芯片时，自动切到匹配的固件包
    if ($cmb.SelectedIndex -lt 0) { return }
    $chip = $script:Ports[$cmb.SelectedIndex].Chip
    if ($chip -eq "") { return }
    for ($i = 0; $i -lt $script:Packs.Count; $i++) {
        if ($script:Packs[$i].Chip -eq $chip) {
            $cmbFw.SelectedIndex = $i
            return
        }
    }
}

$cmb.Add_SelectedIndexChanged({
    Pick-FwForPort
    Update-Match
})

$cmbFw.Add_SelectedIndexChanged({
    if ($cmbFw.SelectedIndex -ge 0 -and $cmbFw.SelectedIndex -lt $script:Packs.Count) { $script:CurDir = $script:Packs[$cmbFw.SelectedIndex].Dir }
    Update-Match
})

$btnScan.Add_Click({
    $btnScan.Enabled = $false
    try {
        Refresh-Ports
        $script:LogCb.Invoke("== 扫描端口：找到 $($script:Ports.Count) 个 ==")
    } catch {
        $script:LogCb.Invoke("扫描出错：$_")
    }
    $btnScan.Enabled = $true
})

$btnBrowse.Add_Click({
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = "选一个放了 MicroPython 固件的文件夹（.py 文件），会被复制进 flasher\firmware\ 里"
    if ($dlg.ShowDialog() -ne "OK") { return }
    try {
        $r = Import-FwPack $dlg.SelectedPath
        $script:LogCb.Invoke("已导入固件包：" + $r.Name + "（" + $r.Files + " 个 .py）→ firmware\" + $r.Name)
        Refresh-Packs
        for ($k = 0; $k -lt $script:Packs.Count; $k++) {
            if ($script:Packs[$k].Dir -eq $r.Dir) { $cmbFw.SelectedIndex = $k; break }
        }
        Update-Match
    } catch {
        [Windows.Forms.MessageBox]::Show($_.Exception.Message, "导入失败") | Out-Null
    }
})

$btnFlash.Add_Click({
    if ($cmb.SelectedIndex -lt 0) { return }
    if ($script:CurDir -eq "") { return }
    $it = $script:Ports[$cmb.SelectedIndex]
    $dir = $script:CurDir
    $pname = Split-Path $dir -Leaf

    $pk = $script:Packs | Where-Object { $_.Dir -eq $dir } | Select-Object -First 1
    $packChip = ""
    if ($pk) { $packChip = $pk.Chip } else { $packChip = Guess-Chip $dir }
    if ($it.Chip -ne "" -and $packChip -ne "" -and $it.Chip -ne $packChip) {
        $ans = [Windows.Forms.MessageBox]::Show("型号不匹配！`n`n固件是给 $packChip 的，这块板子是 $($it.Chip)。`n硬刷可能把板子搞成砖，确定要继续吗？", "警告", "YesNo", "Warning")
        if ($ans -ne "Yes") { return }
        $script:Force = $true
    } else {
        $ans = [Windows.Forms.MessageBox]::Show("将向 $($it.Port) 刷入「$pname」固件。`n刷写过程中不要拔线。继续吗？", "确认", "YesNo", "Question")
        if ($ans -ne "Yes") { return }
        $script:Force = $false
    }

    $btnFlash.Enabled = $false
    $btnScan.Enabled = $false
    $btnBrowse.Enabled = $false
    $pb.Style = "Marquee"
    try {
        Flash-Port $it.Port $dir ([bool]$script:Force) | Out-Null
        $pb.Style = "Continuous"
        $pb.Value = 100
    } catch {
        $script:LogCb.Invoke("!! 出错：" + $_.Exception.Message)
        $pb.Style = "Continuous"
        $pb.Value = 0
    } finally {
        $btnFlash.Enabled = $true
        $btnScan.Enabled = $true
        $btnBrowse.Enabled = $true
    }
})

$form.Add_Shown({
    Refresh-Packs
    Refresh-Ports
})

if ($Shot -ne "") {
    $form.Show()
    [Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 900
    [Windows.Forms.Application]::DoEvents()
    Write-Host ("BackColor=" + $form.BackColor.ToString())
    $bmp = New-Object Drawing.Bitmap $form.Width, $form.Height
    $g0 = [Drawing.Graphics]::FromImage($bmp)
    $g0.Clear($form.BackColor)
    $g0.Dispose()
    foreach ($c in $form.Controls) {
        if (-not $c.Visible) { continue }
        $cb = New-Object Drawing.Bitmap $c.Width, $c.Height
        $c.DrawToBitmap($cb, (New-Object Drawing.Rectangle 0, 0, $c.Width, $c.Height))
        $g1 = [Drawing.Graphics]::FromImage($bmp)
        $g1.DrawImage($cb, $c.Location)
        $g1.Dispose(); $cb.Dispose()
    }
    $form.Close()
    return
}
[void]$form.ShowDialog()
