<#
本机跑移动版（2026-12-05 起用户允许本机跑 Godot，为了比等 CI 快）：和 CI Linux 任务同样参数的逻辑测试 / 截图，
结果在 out\local\<模式>_<时间>\（每项一个日志 + summary.txt）。

在 .wt\local 工作树里跑（检出 -Ref，默认主工作树的 HEAD）：导入会改写 .import、生成 .uid，放在主工作树里会弄脏 git；
要测的改动先在本地提交。每项用自己的 APPDATA（结果目录的 appdata\<项>），user:// 和 CI 一样从空存档开始，几项同时跑也不串。

  pwsh -File tools\local_godot.ps1 tests                          全部逻辑测试（-Parallel 几项同时跑，默认 1）
  pwsh -File tools\local_godot.ps1 tests -Only racetest,desktest  只跑几项（autotest racetest chaostest itemtest guard cartest desktest startup）
  pwsh -File tools\local_godot.ps1 tests -Only chaostest -ChaosOnly monster,hover   随机效果只跑这几个（约半分钟）
  pwsh -File tools\local_godot.ps1 shots                          画质截图 gfx / fp / q3（显卡用本机的，一项一项跑）
  pwsh -File tools\local_godot.ps1 shots -Only main,ui,mac,chaos  其余截图
  pwsh -File tools\local_godot.ps1 import                         只检出 + 导入

逻辑测试 --headless，不开窗口。截图必须有窗口：开在所有屏幕的右边外面（--position），万一出现在屏幕上就马上挪走、不激活。
局域网 / 中转联机测试（要 Python 对端）、出包和发布前的整套测试仍在 CI。
#>
param(
	[Parameter(Position = 0)][ValidateSet('import', 'tests', 'shots')][string]$Mode = 'tests',
	[string[]]$Only = @(),
	[string]$Ref = 'HEAD',
	[int]$Parallel = 1,
	[string]$ChaosOnly = '',
	[string]$Godot = 'D:\ProgramFiles\Godot\4.7.2\Godot_v4.7.2-stable_win64_console.exe'
)
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}
$repo = Split-Path -Parent $PSScriptRoot
$wt = Join-Path $repo '.wt\local'
$game = Join-Path $wt 'game'
$guiName = [IO.Path]::GetFileNameWithoutExtension(($Godot -replace '_console\.exe$', '.exe'))
$out = Join-Path $repo ('out\local\{0}_{1}' -f $Mode, (Get-Date -Format 'yyyyMMdd_HHmmss'))
$sum = Join-Path $out 'summary.txt'
New-Item -ItemType Directory -Force $out | Out-Null
$t0 = Get-Date

Add-Type -Namespace ApexLocal -Name Win -MemberDefinition @'
public struct RECT { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
'@
# 虚拟屏幕（所有显示器拼起来）的范围；截图窗口放在它右边外面
$vx = [ApexLocal.Win]::GetSystemMetrics(76); $vy = [ApexLocal.Win]::GetSystemMetrics(77)
$vw = [ApexLocal.Win]::GetSystemMetrics(78); $vh = [ApexLocal.Win]::GetSystemMetrics(79)
$offX = $vx + $vw + 400; $offY = $vy + 50
$script:moved = 0

function Move-Offscreen {
	foreach ($p in Get-Process -Name $guiName -ErrorAction SilentlyContinue) {
		if ($p.StartTime -lt $t0 -or $p.MainWindowHandle -eq [IntPtr]::Zero) { continue }
		$r = New-Object ApexLocal.Win+RECT
		if (-not [ApexLocal.Win]::GetWindowRect($p.MainWindowHandle, [ref]$r)) { continue }
		if ($r.Left -lt ($vx + $vw) -and $r.Right -gt $vx -and $r.Top -lt ($vy + $vh) -and $r.Bottom -gt $vy) {
			# HWND_BOTTOM；SWP_NOSIZE | SWP_NOACTIVATE
			[void][ApexLocal.Win]::SetWindowPos($p.MainWindowHandle, [IntPtr]1, $offX, $offY, 0, 0, 0x0011)
			$script:moved++
		}
	}
}

# 经 cmd 起进程：输出原样重定向进日志（不经 PowerShell 转码），APPDATA 换成这一项自己的目录（user:// 跟着走）
function Start-Godot([string[]]$GArgs, [string]$Log, [string]$AppData) {
	New-Item -ItemType Directory -Force $AppData | Out-Null
	$a = ($GArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
	$c = '/d /c "set "APPDATA={0}"&& "{1}" {2} > "{3}" 2>&1"' -f $AppData, $Godot, $a, $Log
	$p = Start-Process -FilePath $env:ComSpec -ArgumentList $c -NoNewWindow -PassThru
	$null = $p.Handle
	return $p
}

# 等进程结束；超时连子进程一起杀记 124（同 CI 的 timeout），日志超过 100 MB（同一个报错每帧刷屏）也杀掉记 125
function Step-Run($r, [int]$TimeoutS) {
	if ($r.P.HasExited) { $r.P.WaitForExit(); return $r.P.ExitCode }
	$s = $r.SW.Elapsed.TotalSeconds
	if ($s -gt $TimeoutS) { & taskkill.exe /T /F /PID $r.P.Id *> $null; $r.P.WaitForExit(); return 124 }
	if ($s -gt $r.Next) {
		$r.Next = $s + 2
		if ((Test-Path $r.Log) -and (Get-Item $r.Log).Length -gt 100MB) { & taskkill.exe /T /F /PID $r.P.Id *> $null; $r.P.WaitForExit(); return 125 }
	}
	return $null
}

function Sync-Worktree {
	$sha = (& git -C $repo rev-parse --verify "$Ref^{commit}" 2>$null)
	if (-not $sha) { throw "找不到提交 $Ref" }
	$sha = $sha.Trim()
	if (-not (Test-Path (Join-Path $wt '.git'))) {
		& git -C $repo worktree add --detach $wt $sha 2>&1 | Out-Null
	} else {
		# 导入生成的改动（.import / .uid）跟着带过去；上游也改了同一文件时强制检出，后面的导入会重新生成
		& git -C $wt checkout -q --detach $sha 2>$null
		if ($LASTEXITCODE -ne 0) { & git -C $wt checkout -q -f --detach $sha 2>&1 | Out-Null }
	}
	if ((& git -C $wt rev-parse HEAD).Trim() -ne $sha) { throw "工作树没切到 $sha" }
	return $sha
}

function Test-Log([string]$Log, [string]$Mark, [string]$Err) {
	if (-not (Test-Path $Log)) { return '没有日志' }
	if (Select-String -LiteralPath $Log -Pattern $Err -Quiet) { return '脚本报错' }
	if ($Mark -and -not (Select-String -LiteralPath $Log -Pattern $Mark -SimpleMatch -Quiet)) { return "没有 $Mark" }
	return ''
}

$sha = Sync-Worktree
"提交 $sha（$Ref），工作树 $wt" | Tee-Object $sum
# Godot 4.7.2 在 Windows 上从头导入偶尔中途崩（0xC0000005，2026-12-05 遇到过一次），再跑一次会接着导完
for ($i = 1; $i -le 3; $i++) {
	$r = @{ P = Start-Godot @('--headless', '--path', $game, '--import') (Join-Path $out "import$i.log") (Join-Path $out 'appdata\import'); SW = [Diagnostics.Stopwatch]::StartNew(); Log = (Join-Path $out "import$i.log"); Next = 2 }
	while ($null -eq ($code = Step-Run $r 900)) { Start-Sleep -Milliseconds 250 }
	'导入（第 {0} 次）{1} 秒，退出码 {2}' -f $i, [int]$r.SW.Elapsed.TotalSeconds, $code | Tee-Object $sum -Append
	if ($code -eq 0) { break }
}
if ($code -ne 0) { '导入失败，不往下跑' | Tee-Object $sum -Append; exit 2 }
if ($Mode -eq 'import') { exit 0 }

$h = @('--headless', '--path', $game)
$w = @('--path', $game, '--position', "$offX,$offY")
$e0 = 'SCRIPT ERROR|Parse Error'
$items = [ordered]@{}
if ($Mode -eq 'tests') {
	# 按 CI 的顺序；同时跑时先开最慢的几项
	$items['autotest'] = @{ A = $h + @('--fixed-fps', '120', '--', '--autotest'); T = 720; M = 'AUTOTEST PASS' }
	$items['racetest'] = @{ A = $h + @('--fixed-fps', '120', '--', '--racetest'); T = 600; M = 'RACETEST PASS' }
	$items['chaostest'] = @{ A = $h + @('--max-fps', '240', '--', '--chaostest') + $(if ($ChaosOnly) { @("--chaosonly=$ChaosOnly") } else { @() }); T = 900; M = 'CHAOSTEST PASS' }
	$items['itemtest'] = @{ A = $h + @('--max-fps', '240', '--', '--itemtest'); T = 600; M = 'ITEMTEST PASS' }
	foreach ($gc in 'ref_speed', 'ref_tp', 'ref_lap', 'dilation', 'shadow', 'record') {
		$items["guard_$gc"] = @{ A = $h + @('--fixed-fps', '120', '--', "--guardtest=$gc"); T = 240; M = "GUARDTEST $gc PASS"; G = 'guard' }
	}
	$items['cartest'] = @{ A = $h + @('--fixed-fps', '120', '--', '--cartest'); T = 400; M = 'CARTEST PASS' }
	$items['desktest'] = @{ A = $h + @('--fixed-fps', '120', '--', '--desktest'); T = 300; M = 'DESKTEST PASS' }
	$items['startup'] = @{ A = $h + @('--quit-after', '400'); T = 180; M = ''; E = "$e0|缺文件" }
} else {
	$Parallel = 1
	$m = @('--rendering-method', 'mobile', '--rendering-driver', 'vulkan', '--resolution', '1334x616')
	$f = @('--rendering-method', 'forward_plus', '--rendering-driver', 'vulkan', '--resolution', '1334x616')
	$items['gfx'] = @{ A = $w + $m + @('--fixed-fps', '60', '--', "--gfxshots=$out\gfxshots", '--gfxlite'); T = 900; M = 'GFXTEST PASS'; D = 'gfxshots' }
	$items['fp'] = @{ A = $w + $f + @('--fixed-fps', '60', '--', "--gfxshots=$out\gfxshots_fp", '--gfxlite', '--gfxq=3', '--gfxmaps=0,5'); T = 900; M = 'GFXTEST PASS'; D = 'gfxshots_fp' }
	$items['q3'] = @{ A = $w + $m + @('--fixed-fps', '60', '--', "--gfxshots=$out\gfxshots_q3", '--gfxlite', '--gfxq=3', '--gfxmaps=0'); T = 600; M = 'GFXTEST PASS'; D = 'gfxshots_q3' }
	$items['main'] = @{ A = $w + $m + @('--fixed-fps', '60', '--', "--shots=$out\shots"); T = 2400; M = ''; D = 'shots' }
	$items['ui'] = @{ A = $w + $m + @('--fixed-fps', '60', '--', "--uishots=$out\shots_ui"); T = 900; M = ''; D = 'shots_ui' }
	$items['mac'] = @{ A = $w + @('--rendering-method', 'mobile', '--rendering-driver', 'vulkan', '--resolution', '1280x800', '--fixed-fps', '60', '--', '--desktop', "--uishots=$out\shots_mac"); T = 1200; M = ''; D = 'shots_mac' }
	$items['chaos'] = @{ A = $w + $m + @('--', '--chaostest', "--chaosshots=$out\shots"); T = 1200; M = ''; D = 'shots' }
}

$sel = if ($Only.Count -gt 0) { $Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ } } elseif ($Mode -eq 'shots') { @('gfx', 'fp', 'q3') } else { @($items.Keys) }
$queue = [Collections.Generic.Queue[string]]::new()
foreach ($k in @($items.Keys)) { if ($sel -contains $k -or ($items[$k].G -and $sel -contains $items[$k].G)) { $queue.Enqueue($k) } }
"{0} 项，同时跑 {1} 项" -f $queue.Count, [Math]::Max(1, $Parallel) | Tee-Object $sum -Append
$running = [ordered]@{}
$fails = 0
while ($queue.Count -gt 0 -or $running.Count -gt 0) {
	while ($running.Count -lt [Math]::Max(1, $Parallel) -and $queue.Count -gt 0) {
		$k = $queue.Dequeue()
		$it = $items[$k]
		if ($it.D) { New-Item -ItemType Directory -Force (Join-Path $out $it.D) | Out-Null }
		$log = Join-Path $out "$k.log"
		$running[$k] = @{ P = Start-Godot $it.A $log (Join-Path $out "appdata\$k"); SW = [Diagnostics.Stopwatch]::StartNew(); Log = $log; Next = 2 }
	}
	foreach ($k in @($running.Keys)) {
		$r = $running[$k]
		$it = $items[$k]
		$code = Step-Run $r $it.T
		if ($null -eq $code) { continue }
		$running.Remove($k)
		$bad = Test-Log $r.Log $it.M $(if ($it.E) { $it.E } else { $e0 })
		if (-not $bad -and $code -ne 0) { $bad = "退出码 $code" }
		if ($code -eq 124) { $bad = "超时（$($it.T) 秒）" }
		if ($code -eq 125) { $bad = '日志刷屏超过 100 MB，提前停了' }
		$n = if ($it.D) { ' {0} 张图' -f @(Get-ChildItem (Join-Path $out $it.D) -File -ErrorAction SilentlyContinue).Count } else { '' }
		if ($bad) { $fails++ }
		('{0,-16} {1,-4} {2,5} 秒{3}  {4}' -f $k, $(if ($bad) { 'FAIL' } else { 'ok' }), [int]$r.SW.Elapsed.TotalSeconds, $n, $bad) | Tee-Object $sum -Append
	}
	if ($Mode -eq 'shots') { Move-Offscreen; Start-Sleep -Milliseconds 25 } else { Start-Sleep -Milliseconds 250 }
}
if ($Mode -eq 'shots') { "截图窗口出现在屏幕上被挪走 $script:moved 次" | Tee-Object $sum -Append }
"结果：{0} 项没过，共 {1} 秒；日志在 {2}" -f $fails, [int]((Get-Date) - $t0).TotalSeconds, $out | Tee-Object $sum -Append
exit $(if ($fails -gt 0) { 1 } else { 0 })
