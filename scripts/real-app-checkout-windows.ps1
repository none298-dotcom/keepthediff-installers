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
Add-Type 'using System.Runtime.InteropServices; public static class D { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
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

function Scenario($name, $envs, $shots) {
  Note "== scenario $name : env $($envs.Keys -join ', '), shots at $($shots -join ',') s"
  Reseed
  $saved = @{}
  $envs["LOCALAPPDATA"] = $data
  foreach ($k in $envs.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $envs[$k]) }
  $p = Start-Process -FilePath $AppExe -ArgumentList "--screen=premium", "--size=1100x860" -PassThru
  $t0 = Get-Date
  foreach ($s in $shots) {
    $wait = $s - ((Get-Date) - $t0).TotalSeconds
    if ($wait -gt 0) { Start-Sleep -Seconds $wait }
    if ($p.HasExited) { Note "the app exited (code $($p.ExitCode)) before $s s"; break }
    Shot ("{0}-{1:00}s" -f $name, $s)
  }
  Get-Process -Name KtdCheckout -ErrorAction SilentlyContinue | ForEach-Object { Note "payment helper still running pid $($_.Id)" }
  if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
  Start-Sleep -Seconds 3
  $left = Get-Process -Name KtdCheckout -ErrorAction SilentlyContinue
  Note "payment helper after the app was stopped: $(if ($left) { 'STILL RUNNING' } else { 'gone' })"
  $left | Stop-Process -Force -ErrorAction SilentlyContinue
  foreach ($k in $envs.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
}

$stub = Join-Path $env:RUNNER_TEMP "browser-stub.txt"
Scenario "live" @{ KTD_CHECKOUT_AUTOSAVE = "1" } @(5, 8, 12, 20)
if (Test-Path $stub) { Remove-Item $stub }
Scenario "stall" @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "stall,fast"; KTD_CHECKOUT_BROWSER_STUB = $stub } @(5, 7, 10, 14)
Note "browser stub file written: $(Test-Path $stub)"
Scenario "paid" @{ KTD_CHECKOUT_AUTOSAVE = "1"; KTD_CHECKOUT_SIM = "paid"; KTD_CHECKOUT_PAID_EMAIL = "paid@example.com"; KTD_CHECKOUT_SIGNED_EMAIL = "signed@example.com"; KTD_CHECKOUT_ATTACH = "ok"; KTD_CHECKOUT_SCRIPT = "stars,reviewclose,close,back,maybe_later,done" } @(6, 10, 14, 18, 22, 26, 30, 34, 38, 42, 46)
Note "done"
