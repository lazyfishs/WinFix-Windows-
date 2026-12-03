#requires -version 5.1
<#
  WinFix 运行库体检工具 v1.1
  ------------------------------------------------------------------
  一句话卖点：30 秒扫完你电脑缺哪个运行库，出一份 HTML 体检报告。
  用法（客户机）：
      powershell -NoProfile -ExecutionPolicy Bypass -File "WinFix.ps1"
  附加：
      -OpenFix   体检后打开官方修复下载页
      -OutDir    报告输出目录（默认桌面）
      -NoHtml    只打印不生成文件
  交付可自由改署名/联系方式。
#>
param(
    [switch]$OpenFix,
    [string]$OutDir = "$env:USERPROFILE\Desktop",
    [switch]$NoHtml,
    [string]$ShopName = '接单工作室'
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

# ============================ 输出工具 ============================
$Global:Findings = New-Object System.Collections.ArrayList
$script:ANSI = $false
try { if ($Host.UI.RawUI -and $PSVersionTable.PSVersion.Major -ge 6) { $script:ANSI = $true } } catch {}

function Write-Line([string]$Text, [string]$Color = 'Gray') {
    if ($script:ANSI) { Write-Host $Text -ForegroundColor $Color } else { Write-Host $Text }
}

function Add-Finding {
    param(
        [string]$Category,
        [string]$Item,
        [ValidateSet('正常','缺失','警告','未装','未知')][string]$Status,
        [string]$Detail = '',
        [string]$Advice = '',
        [string]$Download = '',
        [ValidateSet('必须','建议','可选')][string]$Severity = '建议'
    )
    [void]$Global:Findings.Add([pscustomobject]@{
        Category = $Category
        Item     = $Item
        Status   = $Status
        Detail   = $Detail
        Advice   = $Advice
        Download = $Download
        Severity = $Severity
    })
}

# ============================ 基础环境 ============================
Write-Line ''
Write-Line '  ==============================================================' 'Cyan'
Write-Line '            WinFix 运行库体检工具  v1.1' 'Cyan'
Write-Line '         （游戏打不开 / 闪退 / 缺少 DLL 一键排查）' 'Cyan'
Write-Line '  ==============================================================' 'Cyan'
Write-Line ''

$isAdmin = $false
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = (New-Object Security.Principal.WindowsPrincipal $id).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

Write-Line ("  [*] 管理员权限: " + $(if ($isAdmin) { '是' } else { '否（建议右键以管理员身份运行，检测更准）' })) 'DarkGray'
Write-Line '  [*] 正在扫描系统运行环境，请稍候...' 'DarkGray'
Write-Line ''

# ---------- 1. 系统信息 ----------
$os      = Get-CimInstance Win32_OperatingSystem
$cs      = Get-CimInstance Win32_ComputerSystem
$cpu     = Get-CimInstance Win32_Processor | Select-Object -First 1
$osName  = if ($os) { $os.Caption } else { '未知' }
$osBuild = if ($os) { "$($os.Version) (Build $($os.BuildNumber))" } else { '未知' }
$arch    = if ($cs) { $cs.SystemType } else { '未知' }
$memGB   = if ($cs) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }
$cpuName = if ($cpu) { $cpu.Name.Trim() } else { '未知' }
$sysDrive = $env:SystemDrive
$freeGB = 0
try {
    $d = Get-PSDrive -Name ($sysDrive.TrimEnd(':'))
    $freeGB = [math]::Round($d.Free / 1GB, 1)
} catch {}

Write-Line ("  系统: " + $osName) 'White'
Write-Line ("  版本: " + $osBuild + "  架构: " + $arch) 'DarkGray'
Write-Line ("  CPU : " + $cpuName) 'DarkGray'
Write-Line ("  内存: " + $memGB + " GB    " + $sysDrive + " 剩余: " + $freeGB + " GB") 'DarkGray'
Write-Line ''

Add-Finding '系统' '操作系统' '正常' "$osName / $osBuild / $arch" '' '' '建议'
Add-Finding '系统' '内存' $(if ($memGB -ge 8) { '正常' } else { '警告' }) "$memGB GB" `
    $(if ($memGB -ge 8) { '' } else { '内存低于 8G，大型游戏容易卡顿崩溃，建议加到 16G' }) '' '建议'
Add-Finding '系统' "系统盘空间($sysDrive)" $(if ($freeGB -ge 20) { '正常' } elseif ($freeGB -ge 8) { '警告' } else { '缺失' }) `
    "$freeGB GB 可用" $(if ($freeGB -lt 20) { '系统盘建议留 20G 以上，否则页面文件不足会闪退' } else { '' }) '' '必须'

