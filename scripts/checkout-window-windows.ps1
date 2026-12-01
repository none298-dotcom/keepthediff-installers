<#
.SYNOPSIS
  Runs KtdCheckout.exe (the in-app payment window) against a REAL hosted Stripe Checkout page and photographs it.
  Nothing is typed into the page and nothing is paid: the session is created UNPAID by the app's own public calls
  (link start, then checkout) against the deployed server, exactly as the app does.
#>
param(
  [Parameter(Mandatory = $true)][string] $Exe,
  [Parameter(Mandatory = $true)][string] $OutDir,
  [int] $LoadSeconds = 14
)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class W {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
"@
[void][W]::SetProcessDPIAware()
$log = Join-Path $OutDir "results.txt"
function Note($t) { Write-Host $t; Add-Content -Path $log -Value $t }

function Shot($name, $h) {
  $s = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $s.Width, $s.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($s.Location, [System.Drawing.Point]::Empty, $s.Size); $g.Dispose()
  $bmp.Save((Join-Path $OutDir "$name-screen.png"), [System.Drawing.Imaging.ImageFormat]::Png)
  if ($h -ne [IntPtr]::Zero) {
    $r = New-Object W+RECT; [void][W]::GetWindowRect($h, [ref]$r)
    $w = $r.R - $r.L; $ht = $r.B - $r.T
    $crop = $bmp.Clone((New-Object System.Drawing.Rectangle ([Math]::Max(0, $r.L)), ([Math]::Max(0, $r.T)), ([Math]::Min($w, $s.Width - [Math]::Max(0, $r.L))), ([Math]::Min($ht, $s.Height - [Math]::Max(0, $r.T)))), $bmp.PixelFormat)
    $crop.Save((Join-Path $OutDir "$name-window.png"), [System.Drawing.Imaging.ImageFormat]::Png); $crop.Dispose()
    Note "$name : window rect $($r.L),$($r.T) ${w}x${ht}, dpi $([W]::GetDpiForWindow($h))"
  }
  $bmp.Dispose()
}

function Rect($h) { $r = New-Object W+RECT; [void][W]::GetWindowRect($h, [ref]$r); return $r }

function StartHelper($helperArgs) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo $Exe
  $psi.Arguments = $helperArgs
  $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.UseShellExecute = $false
  $psi.StandardInputEncoding = New-Object System.Text.UTF8Encoding($false)
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  return [System.Diagnostics.Process]::Start($psi)
}
function Lines($p, $url) {
  $p.StandardInput.NewLine = "`n"
  $p.StandardInput.WriteLine($url)
  $p.StandardInput.WriteLine("title=Keep the Diff"); $p.StandardInput.WriteLine("close=Close"); $p.StandardInput.WriteLine("note=Payment by Stripe")
  $p.StandardInput.WriteLine("start"); $p.StandardInput.Flush()
}
function ReadUntil($p, $prefix, $seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    $t = $p.StandardOutput.ReadLineAsync()
    if (-not $t.Wait([Math]::Max(100, [int](($deadline - (Get-Date)).TotalMilliseconds)))) { return $null }
    $line = $t.Result
    if ($null -eq $line) { return $null }
    Note "  helper says: $line"
    if ($line.StartsWith($prefix)) { return $line }
  }
  return $null
}

# 1. Refusals: nothing may be shown for an address that is not Stripe's or ours.
foreach ($bad in "https://evil.example.com/pay", "http://checkout.stripe.com/x", "https://checkout.stripe.com.evil.com/x", "https://user@checkout.stripe.com/x") {
  $p = StartHelper ""; Lines $p $bad
  $out = $p.StandardOutput.ReadToEnd(); [void]$p.WaitForExit(15000)
  Note "refusal: $bad -> exit $($p.ExitCode), said '$($out.Trim())'"
  if ($p.ExitCode -ne 11) { throw "A refused address must exit 11, got $($p.ExitCode)" }
}

