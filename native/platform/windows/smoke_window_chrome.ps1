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
      captionColorRef=$caption;textColorRef=$text
    }
}
function Wait-State([uint32]$caption,[uint32]$text,[string]$theme) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do{
      Start-Sleep -Milliseconds 150
      try{
        $s=State
        if(!$s.standardControls){throw 'Standard system controls missing.'}
        if(!$s.captionSupported){throw 'DWM caption readback unavailable on hosted OS.'}
        if($s.captionColorRef -eq $caption -and $s.textColorRef -eq $text){
          $disk=Get-Content -LiteralPath $preference -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
          if($disk.theme -ceq $theme){return $s}
        }
      }catch{}
    }while($timer.Elapsed.TotalSeconds -lt 12)
    throw "Actual native DWM caption/text and persisted $theme theme not proved."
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
function Capture-FullWindow([string]$name,[uint32]$expectedRgb) {
    # PW_RENDERFULLCONTENT only, no PW_CLIENTONLY: this tries to capture the real
    # non-client titlebar. Reject blank/absent caption rather than fake pixels.
    $hwnd=Owned-Handle
    $rect=New-Object LumaOwnedChrome+RECT
    $point=New-Object LumaOwnedChrome+POINT
    if(![LumaOwnedChrome]::GetWindowRect($hwnd,[ref]$rect) -or ![LumaOwnedChrome]::ClientToScreen($hwnd,[ref]$point)){throw 'Could not locate owned full window.'}
    $w=$rect.Right-$rect.Left;$h=$rect.Bottom-$rect.Top
    $captionHeight=$point.Y-$rect.Top
    if($w -lt 300 -or $h -lt 250 -or $w -gt 8192 -or $h -gt 8192 -or $captionHeight -lt 12 -or $captionHeight -gt 160){throw 'Invalid owned caption/full bounds.'}
    $bmp=New-Object System.Drawing.Bitmap($w,$h,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try{
      $g=[System.Drawing.Graphics]::FromImage($bmp)
      try{
        $dc=$g.GetHdc()
        try{if(![LumaOwnedChrome]::PrintWindow($hwnd,$dc,2)){throw 'No genuine full-window capture.'}}finally{$g.ReleaseHdc($dc)}
      }finally{$g.Dispose()}
      $matches=0;$samples=0
      for($y=3;$y -lt ($captionHeight-3);$y+=2){
        for($x=[int]($w*.25);$x -lt ($w*.65);$x+=4){
          $samples++
          $c=$bmp.GetPixel($x,$y).ToArgb() -band 0xffffff
          if($c -eq $expectedRgb){$matches++}
        }
      }
      if($samples -eq 0 -or $matches -lt 20){throw 'PrintWindow did not visibly capture the expected native titlebar color.'}
      $full=Join-Path $out $name
      $opaque=New-Object System.Drawing.Bitmap($w,$h,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
      try{
        for($y=0;$y -lt $h;$y++){for($x=0;$x -lt $w;$x++){
          $color=$bmp.GetPixel($x,$y)
          $opaque.SetPixel($x,$y,[System.Drawing.Color]::FromArgb($color.R,$color.G,$color.B))
        }}
        $opaque.Save($full,[System.Drawing.Imaging.ImageFormat]::Png)
      }finally{$opaque.Dispose()}
      return [pscustomobject]@{captured=$true;width=$w;height=$h;captionHeight=$captionHeight;exactCaptionSamples=$matches}
    }finally{$bmp.Dispose()}
}
function Try-Capture([string]$name,[uint32]$rgb){
    try{return Capture-FullWindow $name $rgb}
    catch{Write-Warning $_.Exception.Message;return [pscustomobject]@{captured=$false}}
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
    $customCapture=Try-Capture 'Luma-Windows-Caption-Actual-Custom.png' 0xccd4df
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
    $darkCapture=Try-Capture 'Luma-Windows-Caption-Actual-Dark.png' 0x202a31
    Signal 2 'light'
    $light=Wait-State 0xf6faf8 0 'light'
    Signal 3 'close'
    $lightCapture=Try-Capture 'Luma-Windows-Caption-Actual-Light.png' 0xf8faf6
    Close-App
    $phase='chrome-reopen';$trace="$local.paper-$phase.jsonl"
    $process=Open-App
    Wait-Ready
    $reopened=Wait-State 0xf6faf8 0 'light'
    if(!$reopened.maximized){throw 'Actual reopened app did not maximize.'}
    $summary=[ordered]@{
      sourceId=$raw;initialMaximized=$true;restoreWorked=$true;remaximizeWorked=$true;
      standardNativeControls=$true;customSavedPaletteApplied=$true;
      liveDarkAndLightActualUi=$true;reopenedSavedLightPalette=$true;
      actualDwmCaptionAndTextReadback=$true;initial=$initial;restored=$restored;maxAgain=$maxAgain;
      dark=$dark;light=$light;reopened=$reopened;
      customCapture=$customCapture;darkCapture=$darkCapture;lightCapture=$lightCapture;
      manualUserHardwareVerified=$false
    }
    $summary|ConvertTo-Json -Depth 6 -Compress|Write-Output
    $summary|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Caption-Actual-Proof.json') -Encoding UTF8
}finally{
    try{Write-Output ('Chrome proof stages: '+(@(Events|ForEach-Object {$_.stage}) -join ','))}catch{}
    try{Close-App}catch{}
    if(Test-Path -LiteralPath $root){try{Remove-Item -LiteralPath $root -Recurse -Force}catch{Write-Warning 'Owned extracted fixture remains locked; runner will discard it.'}}
}