# ============================ 检测 ============================
Write-Line '  --------------------------------------------------------------'
Write-Line '   [1/6] 检测 Visual C++ 运行库' 'Yellow'
Write-Line '  --------------------------------------------------------------'

$uninstNames = New-Object System.Collections.ArrayList
foreach ($p in @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)) {
    Get-ItemProperty -Path $p | ForEach-Object {
        if ($_.DisplayName) { [void]$uninstNames.Add($_.DisplayName) }
    }
}

function Test-VCRedist {
    param([string]$Year, [string]$ArchKey)
    if ($Year -eq '2015-2022') {
        foreach ($k in @(
            "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$ArchKey",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\$ArchKey"
        )) {
            $v = Get-ItemProperty -Path $k
            if ($v -and $v.Installed -eq 1) { return $v.Version }
        }
        return $null
    }
    $archTag = if ($ArchKey -eq 'x64') { 'x64' } else { 'x86' }
    $pattern = 'Visual C\+\+ ' + [regex]::Escape($Year) + '.*Redistributable.*\(' + $archTag + '\)'
    $hit = $uninstNames | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if ($hit) { return ($hit -replace '.*Redistributable[^-]*-\s*', '').Trim() }
    $pattern2 = 'Visual C\+\+ ' + [regex]::Escape($Year) + '.*Redistributable'
    $hit2 = $uninstNames | Where-Object { $_ -match $pattern2 } | Select-Object -First 1
    if ($hit2) { return '已安装' }
    return $null
}

$vcPlan = @(
    @{ Year='2005';      Name='VC++ 2005';      Sev='可选'; Url='https://www.microsoft.com/download/details.aspx?id=26347' },
    @{ Year='2008';      Name='VC++ 2008';      Sev='可选'; Url='https://www.microsoft.com/download/details.aspx?id=26368' },
    @{ Year='2010';      Name='VC++ 2010';      Sev='建议'; Url='https://www.microsoft.com/download/details.aspx?id=26999' },
    @{ Year='2012';      Name='VC++ 2012';      Sev='建议'; Url='https://www.microsoft.com/download/details.aspx?id=30679' },
    @{ Year='2013';      Name='VC++ 2013';      Sev='建议'; Url='https://www.microsoft.com/download/details.aspx?id=40784' },
    @{ Year='2015-2022'; Name='VC++ 2015-2022'; Sev='必须'; Url='https://aka.ms/vs/17/release/vc_redist.x64.exe' }
)

$missingVC = 0
foreach ($p in $vcPlan) {
    foreach ($a in @('x86','x64')) {
        $ver = Test-VCRedist -Year $p.Year -ArchKey $a
        $label = "$($p.Name) ($a)"
        if ($ver) {
            Add-Finding 'VC++运行库' $label '正常' $ver '' $p.Url $p.Sev
            Write-Line ("     [OK]   " + $label + "  " + $ver) 'Green'
        } else {
            if ($p.Sev -ne '可选') { $missingVC++ }
            $adv = if ($p.Sev -eq '可选') { '老游戏（2010年前）才需要，非必须' } else { '报 msvcp*.dll / vcruntime*.dll 缺失时必装' }
            Add-Finding 'VC++运行库' $label '缺失' '未检测到安装' $adv $p.Url $p.Sev
            Write-Line ("     " + $(if($p.Sev -eq '可选'){'[可选] '}else{'[缺失] '}) + $label) $(if($p.Sev -eq '可选'){'DarkYellow'}else{'Red'})
        }
    }
}
Write-Line ''

# ---------- 2. DirectX 与图形 ----------
Write-Line '  --------------------------------------------------------------'
Write-Line '   [2/6] 检测 DirectX 与图形组件' 'Yellow'
Write-Line '  --------------------------------------------------------------'

