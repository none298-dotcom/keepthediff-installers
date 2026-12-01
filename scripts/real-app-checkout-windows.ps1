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
  if (Test-Path $data) { Remove-Item $data -Recurse -Force }
  $dir = Join-Path $data "KeepTheDiff"; New-Item -ItemType Directory -Force -Path $dir | Out-Null
  if ($Seed) { Copy-Item $Seed (Join-Path $dir "state.json") -Force }
}

# Where things are, measured from the top-left of the app window's outer frame (the same on every platform: the window is --size=1100x940).
$spots = @{ whatsnew = @(704, 98); settings = @(89, 894); goals = @(80, 169); diffs = @(78, 221) }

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
  Reseed
  $saved = @{}
  $envs["LOCALAPPDATA"] = $data
  foreach ($k in $envs.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $envs[$k]) }
  $p = Start-Process -FilePath $AppExe -ArgumentList "--screen=$screen", "--size=1100x940" -PassThru
  $t0 = Get-Date
  foreach ($step in $timeline) {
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
function Shots($times) { $times | ForEach-Object { , @($_, "shot", ("{0:00}s" -f $_)) } }

$stub = Join-Path $env:RUNNER_TEMP "browser-stub.txt"
$stub = Join-Path $env:RUNNER_TEMP "browser-stub.txt"
# BEFORE: the free app, three screens (locked rows, the green button).
Scenario "before" @{} "goals" (@(,@(8, "shot", "goals-with-whats-new")) + @(,@(9, "click", "whatsnew")) + @(,@(11, "shot", "goals")) + @(,@(12, "click", "settings")) + @(,@(14, "shot", "settings")) + @(,@(15, "click", "diffs")) + @(,@(17, "shot", "home")))
Scenario "live" @{ KTD_CHECKOUT_AUTOSAVE = "1" } "premium" (Shots @(5, 8, 12, 20))
if (Test-Path $stub) { Remove-Item $stub }
Scenario "stall" @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "stall,fast"; KTD_CHECKOUT_BROWSER_STUB = $stub } "premium" (Shots @(5, 7, 10, 14))
Note "browser stub file written: $(Test-Path $stub)"
# PAID (simulated server answer; the email send is the app's real install-link call, to a reserved example.com address).
$walk = @(Shots @(6, 10, 14, 18, 22, 26, 30, 34, 38, 42, 46, 50)) + @(,@(54, "click", "whatsnew")) + @(,@(56, "shot", "after-home")) + @(,@(57, "click", "settings")) + @(,@(59, "shot", "after-settings")) + @(,@(60, "click", "goals")) + @(,@(62, "shot", "after-goals"))
Scenario "paid" @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "paid"; KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "ok"; KTD_CHECKOUT_SCRIPT = "stars,reviewclose,email=ci-test@example.com,send,close,maybe_later,yes,done" } "premium" $walk
# Thank you with the paid address only (no signed-in address, no script): the email field should be prefilled from the payment.
Scenario "paidprefill" @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "paid"; KTD_CHECKOUT_PAID_EMAIL = "paid@example.com" } "premium" (Shots @(8, 12, 16))
Note "done"
