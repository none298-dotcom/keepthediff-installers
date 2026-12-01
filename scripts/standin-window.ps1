# A plain window in the app window's place, so the payment window's placement can be seen inside something. NOT the app.
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System.Runtime.InteropServices;
public static class D { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
"@
[void][D]::SetProcessDPIAware()
$f = New-Object System.Windows.Forms.Form
$f.Text = "Keep the Diff (stand-in window for placement)"
$f.StartPosition = "Manual"; $f.Location = New-Object System.Drawing.Point 120, 60; $f.Size = New-Object System.Drawing.Size 1200, 860
$f.BackColor = [System.Drawing.Color]::FromArgb(236, 242, 236)
$l = New-Object System.Windows.Forms.Label; $l.Text = "Stand-in for the app window"; $l.AutoSize = $true; $l.Font = New-Object System.Drawing.Font("Segoe UI", 20); $l.Location = New-Object System.Drawing.Point 30, 30
$f.Controls.Add($l)
$t = New-Object System.Windows.Forms.Timer; $t.Interval = 180000; $t.Add_Tick({ $f.Close() }); $t.Start()
[System.Windows.Forms.Application]::Run($f)
