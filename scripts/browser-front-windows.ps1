<# Proves the forced-browser fallback brings a REAL browser in front of the app. Local stand-in Worker and page only. Never Stripe, never a purchase. #>
param([Parameter(Mandatory = $true)][string] $AppExe, [Parameter(Mandatory = $true)][string] $OutDir, [string] $Seed)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class F { [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
 [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
"@
[void][F]::SetProcessDPIAware()
$log = Join-Path $OutDir "results.txt"
function Note($t) { Write-Host $t; Add-Content -Path $log -Value $t }
function Shot($name) {
  $s = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $b = New-Object System.Drawing.Bitmap $s.Width, $s.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($s.Location, [System.Drawing.Point]::Empty, $s.Size); $g.Dispose()
  $b.Save((Join-Path $OutDir "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
}
# Edge asks "Make Microsoft Edge your own" on first start, which would cover the test page: switch the first-run screens off (a policy, as an organisation would).
New-Item -Path "HKLM:\SOFTWARE\Policies\Microsoft\Edge" -Force | Out-Null
foreach ($k in "HideFirstRunExperience", "BrowserSignin", "PromotionalTabsEnabled", "ImportOnEachLaunch") { }
Set-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Edge" -Name HideFirstRunExperience -Value 1 -Type DWord
Set-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Edge" -Name PromotionalTabsEnabled -Value 0 -Type DWord
Set-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Edge" -Name DefaultBrowserSettingEnabled -Value 0 -Type DWord
$port = 8099
$srv = Start-Process python -ArgumentList (Join-Path $PSScriptRoot "fake-worker.py"), $port -PassThru -WindowStyle Hidden
Start-Sleep -Seconds 2
$data = Join-Path $env:RUNNER_TEMP "ktd-data-front"; New-Item -ItemType Directory -Force -Path (Join-Path $data "KeepTheDiff") | Out-Null
if ($Seed) { Copy-Item $Seed (Join-Path $data "KeepTheDiff\state.json") -Force }
$env:LOCALAPPDATA = $data
$env:JAVA_TOOL_OPTIONS = "-Dkeepthediff.server=http://127.0.0.1:$port"
$env:KTD_CHECKOUT_AUTOSAVE = "1"; $env:KTD_CHECKOUT_SIM = "stall,fast"
$env:KTD_CHECKOUT_BROWSER_REAL_URL = "http://127.0.0.1:$port/page"; $env:KTD_OPEN_UPGRADE_AFTER = "8"; $env:KTD_CHECKOUT_REOPEN_AFTER = "45"
$app = Start-Process -FilePath $AppExe -ArgumentList "--screen=goals", "--size=1100x940" -PassThru
$t0 = Get-Date; $up = $false
for ($i = 0; $i -lt 120 -and -not $up; $i++) {
  if (Get-Process | Where-Object { $_.MainWindowTitle -eq "Keep the Diff" -and $_.MainWindowHandle -ne 0 }) { $up = $true } else { Start-Sleep -Milliseconds 500 }
}
Note "app window up: $up"
$front = $false
$script:again = $false
for ($s = 0; $s -lt 62; $s++) {
  $h = [F]::GetForegroundWindow(); $sb = New-Object System.Text.StringBuilder 256; [void][F]::GetWindowText($h, $sb, 256)
  $title = $sb.ToString()
  Note ("t+{0:00}s foreground: '{1}'" -f $s, $title)
  Shot ("frame-{0:00}" -f $s)
  if ($title -like "*KTD Proof Page*") { $front = $true; Note "BROWSER IN FRONT at t+$s s" }
  if ($s -eq 32) { Note "driver: bringing the app back to the front so the fallback screen with the link is visible"; [void](New-Object -ComObject WScript.Shell).AppActivate("Keep the Diff") }
  if ($s -ge 44 -and $title -like "*KTD Proof Page*" -and -not $script:again) { $script:again = $true; Note "BROWSER IN FRONT AGAIN after Open the page again at t+$s s" }
  Start-Sleep -Seconds 1
}
Note "browser came to the front (foreground title contained the page title): $front"
Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like "*KTD Proof Page*" } | ForEach-Object { Note "browser process: $($_.ProcessName)"; Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue
