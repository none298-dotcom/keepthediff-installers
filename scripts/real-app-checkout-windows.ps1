<#
  Drives the REAL Keep the Diff desktop app (a -PdevTools build, isolated data folder) through the checkout, and photographs it.
  Never pays, never types into Stripe. Dev-only flags (KTD_CHECKOUT_*) are read only by -PdevTools builds.
  Real: the app, its window, the payment window helper, the real hosted Stripe page (unpaid session from the Worker).
  Stubbed: "paid" (the server saying paid, KTD_CHECKOUT_SIM=paid), the browser (KTD_CHECKOUT_BROWSER_STUB writes the address to a file).
#>
param([Parameter(Mandatory = $true)][string] $AppExe, [Parameter(Mandatory = $true)][string] $OutDir, [string] $Seed)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class D {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
"@
[void][D]::SetProcessDPIAware()
$log = Join-Path $OutDir "results.txt"
function Note($t) { Write-Host $t; Add-Content -Path $log -Value $t }

function Shot($name) {
  $s = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $s.Width, $s.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($s.Location, [System.Drawing.Point]::Empty, $s.Size); $g.Dispose()
  $bmp.Save((Join-Path $OutDir "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

$data = Join-Path $env:RUNNER_TEMP "ktd-data"
function Reseed {
  if (Test-Path $data) { Remove-Item $data -Recurse -Force -ErrorAction SilentlyContinue }
  $dir = Join-Path $data "KeepTheDiff"; New-Item -ItemType Directory -Force -Path $dir | Out-Null
  if ($Seed) { Copy-Item $Seed (Join-Path $dir "state.json") -Force }
}

# Where things are, measured from the top-left of the app window's outer frame (the same on every platform: the window is --size=1100x940).
$spots = @{ whatsnew = @(704, 98); settings = @(89, 894); goals = @(80, 169); diffs = @(78, 221); history = @(85, 273) }

function Click($p, $spot) {
    $h = [D]::FindWindow($null, "Keep the Diff")
  $r = New-Object D+RECT
  if ($h -ne [IntPtr]::Zero) { [void][D]::GetWindowRect($h, [ref]$r) } else { $r.L = 56; $r.T = 49; Note "  (window not found by title; using the position every earlier run showed, 56,49)" }
  $x = $r.L + $spots[$spot][0]; $y = $r.T + $spots[$spot][1]
  [void][D]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 300
  [D]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 80; [D]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  Note "  click $spot at screen $x,$y"
}

# $timeline: @(seconds, "shot", name) or @(seconds, "click", spot)
function Scenario($name, $envs, $screen, $timeline) {
  Note "== scenario $name : env $($envs.Keys -join ', '), screen $screen"
  $script:data = Join-Path $env:RUNNER_TEMP ("ktd-data-" + $name)   # a fresh folder each time: the last app may still hold the old one
  Reseed
  $saved = @{}
  $envs["LOCALAPPDATA"] = $data
  foreach ($k in $envs.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $envs[$k]) }
  $tstart = Get-Date
  $p = Start-Process -FilePath $AppExe -ArgumentList "--screen=$screen", "--size=1100x940" -PassThru
  # The clock starts when the app's window is up (a cold start takes a few seconds), as on Linux.
  $up = $false
  for ($i = 0; $i -lt 120 -and -not $up; $i++) {
    $w = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq "Keep the Diff" -and $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if ($w) { $up = $true } else { Start-Sleep -Milliseconds 500 }
  }
  Note "  app window up: $up (about $([int]((Get-Date) - $tstart).TotalSeconds) s)"
  Start-Sleep -Seconds 2
  $t0 = Get-Date
  foreach ($item in ($timeline -split " " | Where-Object { $_ })) {
    $parts = $item -split ":"; $step = @([int]$parts[0], $parts[1], $parts[2])
    $wait = $step[0] - ((Get-Date) - $t0).TotalSeconds
    if ($wait -gt 0) { Start-Sleep -Seconds $wait }
    if ($p.HasExited) { Note "the app exited (code $($p.ExitCode)) before $($step[0]) s"; break }
    $p.Refresh()
    if ($step[1] -eq "shot") { Shot ("{0}-{1}" -f $name, $step[2]) } else { Click $p $step[2] }
  }
  if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
  Start-Sleep -Seconds 3
  $left = Get-Process -Name KtdCheckout -ErrorAction SilentlyContinue
  Note "payment helper after the app was stopped: $(if ($left) { 'STILL RUNNING' } else { 'gone' })"
  $left | Stop-Process -Force -ErrorAction SilentlyContinue
  foreach ($k in $envs.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
}
function Shots($times) { ($times | ForEach-Object { "{0}:shot:{0:00}s" -f $_ }) -join " " }

$stub = Join-Path $env:RUNNER_TEMP "browser-stub.txt"
$basePaid = @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "paid"; KTD_CHECKOUT_SEND = "ok" }
function Paid($name, $extra, $script, $shots) {
  $e = $basePaid.Clone(); foreach ($k in $extra.Keys) { $e[$k] = $extra[$k] }
  if ($script) { $e["KTD_CHECKOUT_SCRIPT"] = $script }
  Scenario $name $e "premium" (Shots $shots)
}
$enabledTail = "38:click:whatsnew 40:shot:after-home 41:click:settings 43:shot:after-settings 44:click:goals 46:shot:after-goals 47:click:history 49:shot:after-history"
$finish = "email=ci-test@example.com,send,close,maybe_later,yes,done"

# BEFORE: the free app. Goals, Settings, History.
Scenario "before" @{} "goals" "8:shot:goals-with-whats-new 9:click:whatsnew 11:shot:goals 12:click:settings 14:shot:settings 15:click:history 17:shot:history 18:click:diffs 20:shot:home"
# Loading Checkout (bounce), the real Stripe page over the real app.
Scenario "live" @{ KTD_CHECKOUT_AUTOSAVE = "1" } "premium" (Shots @(1, 3, 6, 12, 20))
# Reload, and the browser fallback (browser stubbed).
if (Test-Path $stub) { Remove-Item $stub }
Scenario "stall" @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "stall"; KTD_CHECKOUT_BROWSER_STUB = $stub } "premium" (Shots @(0, 2, 4, 7, 9, 12, 14))
Note "browser stub file written: $(Test-Path $stub)"
# Thank you variants: (a) walk-through name, (b) paid first name only, (c) no name, (d) paid address prefilled.
Paid "ty-a-walkname" @{ KTD_CHECKOUT_WALK_NAME = "Sam"; KTD_CHECKOUT_PAID_EMAIL = "paid@example.com" } $null @(8, 11)
Paid "ty-b-paidname" @{ KTD_CHECKOUT_PAID_FIRST_NAME = "Jamie"; KTD_CHECKOUT_PAID_EMAIL = "paid@example.com" } $null @(11)
Paid "ty-c-noname" @{} $null @(11)
Paid "ty-d-prefill" @{ KTD_CHECKOUT_PAID_EMAIL = "paid@example.com" } $null @(11)
# Stars, the review page opened from it and closed back.
Paid "review" @{ KTD_CHECKOUT_PAID_EMAIL = "paid@example.com" } "stars,reviewclose" @(11, 13, 15, 17, 19)
# After Send (Sent, Send Again).
Paid "sent" @{} "email=ci-test@example.com,send" @(15, 19)
# Are-you-sure: page 1 (neither done), page 2 (review done, asks for email), page 3 (email done, asks for review).
Paid "sure1" @{} "close" @(14)
Paid "sure2" @{} "reviewdone,close" @(14, 18)
Paid "sure3" @{} "email=ci-test@example.com,send,close" @(18, 22, 26)
# Attach page: ask (settled, no tap), success, failed.
Paid "attach-ask" @{ KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "ok" } "email=ci-test@example.com,send,close,maybe_later" @(22, 24, 26, 28, 31)
Paid "attach-ok" @{ KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "ok" } "email=ci-test@example.com,send,close,maybe_later,yes" @(26, 29, 32)
Paid "attach-fail" @{ KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "fail" } "email=ci-test@example.com,send,close,maybe_later,yes" @(26, 29, 32)
# The fully enabled app after BOTH completion paths.
# (ii) the in-app window path: the payment window is open when the (simulated) confirmation arrives.
Scenario "enabled-window" ($basePaid + @{ KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "ok"; KTD_CHECKOUT_SCRIPT = $finish }) "premium" ("3:shot:window-open 5:shot:window-open-2 7:shot:successful-checkout 11:shot:thank-you " + $enabledTail)
# (i) the forced browser path: the window never loads, the browser is stubbed, then the (simulated) confirmation arrives.
if (Test-Path $stub) { Remove-Item $stub }
$eb = $basePaid.Clone(); $eb["KTD_CHECKOUT_SIM"] = "paid,stall,fast"
Scenario "enabled-browser" ($eb + @{ KTD_CHECKOUT_BROWSER_STUB = $stub; KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "ok"; KTD_CHECKOUT_SCRIPT = $finish }) "premium" ("2:shot:reload 4:shot:browser-fallback 6:shot:successful-checkout 10:shot:thank-you " + $enabledTail)
Note "done"