$sys32  = Join-Path $env:WINDIR 'System32'
$syswow = Join-Path $env:WINDIR 'SysWOW64'
$dllProbe = @(
    @{ File='d3dx9_43.dll';      Name='DirectX 9.0c (d3dx9_43)';  Cat='DirectX';  Sev='必须'; Dl='https://www.microsoft.com/download/details.aspx?id=35' },
    @{ File='d3dx9_24.dll';      Name='DirectX 9.0c 早期';        Cat='DirectX';  Sev='建议'; Dl='https://www.microsoft.com/download/details.aspx?id=35' },
    @{ File='d3dcompiler_43.dll';Name='DirectX 编译器 43';         Cat='DirectX';  Sev='必须'; Dl='https://www.microsoft.com/download/details.aspx?id=35' },
    @{ File='d3d11.dll';         Name='DirectX 11 核心';           Cat='DirectX';  Sev='必须'; Dl='' },
    @{ File='d3d12.dll';         Name='DirectX 12 核心';           Cat='DirectX';  Sev='建议'; Dl='' },
    @{ File='xinput1_3.dll';     Name='XInput 1.3 (手柄/老游戏)';  Cat='DirectX';  Sev='建议'; Dl='https://www.microsoft.com/download/details.aspx?id=35' },
    @{ File='xinput1_4.dll';     Name='XInput 1.4';                Cat='DirectX';  Sev='建议'; Dl='' },
    @{ File='xaudio2_9.dll';     Name='XAudio2.9 音频';            Cat='DirectX';  Sev='建议'; Dl='' },
    @{ File='d3dx11_43.dll';     Name='DirectX 11 扩展 (d3dx11)';  Cat='DirectX';  Sev='建议'; Dl='https://www.microsoft.com/download/details.aspx?id=35' },
    @{ File='PhysXLoader.dll';   Name='NVIDIA PhysX (老游戏物理)'; Cat='其他组件'; Sev='可选'; Dl='https://www.nvidia.cn/drivers/physx/' },
    @{ File='OpenAL32.dll';      Name='OpenAL 音频';               Cat='其他组件'; Sev='可选'; Dl='https://www.openal.org/downloads/' },
    @{ File='msvcp140.dll';      Name='VC++2015-2022 核心库';      Cat='VC++运行库'; Sev='必须'; Dl='https://aka.ms/vs/17/release/vc_redist.x64.exe' },
    @{ File='vcruntime140.dll';  Name='VC++2015-2022 运行库';      Cat='VC++运行库'; Sev='必须'; Dl='https://aka.ms/vs/17/release/vc_redist.x64.exe' },
    @{ File='msvcr100.dll';      Name='VC++2010 运行库';           Cat='VC++运行库'; Sev='建议'; Dl='https://www.microsoft.com/download/details.aspx?id=26999' },
    @{ File='msvcp120.dll';      Name='VC++2013 运行库';           Cat='VC++运行库'; Sev='建议'; Dl='https://www.microsoft.com/download/details.aspx?id=40784' }
)

$missingDll = 0
foreach ($d in $dllProbe) {
    $full = Join-Path $sys32 $d.File
    $deep = Join-Path $syswow $d.File
    if ((Test-Path $full) -or (Test-Path $deep)) {
        Add-Finding $d.Cat $d.Name '正常' '文件存在' '' $d.Dl $d.Sev
        Write-Line ("     [OK]   " + $d.Name) 'Green'
    } else {
        $missingDll++
        $adv = if ($d.Sev -eq '可选') { '仅部分老游戏需要，按需安装' } else { '缺失会导致启动报错 0xc000007b / 缺少 DLL' }
        Add-Finding $d.Cat $d.Name '缺失' 'System32 中未找到' $adv $d.Dl $d.Sev
        Write-Line ("     " + $(if($d.Sev -eq '可选'){'[可选] '}else{'[缺失] '}) + $d.Name) $(if($d.Sev -eq '可选'){'DarkYellow'}else{'Red'})
    }
}

