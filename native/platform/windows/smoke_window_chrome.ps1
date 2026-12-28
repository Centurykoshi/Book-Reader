#requires -Version 5.1
# Fresh exact synthetic guest, same packaged Windows binary. No user profile,
# desktop pixels, external HWND, or production/system preference modifications.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -ne 'true' -or $env:OS -ne 'Windows_NT'){throw 'Hosted Windows chrome proof only.'}
$raw='fa04cd2114ce18af17e7d8741ee9d32d6914cc6176abfb0052a2b20abf0decee'
$fixture=(Resolve-Path -LiteralPath $Fixture).Path
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
if((Get-Item -LiteralPath $fixture).Length -ne 49904 -or (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Unexpected exact authored fixture.'}
$base=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'com.centurykoshi/Luma Book Reader/luma-native-v1'
if(Test-Path -LiteralPath $base){throw 'Needs entirely fresh disposable guest. No existing library may be altered.'}
$out=[IO.Path]::GetDirectoryName($zip)
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-chrome-smoke-'+[guid]::NewGuid().ToString('N'))
$local=Join-Path $base "books/$raw.epub"
$manifest=Join-Path $base 'library-v1.json'
$preference=Join-Path $base 'appearance-v1.json'
$phase='chrome'
$trace="$local.paper-$phase.jsonl"
$process=$null
$proofSucceeded=$false

function GuestBook {
    $info=Get-Item -LiteralPath $manifest -ErrorAction Stop
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 65536){throw 'Unexpected exact fixture library metadata.'}
    $v=Get-Content -LiteralPath $manifest -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
    if($v.version -ne 2 -or @($v.scopes).Count -ne 1 -or $v.scopes[0].scope -cne 'guest' -or @($v.scopes[0].books).Count -ne 1){throw 'Not the disposable isolated guest.'}
    $b=$v.scopes[0].books[0]
    if($b.id -cne $raw -or $b.format -cne 'epub' -or $b.bytes -ne 49904 -or (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Wrong exact synthetic book.'}
    return $b
}
function SavedHash {
    try {
      $b=GuestBook
      if($b.PSObject.Properties.Name -cnotcontains 'position' -or $null -eq $b.position){return $null}
      $p=$b.position
      if($p.representation -cne 'epub' -or $p.cfi -isnot [string] -or !$p.cfi.StartsWith('epubcfi(') -or !$p.cfi.EndsWith(')') -or $p.cfi.Length -gt 4096){return $null}
      $h=[Security.Cryptography.SHA256]::Create()
      try{return ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($p.cfi)))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
    }catch{return $null}
}


function Events {
    if(!(Test-Path -LiteralPath $trace -PathType Leaf)){return}
    $i=Get-Item -LiteralPath $trace
    if(($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $i.Length -gt 65536){throw 'Unexpected exact synthetic trace.'}
    foreach($line in @(Get-Content -LiteralPath $trace -Encoding UTF8 -TotalCount 160)){
      try{
        $v=$line|ConvertFrom-Json -ErrorAction Stop
        switch -CaseSensitive ($v.stage){
          'ready' {if($v.style -cin @('classic','smooth')){$v}}
          'paint' {if($v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$v}}
          'control' {if($v.step -in (1..3) -and $v.action -cin @('dark','light','close') -and $v.hitTested -is [bool]){$v}}
        }
      }catch{}
    }
}
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaOwnedChrome {
 [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left,Top,Right,Bottom; }
 [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X,Y; }
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int command);
 [DllImport("user32.dll",EntryPoint="GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h,int index);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out RECT rect);
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out RECT rect);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h,ref POINT point);
 [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
 [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h,uint which,out uint value,uint size);
 [DllImport("dwmapi.dll",EntryPoint="DwmGetWindowAttribute")] public static extern int GetExtendedFrame(IntPtr h,uint which,out RECT value,uint size);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT point);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr window,uint flags);
 public static bool RegionOwned(IntPtr window,int x,int y,int w,int h) {
  if(w<1 || h<1 || w>8192 || h>160 || GetForegroundWindow()!=window) return false;
  for(int j=0;j<h;j++)for(int i=0;i<w;i++) {
    POINT p=new POINT{X=x+i,Y=y+j};
    if(GetAncestor(WindowFromPoint(p),2)!=window) return false;
  }
  return GetForegroundWindow()==window;
 }
 [DllImport("user32.dll")] public static extern IntPtr GetWindowDC(IntPtr h);
 [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h,IntPtr dc);
 [DllImport("gdi32.dll")] public static extern bool BitBlt(IntPtr dst,int x,int y,int w,int h,IntPtr src,int sx,int sy,uint rop);
}
'@
function Owned-Handle {
    $process.Refresh()
    if($process.HasExited -or $process.MainWindowTitle -cne 'Luma Book Reader'){throw 'Expected actual owned Luma window.'}
    $hwnd=$process.MainWindowHandle
    [uint32]$pidCheck=0
    [void][LumaOwnedChrome]::GetWindowThreadProcessId($hwnd,[ref]$pidCheck)
    if($hwnd -eq 0 -or $pidCheck -ne $process.Id -or ![LumaOwnedChrome]::IsWindowVisible($hwnd)){throw 'Not the owned visible native window.'}
    return $hwnd
}
function State {
    $hwnd=Owned-Handle
    $window=New-Object LumaOwnedChrome+RECT
    $client=New-Object LumaOwnedChrome+RECT
    if(![LumaOwnedChrome]::GetWindowRect($hwnd,[ref]$window) -or ![LumaOwnedChrome]::GetClientRect($hwnd,[ref]$client)){throw 'Cannot read actual native dimensions.'}
    [uint32]$caption=0;[uint32]$text=0
    $capHr=[LumaOwnedChrome]::DwmGetWindowAttribute($hwnd,35,[ref]$caption,4)
    $textHr=[LumaOwnedChrome]::DwmGetWindowAttribute($hwnd,36,[ref]$text,4)
    return [pscustomobject]@{
      maximized=[LumaOwnedChrome]::IsZoomed($hwnd)
      standardControls=(([LumaOwnedChrome]::GetWindowLongPtr($hwnd,-16).ToInt64() -band 0x00cf0000) -eq 0x00cf0000)
      windowWidth=$window.Right-$window.Left;windowHeight=$window.Bottom-$window.Top
      clientWidth=$client.Right-$client.Left;clientHeight=$client.Bottom-$client.Top
      captionSupported=($capHr -ge 0 -and $textHr -ge 0)
      captionGetHResult=$capHr;textGetHResult=$textHr
      captionColorRef=$caption;textColorRef=$text
    }
}
function Wait-State([uint32]$caption,[uint32]$text,[string]$theme) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $lastError=''
    $lastState=$null
    $lastTheme=$null
    do{
      Start-Sleep -Milliseconds 150
      try{
        $lastState=State
        $disk=Get-Content -LiteralPath $preference -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
        $lastTheme=$disk.theme
        if(!$lastState.standardControls){throw 'Standard system controls missing.'}
        if($lastTheme -ceq $theme){
          # WinSDK marks caption/text attributes [set], not [get]. Record
          # HRESULT/values honestly; actual pixel proof is the gate for colors.
          Write-Output ("Actual HWND/DWM state for "+$theme+": "+($lastState|ConvertTo-Json -Compress)) | Out-Host
          return $lastState
        }
      }catch{$lastError=$_.Exception.Message}
    }while($timer.Elapsed.TotalSeconds -lt 12)
    Write-Output ("Last observed DWM state: "+($lastState|ConvertTo-Json -Compress)+"; persisted theme="+$lastTheme+"; error="+$lastError)
    throw "Actual native standard window and persisted $theme theme not proved."
}
function Wait-Ready {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do{
      Start-Sleep -Milliseconds 150
      $events=@(Events)
      if(@($events|Where-Object {$_.stage -ceq 'ready'}).Count -eq 1 -and @($events|Where-Object {$_.stage -ceq 'paint'}).Count -gt 0){
        [void](GuestBook)
        Start-Sleep -Milliseconds 500
        return
      }
    }while($timer.Elapsed.TotalSeconds -lt 35)
    throw 'Missing actual authored reader paint.'
}
function Signal([int]$step,[string]$command){
    [void](GuestBook)
    if($step -notin (1..3) -or $command -cnotin @('dark','light','close')){throw 'Unexpected synthetic theme action.'}
    $target="$trace.$step.flag"
    $part="$target.part"
    $file=[IO.File]::Open($part,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$b=[Text.Encoding]::ASCII.GetBytes($command);$file.Write($b,0,$b.Length);$file.Flush($true)}finally{$file.Dispose()}
    [IO.File]::Move($part,$target)
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do{
      Start-Sleep -Milliseconds 100
      $c=@(Events|Where-Object {$_.stage -ceq 'control' -and $_.step -eq $step -and $_.action -ceq $command})
      if($c.Count -eq 1){
        if(!$c[0].hitTested){throw "Actual $command UI control hit test failed."}
        return
      }
    }while($timer.Elapsed.TotalSeconds -lt 10)
    throw "No actual $command widget proof."
}
function Caption-Bounds {
    $hwnd=Owned-Handle
    $outer=New-Object LumaOwnedChrome+RECT
    $ext=New-Object LumaOwnedChrome+RECT
    $point=New-Object LumaOwnedChrome+POINT
    if(![LumaOwnedChrome]::GetWindowRect($hwnd,[ref]$outer) -or
        ![LumaOwnedChrome]::ClientToScreen($hwnd,[ref]$point) -or
        [LumaOwnedChrome]::GetExtendedFrame($hwnd,9,[ref]$ext,16) -lt 0){throw 'Could not locate actual owned DWM caption bounds.'}
    $w=$outer.Right-$outer.Left;$h=$outer.Bottom-$outer.Top
    $cx=$ext.Left-$outer.Left;$cy=$ext.Top-$outer.Top
    $cw=$ext.Right-$ext.Left;$ch=$point.Y-$ext.Top
    if($w -lt 300 -or $h -lt 250 -or $w -gt 8192 -or $h -gt 8192 -or
       $cx -lt 0 -or $cy -lt 0 -or $cw -lt 250 -or $ch -lt 12 -or $ch -gt 160 -or
       $cx+$cw -gt $w -or $cy+$ch -gt $h){throw 'Invalid actual owned non-client bounds.'}
    return [pscustomobject]@{hwnd=$hwnd;w=$w;h=$h;x=$cx;y=$cy;cw=$cw;ch=$ch;screenX=$ext.Left;screenY=$ext.Top}
}
function Measure-Caption($bitmap,[int]$x,[int]$y,[int]$w,[int]$h,[uint32]$expectedRgb,[uint32]$textRgb) {
    $background=0;$samples=0;$glyph=0
    # Use central caption band, away from icon/title and caption buttons.
    for($j=4;$j -lt ($h-4);$j+=2){
      for($i=[int]($w*.30);$i -lt ($w*.65);$i+=4){
        $samples++
        if(($bitmap.GetPixel($x+$i,$y+$j).ToArgb() -band 0xffffff) -eq $expectedRgb){$background++}
      }
    }
    # Native title text should occupy the left caption text area, excluding
    # the leading icon and system caption buttons. Anti-aliasing is allowed.
    $right=[Math]::Min(260,[int]($w*.29))
    for($j=5;$j -lt ($h-5);$j++){
      for($i=40;$i -lt $right;$i++){
        $v=$bitmap.GetPixel($x+$i,$y+$j)
        if($textRgb -eq 0 -and $v.R -lt 70 -and $v.G -lt 70 -and $v.B -lt 70){$glyph++}
        if($textRgb -eq 0xffffff -and $v.R -gt 185 -and $v.G -gt 185 -and $v.B -gt 185){$glyph++}
      }
    }
    return [pscustomobject]@{
      exactCaptionSamples=$background;captionSamples=$samples;readableGlyphSamples=$glyph;
      matches=($samples -gt 0 -and $background -ge 20 -and $background/$samples -ge .55 -and $glyph -ge 12)
    }
}
function Save-Opaque($bmp,[string]$full) {
    $opaque=New-Object System.Drawing.Bitmap($bmp.Width,$bmp.Height,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    try{
      for($y=0;$y -lt $bmp.Height;$y++){for($x=0;$x -lt $bmp.Width;$x++){
        $color=$bmp.GetPixel($x,$y)
        $opaque.SetPixel($x,$y,[System.Drawing.Color]::FromArgb($color.R,$color.G,$color.B))
      }}
      $opaque.Save($full,[System.Drawing.Imaging.ImageFormat]::Png)
    }finally{$opaque.Dispose()}
}
function Capture-FullWindow([string]$name,[uint32]$expectedRgb,[uint32]$textRgb,[bool]$diagnostic=$false) {
    # Owned full-window PrintWindow, no PW_CLIENTONLY. No desktop capture.
    $b=Caption-Bounds
    $bmp=New-Object System.Drawing.Bitmap($b.w,$b.h,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try{
      $g=[System.Drawing.Graphics]::FromImage($bmp)
      try{
        $dc=$g.GetHdc()
        try{if(![LumaOwnedChrome]::PrintWindow($b.hwnd,$dc,2)){throw 'No genuine full-window capture.'}}finally{$g.ReleaseHdc($dc)}
      }finally{$g.Dispose()}
      $m=Measure-Caption $bmp $b.x $b.y $b.cw $b.ch $expectedRgb $textRgb
      if($m.matches -or $diagnostic){Save-Opaque $bmp (Join-Path $out $name)}
      return [pscustomobject]@{captureKind='ownedFullWindowPrintWindow';captured=($m.matches -or $diagnostic);matches=$m.matches;width=$bmp.Width;height=$bmp.Height;captionHeight=$b.ch;exactCaptionSamples=$m.exactCaptionSamples;captionSamples=$m.captionSamples;readableGlyphSamples=$m.readableGlyphSamples}
    }finally{$bmp.Dispose()}
}
function Capture-OwnedCaption([string]$name,[uint32]$expectedRgb,[uint32]$textRgb,[bool]$diagnostic=$false) {
    # Fallback: strictly this owned window DC's actual non-client rectangle.
    # Never capture arbitrary desktop content; the exact HWND must be foreground
    # and visible at multiple actual caption sample points before/after copy.
    $b=Caption-Bounds
    function Confirm-VisibleCaption {
      if([LumaOwnedChrome]::GetForegroundWindow() -ne $b.hwnd -or (Owned-Handle) -ne $b.hwnd){throw 'Own caption is not foreground.'}
      foreach($fx in @(.25,.5,.75)){
        foreach($fy in @(.35,.65)){
          $pt=New-Object LumaOwnedChrome+POINT
          $pt.X=$b.screenX+[int]($b.cw*$fx)
          $pt.Y=$b.screenY+[int]($b.ch*$fy)
          $hit=[LumaOwnedChrome]::GetAncestor([LumaOwnedChrome]::WindowFromPoint($pt),2)
          if($hit -ne $b.hwnd){throw 'Owned caption is not entirely exposed at proof checks.'}
        }
      }
    }
    Confirm-VisibleCaption
    $bmp=New-Object System.Drawing.Bitmap($b.cw,$b.ch,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try{
      $src=[LumaOwnedChrome]::GetWindowDC($b.hwnd)
      if($src -eq 0){throw 'Owned window DC unavailable.'}
      try{
        $g=[System.Drawing.Graphics]::FromImage($bmp)
        try{
          $dc=$g.GetHdc()
          try{if(![LumaOwnedChrome]::BitBlt($dc,0,0,$b.cw,$b.ch,$src,$b.x,$b.y,0x00cc0020)){throw 'Owned caption DC copy failed.'}}finally{$g.ReleaseHdc($dc)}
        }finally{$g.Dispose()}
      }finally{[void][LumaOwnedChrome]::ReleaseDC($b.hwnd,$src)}
      Confirm-VisibleCaption
      $m=Measure-Caption $bmp 0 0 $bmp.Width $bmp.Height $expectedRgb $textRgb
      if($m.matches -or $diagnostic){Save-Opaque $bmp (Join-Path $out $name)}
      return [pscustomobject]@{captureKind='foregroundOwnedCaptionWindowDC';captured=($m.matches -or $diagnostic);matches=$m.matches;width=$bmp.Width;height=$bmp.Height;captionHeight=$b.ch;exactCaptionSamples=$m.exactCaptionSamples;captionSamples=$m.captionSamples;readableGlyphSamples=$m.readableGlyphSamples}
    }finally{$bmp.Dispose()}
}
function Capture-VisibleOwnedCaption([string]$name,[uint32]$expectedRgb,[uint32]$textRgb,[bool]$diagnostic=$false) {
    # Last fallback only: actual exposed caption rectangle of the exact owned
    # foreground window, not desktop or arbitrary window capture. Extended DWM
    # frame and client origin bound the caption; virtual screen bounds and
    # root-window hit probes validate the region before and after the copy.
    $b=Caption-Bounds
    # Exclude the two-pixel outer resize border; still only the real caption.
    $b.screenX+=2;$b.screenY+=2;$b.cw-=4;$b.ch-=4
    if([LumaOwnedChrome]::GetForegroundWindow() -ne $b.hwnd){
      [void][LumaOwnedChrome]::SetForegroundWindow($b.hwnd)
      Start-Sleep -Milliseconds 200
    }
    function Confirm-Region {
      if([LumaOwnedChrome]::GetForegroundWindow() -ne $b.hwnd -or (Owned-Handle) -ne $b.hwnd){throw 'Exact owned caption is not foreground.'}
      $vx=[LumaOwnedChrome]::GetSystemMetrics(76);$vy=[LumaOwnedChrome]::GetSystemMetrics(77)
      $vw=[LumaOwnedChrome]::GetSystemMetrics(78);$vh=[LumaOwnedChrome]::GetSystemMetrics(79)
      if($b.screenX -lt $vx -or $b.screenY -lt $vy -or $b.screenX+$b.cw -gt $vx+$vw -or $b.screenY+$b.ch -gt $vy+$vh){throw 'Owned caption rectangle outside visible screen bounds.'}
      # Validate the entire small owned capture rectangle in native code,
      # pixel-by-pixel; refuse if any point belongs to another window.
      if(![LumaOwnedChrome]::RegionOwned($b.hwnd,$b.screenX,$b.screenY,$b.cw,$b.ch)){throw 'Owned caption region contains a non-owned or obscured point.'}
    }
    Confirm-Region
    $bmp=New-Object System.Drawing.Bitmap($b.cw,$b.ch,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    try{
      $g=[System.Drawing.Graphics]::FromImage($bmp)
      try{$g.CopyFromScreen($b.screenX,$b.screenY,0,0,$bmp.Size,[System.Drawing.CopyPixelOperation]::SourceCopy)}finally{$g.Dispose()}
      Confirm-Region
      $m=Measure-Caption $bmp 0 0 $bmp.Width $bmp.Height $expectedRgb $textRgb
      if($m.matches -or $diagnostic){Save-Opaque $bmp (Join-Path $out $name)}
      return [pscustomobject]@{captureKind='visibleForegroundOwnedCaptionOnly';captured=($m.matches -or $diagnostic);matches=$m.matches;width=$bmp.Width;height=$bmp.Height;captionHeight=$b.ch;exactCaptionSamples=$m.exactCaptionSamples;captionSamples=$m.captionSamples;readableGlyphSamples=$m.readableGlyphSamples}
    }finally{$bmp.Dispose()}
}
function Require-Caption([string]$name,[uint32]$rgb,[uint32]$textRgb) {
    $last=$null
    for($attempt=0;$attempt -lt 4;$attempt++){
      foreach($method in @('Capture-FullWindow','Capture-OwnedCaption','Capture-VisibleOwnedCaption')){
        try{
          $last=& $method $name $rgb $textRgb
          Write-Output ("Observed actual caption pixels: "+($last|ConvertTo-Json -Compress))|Out-Host
          if($last.matches){return $last}
        }catch{Write-Warning $_.Exception.Message}
      }
      Start-Sleep -Milliseconds 400
    }
    throw "No genuine owned native caption with expected background and readable title glyphs: $name"
}
function Open-App {
    $oldGate=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_PAPER_SMOKE','Process')
    $oldPhase=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_PAPER_PHASE','Process')
    try{
      $env:LUMA_NATIVE_PAPER_SMOKE=$raw
      $env:LUMA_NATIVE_PAPER_PHASE=$phase
      return Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList @('"'+$fixture+'"') -PassThru
    }finally{
      [Environment]::SetEnvironmentVariable('LUMA_NATIVE_PAPER_SMOKE',$oldGate,'Process')
      [Environment]::SetEnvironmentVariable('LUMA_NATIVE_PAPER_PHASE',$oldPhase,'Process')
    }
}
function Close-App {
    if($null -ne $process -and !$process.HasExited){
      [void]$process.CloseMainWindow()
      if(!$process.WaitForExit(6000)){$process.Kill($true);[void]$process.WaitForExit(4000)}
    }
}
try{
    Expand-Archive -LiteralPath $zip -DestinationPath $root
    $app=Join-Path $root 'luma_book_reader_native.exe'
    $vi=(Get-Item -LiteralPath $app).VersionInfo
    if($vi.CompanyName -cne 'com.centurykoshi' -or $vi.ProductName -cne 'Luma Book Reader'){throw 'Unexpected exact native binary.'}
    [void][IO.Directory]::CreateDirectory($base)
    # Seed only this fresh guest's actual supported appearance preference.
    # Custom paper #c8d0dc -> actual shared header/footer #ccd4df, black text.
    $custom=[ordered]@{theme='custom';background=[long]4291350748;foreground=[long]4280297767;pdfMode='automatic'}
    [IO.File]::WriteAllText($preference,($custom|ConvertTo-Json -Compress))
    $process=Open-App
    Wait-Ready
    $initial=Wait-State 0xdfd4cc 0 'custom'
    if(!$initial.maximized){throw 'Actual first launch did not maximize.'}
    $customCapture=Require-Caption 'Luma-Windows-Caption-Actual-Custom.png' 0xccd4df 0
    $hwnd=Owned-Handle
    [void][LumaOwnedChrome]::ShowWindow($hwnd,9)
    Start-Sleep -Milliseconds 400
    $restored=State
    if($restored.maximized -or !$restored.standardControls){throw 'Actual native Restore did not preserve the standard frame.'}
    $hwnd=Owned-Handle
    [void][LumaOwnedChrome]::ShowWindow($hwnd,3)
    Start-Sleep -Milliseconds 500
    $maxAgain=State
    if(!$maxAgain.maximized -or !$maxAgain.standardControls){throw 'Actual native maximize after restore failed.'}
    Signal 1 'dark'
    $dark=Wait-State 0x312a20 0xffffff 'dark'
    $darkCapture=Require-Caption 'Luma-Windows-Caption-Actual-Dark.png' 0x202a31 0xffffff
    Signal 2 'light'
    $light=Wait-State 0xf6faf8 0 'light'
    Signal 3 'close'
    $lightCapture=Require-Caption 'Luma-Windows-Caption-Actual-Light.png' 0xf8faf6 0
    Close-App
    $phase='chrome-reopen';$trace="$local.paper-$phase.jsonl"
    $process=Open-App
    Wait-Ready
    $reopened=Wait-State 0xf6faf8 0 'light'
    if(!$reopened.maximized){throw 'Actual reopened app did not maximize.'}
    $reopenCapture=Require-Caption 'Luma-Windows-Caption-Actual-Reopened.png' 0xf8faf6 0
    $summary=[ordered]@{
      sourceId=$raw;initialMaximized=$true;restoreWorked=$true;remaximizeWorked=$true;
      standardNativeControls=$true;customSavedPaletteApplied=$true;
      liveDarkAndLightActualUi=$true;reopenedSavedLightPalette=$true;
      actualVisibleCaptionPalette=$true;
      actualDwmCaptionAndTextReadback=($initial.captionSupported -and $dark.captionSupported -and $light.captionSupported -and $reopened.captionSupported -and $initial.captionColorRef -eq 0xdfd4cc -and $initial.textColorRef -eq 0 -and $dark.captionColorRef -eq 0x312a20 -and $dark.textColorRef -eq 0xffffff -and $light.captionColorRef -eq 0xf6faf8 -and $light.textColorRef -eq 0 -and $reopened.captionColorRef -eq 0xf6faf8 -and $reopened.textColorRef -eq 0);
      initial=$initial;restored=$restored;maxAgain=$maxAgain;
      dark=$dark;light=$light;reopened=$reopened;
      customCapture=$customCapture;darkCapture=$darkCapture;lightCapture=$lightCapture;reopenCapture=$reopenCapture;
      manualUserHardwareVerified=$false
    }
    $summary|ConvertTo-Json -Depth 6 -Compress|Write-Output
    $summary|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Caption-Actual-Proof.json') -Encoding UTF8
    $proofSucceeded=$true
}finally{
    if(!$proofSucceeded){
      try{
        $observed=State
        $saved=Get-Content -LiteralPath $preference -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
        [ordered]@{state=$observed;persistedTheme=$saved.theme;stages=@(Events|ForEach-Object {$_.stage})}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Caption-Failure-State.json') -Encoding UTF8
        foreach($capture in @('Capture-FullWindow','Capture-OwnedCaption','Capture-VisibleOwnedCaption')){
          try{[void](& $capture 'Luma-Windows-Caption-Failure.png' 0xccd4df 0 $true);break}catch{}
        }
      }catch{Write-Warning 'No genuine owned failure diagnostic available.'}
    }
    try{Write-Output ('Chrome proof stages: '+(@(Events|ForEach-Object {$_.stage}) -join ','))}catch{}
    try{Close-App}catch{}
    if(Test-Path -LiteralPath $root){try{Remove-Item -LiteralPath $root -Recurse -Force}catch{Write-Warning 'Owned extracted fixture remains locked; runner will discard it.'}}
}