# 2. A real session, created unpaid.
$base = "https://keepthediff.com"
$start = Invoke-RestMethod -Method Post "$base/api/link/start"
$body = @{ code = $start.code; plan = "annual"; currency = "usd" } | ConvertTo-Json -Compress
$session = Invoke-RestMethod -Method Post "$base/api/checkout" -ContentType "application/json" -Body $body
$url = $session.url
if (-not $url) { throw "No Checkout address came back" }
Write-Host "::add-mask::$url"
Note "session host: $(([Uri]$url).Host), path length $($url.Length)"

# 3. A stand-in for the app window, so the placement rule has something to sit inside (the real app is not run here).
$standin = Start-Process pwsh -ArgumentList "-NoProfile", "-File", (Join-Path $PSScriptRoot "standin-window.ps1") -PassThru
Start-Sleep -Seconds 4
$standin.Refresh(); $sh = $standin.MainWindowHandle
if ($sh -eq [IntPtr]::Zero) { throw "The stand-in window did not appear" }
$r = Rect $sh; Note "stand-in app window: $($r.L),$($r.T) $($r.R - $r.L)x$($r.B - $r.T)"
Shot "00-standin" $sh

# 4. The payment window over it.
$bar = 31   # the stand-in's title bar in pixels at 100%; the app passes its frame insets the same way
$parent = "$($r.L),$($r.T),$($r.R - $r.L),$($r.B - $r.T),$bar"
$p = StartHelper "--parent $parent"
Lines $p $url
$ready = ReadUntil $p "READY" 60
if (-not $ready) { throw "The window never said READY (exit code $(if ($p.HasExited) { $p.ExitCode } else { 'still running' }))" }
$h = [IntPtr][Int64]($ready.Split(" ")[1])
Start-Sleep -Seconds $LoadSeconds
Shot "01-over-app" $h
$wr = Rect $h
$inside = ($wr.L -ge $r.L) -and ($wr.R -le $r.R) -and ($wr.T -ge $r.T) -and ($wr.B -le $r.B)
Note "payment window inside the app window: $inside"

# 5. The app window moves and shrinks; the payment window follows (the app sends these lines every 400 ms).
[void][W]::SetWindowPos($sh, [IntPtr]::Zero, $r.L + 120, $r.T + 60, 1000, 760, 0x0010)
Start-Sleep -Milliseconds 500
$r2 = Rect $sh
$p.StandardInput.WriteLine("parent=$($r2.L),$($r2.T),$($r2.R - $r2.L),$($r2.B - $r2.T),$bar"); $p.StandardInput.Flush()
Start-Sleep -Seconds 3
Shot "02-after-move-resize" $h

# 6. A small app window: the payment window never goes under 420 tall or 380 wide.
[void][W]::SetWindowPos($sh, [IntPtr]::Zero, 300, 200, 640, 520, 0x0010)
Start-Sleep -Milliseconds 500
$r3 = Rect $sh
$p.StandardInput.WriteLine("parent=$($r3.L),$($r3.T),$($r3.R - $r3.L),$($r3.B - $r3.T),$bar"); $p.StandardInput.Flush()
Start-Sleep -Seconds 3
Shot "03-small-app-window" $h

# 7. Closing is never a failure: exit 0 and CLOSED.
[void][W]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)   # WM_CLOSE, what the title bar's X sends
$closed = ReadUntil $p "CLOSED" 20
[void]$p.WaitForExit(15000)
Note "closed by the title bar X: said '$closed', exit $($p.ExitCode)"
if ($p.ExitCode -ne 0 -or $closed -ne "CLOSED") { throw "Closing must say CLOSED and exit 0" }

# 8. Centered with no app behind it, and ended by the app going away (standard input closes).
$p = StartHelper ""; Lines $p $url
$ready = ReadUntil $p "READY" 60
$h2 = [IntPtr][Int64]($ready.Split(" ")[1])
Start-Sleep -Seconds 10
Shot "04-no-app-centered" $h2
$p.StandardInput.Close()
if (-not $p.WaitForExit(15000)) { throw "The window did not go away when the app's pipe closed" }
Note "app pipe closed: exit $($p.ExitCode)"

Stop-Process -Id $standin.Id -Force -ErrorAction SilentlyContinue
Note "done"