# 真实显卡（过滤虚拟显示器/远程桌面适配器）
$virtualKey = 'Oray|Parsec|Virtual|Basic Display|Basic Render|Remote|Mirror|IDD|Idd|Sunlogin|ToDesk|Hyper-V|VMware|VirtualBox|Citrix'
$gpuList = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -and $_.Name -notmatch $virtualKey })
if ($gpuList.Count -eq 0) {
    $gpuList = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name })
}
$gpu = $gpuList | Select-Object -First 1
if ($gpu) {
    $dDate = '未知'
    try { if ($gpu.DriverDate) { $dDate = $gpu.DriverDate.ToString('yyyy-MM-dd') } } catch {}
    $months = 999
    try { $months = [int]((New-TimeSpan -Start $gpu.DriverDate -End (Get-Date)).Days / 30) } catch {}
    $status = if ($months -gt 18) { '警告' } else { '正常' }
    $tag = if ($status -eq '正常') { '[OK]   ' } else { '[警告] ' }
    $col = if ($status -eq '正常') { 'Green' } else { 'Yellow' }
    Write-Line ("     " + $tag + "显卡: " + $gpu.Name) $col
    Write-Line ("            驱动 " + $gpu.DriverVersion + " / " + $dDate + "（约 " + $months + " 个月前）") 'DarkGray'
    $adv = if ($status -eq '警告') { '驱动较旧，新游戏可能花屏/闪退，建议更新显卡驱动' } else { '' }
    Add-Finding '显卡' '显卡驱动' $status ("$($gpu.Name) / $($gpu.DriverVersion) / $dDate") $adv 'https://www.nvidia.cn/geforce/drivers/' '建议'
}
Write-Line ''

# ---------- 3. .NET ----------
Write-Line '  --------------------------------------------------------------'
Write-Line '   [3/6] 检测 .NET Framework' 'Yellow'
Write-Line '  --------------------------------------------------------------'

$net4 = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -Name Release
$net4Name = '未安装'
$net4Status = '缺失'
if ($net4 -and $net4.Release) {
    $r = [int]$net4.Release
    if     ($r -ge 533320) { $net4Name = '4.8.1 或更高'; $net4Status = '正常' }
    elseif ($r -ge 528040) { $net4Name = '4.8';           $net4Status = '正常' }
    elseif ($r -ge 461808) { $net4Name = '4.7.2';         $net4Status = '正常' }
    elseif ($r -ge 393295) { $net4Name = '4.6 及以上';     $net4Status = '正常' }
    else                   { $net4Name = "低版本 (Release $r)"; $net4Status = '警告' }
}
Add-Finding '.NET' '.NET Framework 4.x' $net4Status $net4Name `
    $(if ($net4Status -ne '正常') { '大量启动器/工具依赖 4.8，建议安装' } else { '' }) `
    'https://dotnet.microsoft.com/download/dotnet-framework/net48' '必须'
Write-Line ("     " + $(if($net4Status -eq '正常'){'[OK]   '}else{'[缺失] '}) + ".NET Framework 4.x : " + $net4Name) $(if($net4Status -eq '正常'){'Green'}else{'Red'})

