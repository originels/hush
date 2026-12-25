# The mouse, the keyboard and pictures of the whole screen, for try.mjs.
param([string]$do, [string]$a, [string]$b, [string]$c, [string]$d, [string]$e)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -Namespace U -Name W -ReferencedAssemblies System.Drawing -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint f);
[DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref System.Drawing.Point p);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, System.Text.StringBuilder t, int n);
"@
[void][U.W]::SetProcessDPIAware()
switch ($do) {
  "screen" {
    $r = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $i = New-Object System.Drawing.Bitmap $r.Width, $r.Height
    $g = [System.Drawing.Graphics]::FromImage($i)
    $g.CopyFromScreen($r.Location, [System.Drawing.Point]::Empty, $r.Size)
    $i.Save($a)
    "$($r.Width)x$($r.Height)"
  }
  "place" {
    $h = (Get-Process -Id $a).MainWindowHandle
    [void][U.W]::SetWindowPos($h, [IntPtr]::Zero, [int]$b, [int]$c, [int]$d, [int]$e, 0x40)
    [void][U.W]::SetForegroundWindow($h)
  }
  "origin" {
    $p = New-Object System.Drawing.Point 0, 0
    [void][U.W]::ClientToScreen((Get-Process -Id $a).MainWindowHandle, [ref]$p)
    "$($p.X) $($p.Y)"
  }
  "white" {
    # how much of the middle of a picture is white, as a page of paper is: in hundredths
    $i = [System.Drawing.Bitmap]::FromFile($a); $n = 0; $all = 0
    for ($x = [int]($i.Width * .1); $x -lt $i.Width * .9; $x += 8) { for ($y = [int]($i.Height * .2); $y -lt $i.Height * .85; $y += 8) {
      # not $c: that one is a text, and would make a text of the colour
      $dot = $i.GetPixel($x, $y); $all++; if ($dot.R -gt 245 -and $dot.G -gt 245 -and $dot.B -gt 245) { $n++ }
    } }
    $i.Dispose(); [string][int](100 * $n / $all)
  }
  "move" {
    # in two steps: a window only feels a mouse that moves
    [void][U.W]::SetCursorPos([int]$a - 6, [int]$b + 3); Start-Sleep -Milliseconds 150
    [void][U.W]::SetCursorPos([int]$a, [int]$b)
  }
  "click" {
    [void][U.W]::SetCursorPos([int]$a - 6, [int]$b + 3); Start-Sleep -Milliseconds 150
    [void][U.W]::SetCursorPos([int]$a, [int]$b); Start-Sleep -Milliseconds 200
    [U.W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60
    [U.W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  }
  # typed key by key, a path can lose its colon on Windows 11
  "paste" { Set-Clipboard -Value $a; [System.Windows.Forms.SendKeys]::SendWait("^v") }
  "keys" { [System.Windows.Forms.SendKeys]::SendWait($a) }
  "front" { $t = New-Object System.Text.StringBuilder 256; [void][U.W]::GetWindowText([U.W]::GetForegroundWindow(), $t, 256); $t.ToString() }
}
