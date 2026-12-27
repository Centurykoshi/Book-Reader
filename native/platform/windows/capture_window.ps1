#requires -Version 5.1
[CmdletBinding()]
param(
 [Parameter(Mandatory)][Diagnostics.Process]$Process,
 [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference='Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Actual native Windows capture requires a Windows host.' }
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class LumaWindowCapture {
  [StructLayout(LayoutKind.Sequential)]
  public struct RECT { public int Left,Top,Right,Bottom; }
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint processId);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", SetLastError=true)] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
}
'@
$Process.Refresh()
if ($Process.HasExited -or $Process.MainWindowTitle -ne 'Luma Book Reader') { throw 'Expected a real launched Luma window.' }
$hwnd=$Process.MainWindowHandle
[uint32]$owner=0
[void][LumaWindowCapture]::GetWindowThreadProcessId($hwnd,[ref]$owner)
if ($hwnd -eq 0 -or $owner -ne $Process.Id -or ![LumaWindowCapture]::IsWindowVisible($hwnd)) { throw 'Not a visible owned Luma app window.' }
$rect=New-Object LumaWindowCapture+RECT
if (![LumaWindowCapture]::GetClientRect($hwnd,[ref]$rect)) { throw 'Cannot get window bounds.' }
$w=$rect.Right-$rect.Left; $h=$rect.Bottom-$rect.Top
if ($w -lt 300 -or $h -lt 250 -or $w -gt 8192 -or $h -gt 8192) { throw 'Invalid Luma client dimensions.' }
# Capture ONLY the owned window; never desktop pixels, browser, credentials, other processes.
$bmp=New-Object System.Drawing.Bitmap($w,$h,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
try {
 $g=[System.Drawing.Graphics]::FromImage($bmp)
 try {
  $dc=$g.GetHdc()
  try {
   # PW_CLIENTONLY | PW_RENDERFULLCONTENT
   if (![LumaWindowCapture]::PrintWindow($hwnd,$dc,3)) { throw 'Windows did not render the target window into our bitmap.' }
  } finally { $g.ReleaseHdc($dc) }
 } finally { $g.Dispose() }
 $unique=New-Object 'System.Collections.Generic.HashSet[int]'
 for ($y=4; $y -lt $h; $y+=8) {
  for ($x=4; $x -lt $w; $x+=8) { [void]$unique.Add($bmp.GetPixel($x,$y).ToArgb() -band 0xffffff) }
 }
 if ($unique.Count -lt 12) { throw 'Capture is blank or has insufficient visible UI; no screenshot published.' }
 $full=[IO.Path]::GetFullPath($Output)
 [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
 # GDI cannot guarantee valid alpha; encode a normal opaque PNG.
 $opaque=New-Object System.Drawing.Bitmap($w,$h,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
 try {
  for ($y=0;$y -lt $h;$y++) {
   for ($x=0;$x -lt $w;$x++) {
    $p=$bmp.GetPixel($x,$y); $opaque.SetPixel($x,$y,[Drawing.Color]::FromArgb($p.R,$p.G,$p.B))
   }
  }
  $opaque.Save($full,[Drawing.Imaging.ImageFormat]::Png)
 } finally { $opaque.Dispose() }
 Write-Output "Captured actual owned native Luma client window (${w}x${h}): $full"
} finally { $bmp.Dispose() }