# .NET 3.5 用注册表判定，无需管理员
$n35Key = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v3.5'
$n35Status = '缺失'
if ($n35Key -and $n35Key.Install -eq 1) { $n35Status = '正常' }
elseif ($isAdmin) {
    $feat = Get-WindowsOptionalFeature -Online -FeatureName NetFx3
    if ($feat -and $feat.State -eq 'Enabled') { $n35Status = '正常' }
}
Add-Finding '.NET' '.NET Framework 3.5' $n35Status $(if ($n35Status -eq '正常') { '已启用' } else { '未启用' }) `
    $(if ($n35Status -ne '正常') { '老游戏/老工具需要，可在「启用或关闭 Windows 功能」勾选 .NET Framework 3.5' } else { '' }) '' '可选'
Write-Line ("     " + $(if($n35Status -eq '正常'){'[OK]   '}else{'[可选] '}) + ".NET Framework 3.5 : " + $n35Status) $(if($n35Status -eq '正常'){'Green'}else{'DarkYellow'})
Write-Line ''

# ---------- 4. 系统服务 ----------
Write-Line '  --------------------------------------------------------------'
Write-Line '   [4/6] 检测系统关键服务' 'Yellow'
Write-Line '  --------------------------------------------------------------'

$svcPlan = @(
    @{ Name='AudioSrv'; Label='Windows 音频'; Sev='必须' },
    @{ Name='Themes';   Label='主题服务';     Sev='建议' },
    @{ Name='WSearch';  Label='Windows 搜索'; Sev='可选' },
    @{ Name='wuauserv'; Label='Windows Update'; Sev='可选' }
)
foreach ($s in $svcPlan) {
    $svc = Get-Service -Name $s.Name
    if ($svc) {
        $st = if ($svc.Status -eq 'Running') { '正常' } else { '警告' }
        $adv = if ($st -eq '警告') { "服务未运行，可手动启动 $($s.Name)（不影响多数游戏）" } else { '' }
        Add-Finding '系统服务' $s.Label $st $svc.Status $adv '' $s.Sev
        $col = if ($st -eq '正常') { 'Green' } else { 'DarkYellow' }
        Write-Line ("     " + $(if($st -eq '正常'){'[OK]   '}else{'[提示] '}) + $s.Label + " : " + $svc.Status) $col
    }
}
Write-Line ''

# ---------- 5. 游戏环境 ----------
Write-Line '  --------------------------------------------------------------'
Write-Line '   [5/6] 检测游戏平台与常用工具' 'Yellow'
Write-Line '  --------------------------------------------------------------'

# 注意：$env:ProgramFiles(x86) 必须写成 ${env:ProgramFiles(x86)}，否则路径解析错误
$pf86 = ${env:ProgramFiles(x86)}
$pf64 = $env:ProgramFiles
$platPlan = @(
    @{ Path="$pf86\Steam\steam.exe";   Name='Steam 客户端' },
    @{ Path="$pf86\Tencent\WeGame\wegame.exe"; Name='WeGame 客户端' },
    @{ Path="$pf64\Epic Games\Launcher\Portal\Binaries\Win32\EpicGamesLauncher.exe"; Name='Epic 客户端' },
    @{ Path="$pf64\NVIDIA Corporation\NVIDIA App\CEF\NVIDIA App.exe"; Name='NVIDIA App' },
    @{ Path="$pf86\Microsoft\Edge\Application\msedge.exe"; Name='Edge 浏览器' }
)
foreach ($p in $platPlan) {
    if (Test-Path -LiteralPath $p.Path) {
        Add-Finding '游戏环境' $p.Name '正常' '已安装' '' '' '可选'
        Write-Line ("     [OK]   " + $p.Name) 'Green'
    } else {
        Add-Finding '游戏环境' $p.Name '未装' '未检测到' '按需' '' '可选'
        Write-Line ("     [--]   " + $p.Name + "（未安装）") 'DarkGray'
    }
}
Write-Line ''

# ---------- 6. 汇总 ----------
Write-Line '  ==============================================================' 'Cyan'
$missing = @($Global:Findings | Where-Object { $_.Status -eq '缺失' })
$warns   = @($Global:Findings | Where-Object { $_.Status -eq '警告' })
$ok      = @($Global:Findings | Where-Object { $_.Status -eq '正常' })

$weight = @{ '必须' = 7; '建议' = 3; '可选' = 1 }
$score = 100
foreach ($m in $missing) { $score -= $weight[$m.Severity] }
foreach ($w in $warns)   { $score -= [math]::Round($weight[$w.Severity] / 2) }
if ($score -lt 10)  { $score = 10 }
if ($score -gt 100) { $score = 100 }
$score = [int]$score

$scoreColor = if ($score -ge 90) { 'Green' } elseif ($score -ge 70) { 'Yellow' } else { 'Red' }
$mustFix = @($missing | Where-Object { $_.Severity -eq '必须' })
$optFix  = @($missing | Where-Object { $_.Severity -ne '必须' })

Write-Line ("   体检结论：健康度 " + $score + " 分    正常 " + $ok.Count + " / 必装缺失 " + $mustFix.Count + " / 可选缺失 " + $optFix.Count + " / 警告 " + $warns.Count) $scoreColor
Write-Line ''
if ($mustFix.Count -gt 0) {
    Write-Line '   必须修复：' 'Red'
    foreach ($m in $mustFix) { Write-Line ("     - [" + $m.Category + "] " + $m.Item + "  → " + $m.Advice) 'Red' }
    Write-Line ''
}

# ============================ HTML 报告 ============================
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$reportPath = Join-Path $OutDir ("WinFix体检报告_" + $stamp + ".html")

if (-not $NoHtml) {
    $rows = New-Object System.Text.StringBuilder
    $groupOrder = @('系统','VC++运行库','DirectX','其他组件','显卡','.NET','系统服务','游戏环境')
    foreach ($g in $groupOrder) {
        $items = @($Global:Findings | Where-Object { $_.Category -eq $g })
        if ($items.Count -eq 0) { continue }
        foreach ($it in $items) {
            $cls = switch ($it.Status) {
                '正常' { 'ok' }
                '缺失' { if ($it.Severity -eq '可选') { 'opt' } else { 'bad' } }
                '警告' { 'warn' }
                default { 'na' }
            }
            $adv = if ($it.Advice) { $it.Advice } else { '-' }
            $dl  = if ($it.Download) { '<a href="' + $it.Download + '" target="_blank">官方下载</a>' } else { '-' }
            $sevCls = switch ($it.Severity) { '必须' { 'sv-must' } '建议' { 'sv-sug' } default { 'sv-opt' } }
            [void]$rows.AppendLine("<tr><td>$($it.Category)</td><td>$($it.Item)</td><td class=""$cls"">$($it.Status)</td><td><span class=""$sevCls"">$($it.Severity)</span></td><td>$($it.Detail)</td><td>$adv</td><td>$dl</td></tr>")
        }
    }

    if ($mustFix.Count -gt 0) {
        $li = ($mustFix | ForEach-Object { "<li><b>[$($_.Category)] $($_.Item)</b> — $($_.Advice)</li>" }) -join "`r`n"
        $mainBox = "<div class=""box badbox""><h3>&#9888; 必须修复 $($mustFix.Count) 项（不修会继续报错）</h3><ul>$li</ul></div>"
    } else {
        $mainBox = "<div class=""box okbox""><h3>&#10004; 核心环境完整</h3><p>必需项均已安装。若仍有报错，请提供报错窗口截图（含错误码）。</p></div>"
    }
    if ($optFix.Count -gt 0) {
        $li2 = ($optFix | ForEach-Object { "<li>$($_.Item) — $($_.Advice)</li>" }) -join "`r`n"
        $mainBox += "<div class=""box optbox""><h3>可选补充 $($optFix.Count) 项（老游戏才需要）</h3><ul>$li2</ul></div>"
    }

    $html = @"
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>WinFix 运行库体检报告</title>
<style>
*{box-sizing:border-box}body{font-family:"Microsoft YaHei",Segoe UI,sans-serif;background:#eef1f7;margin:0;padding:28px;color:#222}
.wrap{max-width:1120px;margin:0 auto;background:#fff;border-radius:14px;box-shadow:0 8px 32px rgba(20,40,80,.10);overflow:hidden}
.hd{background:linear-gradient(135deg,#1a73e8,#083f8f);color:#fff;padding:26px 32px}
.hd h1{margin:0 0 6px;font-size:23px;letter-spacing:.5px}.hd p{margin:0;opacity:.85;font-size:12.5px}
.score{padding:22px 32px;display:flex;align-items:center;gap:26px;border-bottom:1px solid #eef0f4;flex-wrap:wrap}
.circle{width:100px;height:100px;border-radius:50%;display:flex;flex-direction:column;align-items:center;justify-content:center;color:#fff;font-weight:700;flex:0 0 auto}
.c-green{background:linear-gradient(135deg,#2fb865,#199a4e)}.c-yellow{background:linear-gradient(135deg,#f0b429,#d99400)}.c-red{background:linear-gradient(135deg,#e85454,#c22b2b)}
.circle span{font-size:34px;line-height:1}.circle small{font-size:11px;opacity:.92;margin-top:5px}
.meta{font-size:13px;color:#4a5568;line-height:1.95;flex:1;min-width:300px}
.meta b{color:#1a202c}
.body{padding:6px 32px 32px}
table{width:100%;border-collapse:collapse;font-size:12.8px;margin:18px 0}
th{background:#f4f6fb;text-align:left;padding:10px 8px;border-bottom:2px solid #dfe4ec;font-weight:600;color:#2d3748;white-space:nowrap}
td{padding:8px;border-bottom:1px solid #eef0f4;vertical-align:top}
td.ok{color:#199a4e;font-weight:600}td.bad{color:#c22b2b;font-weight:700}td.opt{color:#8a93a5;font-weight:600}td.warn{color:#b8860b;font-weight:600}td.na{color:#888}
.sv-must{background:#fdecec;color:#c22b2b;padding:1px 7px;border-radius:9px;font-size:11.5px;font-weight:600}
.sv-sug{background:#eef4ff;color:#1a56c4;padding:1px 7px;border-radius:9px;font-size:11.5px}
.sv-opt{background:#f1f2f5;color:#6b7280;padding:1px 7px;border-radius:9px;font-size:11.5px}
.box{border-radius:10px;padding:16px 20px;margin:16px 0;font-size:13.3px;line-height:1.85}
.badbox{background:#fff5f5;border-left:4px solid #d93b3b}.okbox{background:#f2fbf5;border-left:4px solid #25a35a}
.optbox{background:#f8f9fb;border-left:4px solid #b6bcc9}
.box h3{margin:0 0 10px;font-size:14.5px}.box ul{margin:0;padding-left:20px}.box li{margin:4px 0}
.ft{padding:16px 32px;background:#fafbfd;color:#8a93a5;font-size:12px;border-top:1px solid #eef0f4}
.note{background:#fffbe6;border-left:4px solid #e6a100;padding:12px 18px;border-radius:8px;font-size:12.8px;line-height:1.85;margin-top:8px}
a{color:#1a73e8;text-decoration:none}a:hover{text-decoration:underline}
</style></head><body><div class="wrap">
<div class="hd"><h1>Windows 运行库体检报告</h1><p>生成时间 $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))　·　WinFix v1.1　·　$ShopName</p></div>
<div class="score">
  <div class="circle c-$($scoreColor.ToLower())"><span>$score</span><small>健康度</small></div>
  <div class="meta">
    <div><b>系统</b>　$osName</div>
    <div><b>版本</b>　$osBuild　·　$arch</div>
    <div><b>CPU</b>　$cpuName</div>
    <div><b>内存 / 系统盘</b>　$memGB GB　·　$sysDrive 剩余 $freeGB GB</div>
    <div><b>统计</b>　正常 $($ok.Count)　·　必装缺失 $($mustFix.Count)　·　可选缺失 $($optFix.Count)　·　警告 $($warns.Count)</div>
  </div>
</div>
<div class="body">
$mainBox
<table>
<tr><th style="width:11%">分类</th><th style="width:24%">检测项</th><th style="width:7%">状态</th><th style="width:6%">级别</th><th style="width:20%">详情</th><th style="width:22%">建议</th><th style="width:10%">下载</th></tr>
$($rows.ToString())
</table>
<div class="note"><b>修复说明：</b>安装「必须」项后请重启电脑再启动游戏。所有下载地址均为微软官方。出现"已安装相同或更高版本"可跳过。修完仍报错，请提供报错窗口截图（含 0xc000007b 等错误码）。</div>
</div>
<div class="ft">本报告由 WinFix 生成 · 仅排查本机运行环境 · 交付：$ShopName</div>
</div></body></html>
"@
    try {
        $utf8bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText($reportPath, $html, $utf8bom)
        Write-Line ("   报告已生成: " + $reportPath) 'Cyan'
    } catch {
        Write-Line ("   [!] 报告写入失败: " + $_.Exception.Message) 'Red'
    }
}

# ============================ 结尾 ============================
Write-Line ''
Write-Line '   官方修复入口：' 'Cyan'
Write-Line '     VC++ 2015-2022 x64 : https://aka.ms/vs/17/release/vc_redist.x64.exe' 'DarkGray'
Write-Line '     VC++ 2015-2022 x86 : https://aka.ms/vs/17/release/vc_redist.x86.exe' 'DarkGray'
Write-Line '     DirectX 最终用户运行时 : https://www.microsoft.com/download/details.aspx?id=35' 'DarkGray'
Write-Line '     .NET Framework 4.8 : https://dotnet.microsoft.com/download/dotnet-framework/net48' 'DarkGray'
Write-Line ''

if ($OpenFix) {
    Write-Line '   [*] 正在打开官方下载页...' 'Yellow'
    Start-Process 'https://aka.ms/vs/17/release/vc_redist.x64.exe'
    Start-Process 'https://www.microsoft.com/download/details.aspx?id=35'
}

Write-Line '  ==============================================================' 'Cyan'
Write-Line '   体检结束。装完缺失项后重启电脑。' 'Cyan'
Write-Line '  ==============================================================' 'Cyan'
Write-Line ''
if (-not $NoHtml) { Write-Line ("   报告路径: " + $reportPath) 'White' }
Write-Line ''
