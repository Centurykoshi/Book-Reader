#requires -Version 5.1
# Actual Windows guest only. Owned HWND OS arrows, guarded hit-tested fallback.
# Separate timing and capture turns; no screenshots during timing pair.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -ne 'true' -or $env:OS -ne 'Windows_NT'){throw 'Hosted Windows paper proof only.'}
$raw='fa04cd2114ce18af17e7d8741ee9d32d6914cc6176abfb0052a2b20abf0decee'
$fixture=(Resolve-Path -LiteralPath $Fixture).Path
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
if((Get-Item -LiteralPath $fixture).Length -ne 49904 -or (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Unexpected exact paper fixture.'}
$base=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'com.centurykoshi/Luma Book Reader/luma-native-v1'
if(Test-Path -LiteralPath $base){throw 'Needs a fresh disposable hosted guest. No existing library may be altered.'}
$out=[IO.Path]::GetDirectoryName($zip)
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-paper-smoke-'+[guid]::NewGuid().ToString('N'))
$local=Join-Path $base "books/$raw.epub"
$manifest=Join-Path $base 'library-v1.json'
$preference=Join-Path $base 'paper-turn-style-v1.json'
$phase='first'
$trace="$local.paper-$phase.jsonl"
$process=$null
$clientAnimationBefore=$null
$clientAnimationChanged=$false
$proofSucceeded=$false

# Windows accessibility setting diagnostics in this disposable hosted desktop only.
# The production app still respects OS and CSS reduced-motion unchanged.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaDisposableRunnerMotion {
 [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)]
 static extern bool Get(uint action,uint uiParam,out int value,uint flags);
 [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)]
 static extern bool Set(uint action,uint uiParam,IntPtr value,uint flags);
 public static bool Read(uint action) {
  int value;
  if(!Get(action,0,out value,0)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
  return value!=0;
 }
 public static void SetClientAnimation(bool enabled) {
  // Only transient current-session client area animation, no profile write.
  // Broadcast WM_SETTINGCHANGE so the fresh app will observe the real setting.
  if(!Set(0x1043,0,new IntPtr(enabled?1:0),2))
    throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
 }
}
'@
function Read-Motion {
  return [ordered]@{
    clientAreaAnimation=[LumaDisposableRunnerMotion]::Read(0x1042)
    uiEffects=[LumaDisposableRunnerMotion]::Read(0x103e)
  }
}
function Write-MotionReceipt([object]$before,[object]$after,[bool]$changed){
  [ordered]@{before=$before;effective=$after;changedTemporaryHostedClientAnimation=$changed;productionOverride=$false} |
    ConvertTo-Json -Depth 4 |
    Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Smooth-Host-Motion.json') -Encoding UTF8
}
function Events {
    if(!(Test-Path -LiteralPath $trace -PathType Leaf)){return}
    $info=Get-Item -LiteralPath $trace
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 65536){throw 'Unexpected synthetic paper trace.'}
    foreach($line in @(Get-Content -LiteralPath $trace -Encoding UTF8 -TotalCount 160)){
      if([string]::IsNullOrWhiteSpace($line) -or $line.Length -gt 512){continue}
      try{
        $v=$line|ConvertFrom-Json -ErrorAction Stop
        $keys=@($v.PSObject.Properties.Name)
        switch -CaseSensitive ($v.stage){
          'ready' {if($keys.Count -eq 2 -and $v.style -cin @('classic','smooth')){$v}}
          'position' {if($keys.Count -eq 3 -and $v.moved -is [bool] -and $v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$v}}
          'paint' {if($keys.Count -eq 2 -and $v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$v}}
          'control' {if($keys.Count -eq 5 -and $v.step -in (1..7) -and $v.action -cin @('right','left','smooth','classic') -and $v.hitTested -is [bool] -and $v.style -cin @('classic','smooth')){$v}}
          'os-ack' {if($keys.Count -eq 3 -and $v.step -in (1..7) -and $v.action -cin @('left','right')){$v}}
          'animation-start' {if($keys.Count -eq 3 -and $v.engine -cin @('stpageflip','luma-lite-paper') -and $v.startedAtMs -gt 0){$v}}
          'animation-end' {if($keys.Count -eq 8 -and $v.engine -cin @('stpageflip','luma-lite-paper') -and $v.completedAnimation -is [bool] -and $v.elapsedMs -ge 0 -and $v.elapsedMs -le 10000 -and $v.movingFrames -ge 0 -and $v.movingFrames -le 1000 -and $v.medianGapMs -ge 0 -and $v.p95GapMs -ge 0 -and $v.maxGapMs -ge 0){$v}}
        }
      }catch{}
    }
}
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

function Current-Style {
    try {
      $v=Get-Content -LiteralPath $preference -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
      if(@($v.PSObject.Properties.Name).Count -eq 2 -and $v.version -eq 1 -and $v.paperTurnStyle -cin @('classic','smooth')){return $v.paperTurnStyle}
    }catch{}
    return $null
}
function Assert-Running {
    $process.Refresh()
    if($process.HasExited -or !$process.Responding){throw 'Actual app stopped before paper proof.'}
}
function Wait-Initial([string]$style) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do{
      Start-Sleep -Milliseconds 100
      Assert-Running
      $all=@(Events)
      if(@($all|Where-Object {$_.stage -ceq 'ready' -and $_.style -ceq $style}).Count -eq 0){continue}
      foreach($paint in @($all|Where-Object {$_.stage -ceq 'paint'})){
        if(@($all|Where-Object {$_.stage -ceq 'position' -and !$_.moved -and $_.cfiSha256 -ceq $paint.cfiSha256}).Count -gt 0){return $paint.cfiSha256}
      }
    }while($timer.Elapsed.TotalSeconds -lt 35)
    throw "Missing actual initial paint with $style."
}
function Wait-StableInitial([string]$style) {
    $hash=Wait-Initial $style
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $stable=[Diagnostics.Stopwatch]::StartNew()
    do{
      Start-Sleep -Milliseconds 100
      Assert-Running
      $all=@(Events)
      $latest=@($all|Where-Object {$_.stage -ceq 'paint'})
      $positions=@($all|Where-Object {$_.stage -ceq 'position'})
      if($latest.Count -eq 0 -or $positions.Count -eq 0){$stable.Restart();continue}
      $actual=$latest[-1].cfiSha256
      if($positions[-1].cfiSha256 -cne $actual){$stable.Restart();continue}
      if($actual -cne $hash){$hash=$actual;$stable.Restart();continue}
      if($stable.Elapsed.TotalMilliseconds -ge 1200){return $hash}
    }while($timer.Elapsed.TotalSeconds -lt 10)
    throw 'Actual initial painted CFI did not settle for 1.2 seconds.'
}
function Signal([int]$step,[string]$action) {
    [void](GuestBook)
    if($step -notin (1..7) -or $action -cnotin @('right','left','smooth','classic','os-right','os-left')){throw 'Unexpected exact fixture action.'}
    $signal="$trace.$step.flag"
    $part="$signal.part"
    $file=[IO.File]::Open($part,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$b=[Text.Encoding]::ASCII.GetBytes($action);$file.Write($b,0,$b.Length);$file.Flush($true)}finally{$file.Dispose()}
    [IO.File]::Move($part,$signal)
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaOwnedArrowInput {
  [StructLayout(LayoutKind.Sequential)] public struct MOUSEINPUT {
    public int dx,dy; public uint data,flags,time; public UIntPtr extra;
  }
  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT {
    public ushort vk,scan; public uint flags,time; public UIntPtr extra;
  }
  [StructLayout(LayoutKind.Explicit)] public struct INPUTUNION {
    [FieldOffset(0)] public KEYBDINPUT key;
    [FieldOffset(0)] public MOUSEINPUT mouse;
  }
  [StructLayout(LayoutKind.Sequential)] public struct INPUT {
    public uint type; public INPUTUNION data;
  }
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
  [DllImport("user32.dll",SetLastError=true)] static extern uint SendInput(uint n, INPUT[] input,int size);
  static bool Owned(IntPtr hwnd,uint pid) {
    uint owner; return hwnd!=IntPtr.Zero && GetWindowThreadProcessId(hwnd,out owner)!=0 &&
      owner==pid && GetForegroundWindow()==hwnd;
  }
  static INPUT Key(bool right,bool up) {
    INPUT v=new INPUT(); v.type=1; v.data.key.vk=(ushort)(right?0x27:0x25);
    v.data.key.flags=(uint)(up?3:1); return v;
  }
  public static int Turn(IntPtr hwnd,uint pid,bool right) {
    if(!Owned(hwnd,pid)) return -1;
    var result=(int)SendInput(2,new[]{Key(right,false),Key(right,true)},Marshal.SizeOf(typeof(INPUT)));
    // Never inject a release into a different foreground window.
    if(result==1 && Owned(hwnd,pid)) SendInput(1,new[]{Key(right,true)},Marshal.SizeOf(typeof(INPUT)));
    return result;
  }
}
'@
function Submit-OwnedArrow([bool]$right) {
    $process.Refresh()
    if($process.HasExited -or $process.MainWindowTitle -cne 'Luma Book Reader' -or $process.MainWindowHandle -eq 0){return -1}
    $hwnd=$process.MainWindowHandle
    if([LumaOwnedArrowInput]::GetForegroundWindow() -ne $hwnd){
      [void][LumaOwnedArrowInput]::SetForegroundWindow($hwnd)
      Start-Sleep -Milliseconds 200
    }
    return [LumaOwnedArrowInput]::Turn($hwnd,[uint32]$process.Id,$right)
}

# Precompile before timing. Capture the owned client only and measure the actual
# PrintWindow call, not PNG encoding. Midframes are separate unmeasured turns.
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaOwnedPaperFrame {
 [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left,Top,Right,Bottom; }
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out RECT r);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
}
'@
function Capture-OwnedPaperFrame([Diagnostics.Process]$target,[string]$path) {
    $target.Refresh()
    if($target.HasExited -or $target.MainWindowTitle -cne 'Luma Book Reader'){throw 'Missing exact owned Luma client.'}
    $hwnd=$target.MainWindowHandle
    [uint32]$owner=0
    [void][LumaOwnedPaperFrame]::GetWindowThreadProcessId($hwnd,[ref]$owner)
    if($hwnd -eq 0 -or $owner -ne $target.Id -or ![LumaOwnedPaperFrame]::IsWindowVisible($hwnd)){throw 'Not the owned visible Luma client.'}
    $r=New-Object LumaOwnedPaperFrame+RECT
    if(![LumaOwnedPaperFrame]::GetClientRect($hwnd,[ref]$r)){throw 'No client bounds.'}
    $w=$r.Right-$r.Left
    $h=$r.Bottom-$r.Top
    if($w -lt 300 -or $h -lt 250 -or $w -gt 8192 -or $h -gt 8192){throw 'Invalid client size.'}
    # Use the same PowerShell GDI path as the proven capture_window.ps1,
    # with C# limited to P/Invoke declarations. Timestamp PrintWindow only.
    $bmp=New-Object System.Drawing.Bitmap($w,$h,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try{
      $g=[System.Drawing.Graphics]::FromImage($bmp)
      try{
        $dc=$g.GetHdc()
        try{
          $start=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
          if(![LumaOwnedPaperFrame]::PrintWindow($hwnd,$dc,3)){throw 'No owned client frame.'}
          $end=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        }finally{$g.ReleaseHdc($dc)}
      }finally{$g.Dispose()}
      $colors=New-Object 'System.Collections.Generic.HashSet[int]'
      for($y=4;$y -lt $h;$y+=8){for($x=4;$x -lt $w;$x+=8){[void]$colors.Add($bmp.GetPixel($x,$y).ToArgb() -band 0xffffff)}}
      if($colors.Count -lt 12){throw 'Blank owned client frame.'}
      $opaque=New-Object System.Drawing.Bitmap($w,$h,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
      try{
        for($y=0;$y -lt $h;$y++){for($x=0;$x -lt $w;$x++){
          $color=$bmp.GetPixel($x,$y)
          $opaque.SetPixel($x,$y,[System.Drawing.Color]::FromArgb($color.R,$color.G,$color.B))
        }}
        $opaque.Save($path,[System.Drawing.Imaging.ImageFormat]::Png)
      }finally{$opaque.Dispose()}
      return @($start,$end,$w,$h)
    }finally{$bmp.Dispose()}
}
function Choose-Style([int]$step,[string]$style,[string]$before) {
    $baseCount=@(Events).Count
    Signal $step $style
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do {
      Start-Sleep -Milliseconds 100
      Assert-Running
      $now=@(Events|Select-Object -Skip $baseCount)
      $c=@($now|Where-Object {$_.stage -ceq 'control' -and $_.step -eq $step})
      if($c.Count -eq 1 -and $c[0].hitTested -and $c[0].style -ceq $style -and (Current-Style) -ceq $style){
        if((SavedHash) -cne $before -or @($now|Where-Object {$_.stage -ceq 'position' -and $_.moved}).Count -gt 0){throw 'Style selection moved or overwrote reading position.'}
        Start-Sleep -Milliseconds 500
        return
      }
      if($c.Count -gt 0 -and !$c[0].hitTested){throw "Actual $style control hit test failed."}
    }while($timer.Elapsed.TotalSeconds -lt 15)
    throw "Actual $style choice was not persisted."
}
function Real-Turn([int]$step,[string]$direction,[string]$engine,[string]$before,[string]$midframe='',[int]$offset=0) {
    $baseCount=@(Events).Count
    $osSubmission=Submit-OwnedArrow ($direction -ceq 'right')
    $mode='osSyntheticKeyInput'
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $capture=$null
    if($osSubmission -lt 0){
      $mode='programmaticFlutterHitTestedPointer'
      Signal $step $direction
    }
    do{
      Start-Sleep -Milliseconds 40
      Assert-Running
      $now=@(Events|Select-Object -Skip $baseCount)
      $started=@($now|Where-Object {$_.stage -ceq 'animation-start'})
      if($mode -ceq 'osSyntheticKeyInput' -and $timer.Elapsed.TotalSeconds -ge 6 -and
          $started.Count -eq 0 -and @($now|Where-Object {$_.stage -ceq 'position' -and $_.moved}).Count -eq 0){
        # No actual movement/activation received; avoid duplicating a late turn.
        $mode='programmaticFlutterHitTestedPointer'
        Signal $step $direction
      }
      if($started.Count -gt 1){throw 'More than one actual animation activated for a single control.'}
      if($started.Count -eq 1 -and $started[0].engine -cne $engine){throw 'Expected paper mode instead activated a different engine.'}
      if($midframe -ne '' -and $null -eq $capture -and $started.Count -eq 1){
        $since=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()-[long]$started[0].startedAtMs
        if($since -lt $offset){Start-Sleep -Milliseconds ([int]($offset-$since))}
        $process.Refresh()
        if($process.MainWindowTitle -cne 'Luma Book Reader' -or $process.MainWindowHandle -eq 0){throw 'Missing exact owned paper window.'}
        $capture=Capture-OwnedPaperFrame $process $midframe
      }
      $c=@($now|Where-Object {$_.stage -ceq 'control' -and $_.step -eq $step -and $_.action -ceq $direction})
      if($c.Count -eq 1 -and !$c[0].hitTested){throw 'Real paper direction hit test failed.'}
      $ended=@($now|Where-Object {$_.stage -ceq 'animation-end' -and $_.engine -ceq $engine -and $_.completedAnimation -eq $true -and $_.movingFrames -gt 1 -and $_.elapsedMs -ge 300})
      if(($mode -ceq 'programmaticFlutterHitTestedPointer' -and $c.Count -ne 1) -or $started.Count -ne 1 -or $ended.Count -ne 1){continue}
      foreach($paint in @($now|Where-Object {$_.stage -ceq 'paint' -and $_.cfiSha256 -cne $before})){
        if(@($now|Where-Object {$_.stage -ceq 'position' -and $_.moved -and $_.cfiSha256 -ceq $paint.cfiSha256}).Count -eq 0 -or (SavedHash) -cne $paint.cfiSha256){continue}
        if($midframe -ne ''){
          if($null -eq $capture){throw 'Actual requested midframe was not captured.'}
          $from=[long]$capture[0]-[long]$started[0].startedAtMs
          $to=[long]$capture[1]-[long]$started[0].startedAtMs
          if($from -lt 100 -or $from -gt 850 -or $to -ge $ended[0].elapsedMs){
            Remove-Item -LiteralPath $midframe -Force
            throw 'Actual owned capture missed the genuine moving stage; no visual claim.'
          }
        }
        if($mode -ceq 'osSyntheticKeyInput'){
          Signal $step "os-$direction"
          $ackTimer=[Diagnostics.Stopwatch]::StartNew()
          do{
            Start-Sleep -Milliseconds 100
            $ack=@(Events|Select-Object -Skip $baseCount|Where-Object {$_.stage -ceq 'os-ack' -and $_.step -eq $step -and $_.action -ceq $direction})
          }while($ack.Count -ne 1 -and $ackTimer.Elapsed.TotalSeconds -lt 3)
          if($ack.Count -ne 1){throw 'Actual OS turn completed but bounded fixture acknowledgement missing.'}
        }
        # Animation preparation warms only after the preceding real stage settles.
        Start-Sleep -Milliseconds 350
        if((SavedHash) -cne $paint.cfiSha256){throw 'Actual position changed after completed turn.'}
        return [pscustomobject]@{hash=$paint.cfiSha256;engine=$engine;mode=$mode;osSubmission=$osSubmission;elapsedMs=$ended[0].elapsedMs;movingFrames=$ended[0].movingFrames;medianGapMs=$ended[0].medianGapMs;p95GapMs=$ended[0].p95GapMs;maxGapMs=$ended[0].maxGapMs;capture=$capture}
      }
    }while($timer.Elapsed.TotalSeconds -lt 16)
    throw "Actual $direction $engine movement, genuine animation, paint and persistence not all proved."
}
function Open-App {
    $oldGate=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_PAPER_SMOKE','Process')
    $oldPhase=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_PAPER_PHASE','Process')
    try {
      $env:LUMA_NATIVE_PAPER_SMOKE=$raw
      $env:LUMA_NATIVE_PAPER_PHASE=$phase
      return Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList @('"'+$fixture+'"') -PassThru
    } finally {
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
try {
  $beforeMotion=Read-Motion
  $clientAnimationBefore=$beforeMotion.clientAreaAnimation
  Write-Output ("Disposable hosted motion settings before launch: "+($beforeMotion|ConvertTo-Json -Compress))
  if(!$clientAnimationBefore){
    # Explicitly authorized normal-motion test context, only this fresh disposable
    # GHA desktop and before the native process starts. Never touch user settings.
    [LumaDisposableRunnerMotion]::SetClientAnimation($true)
    $clientAnimationChanged=$true
  }
  $effectiveMotion=Read-Motion
  Write-MotionReceipt $beforeMotion $effectiveMotion $clientAnimationChanged
  Write-Output ("Disposable hosted effective motion settings: "+($effectiveMotion|ConvertTo-Json -Compress))
  if(!$effectiveMotion.clientAreaAnimation){throw 'Hosted Windows client-area animation remains disabled; normal-animation test blocked.'}
  Expand-Archive -LiteralPath $zip -DestinationPath $root
  $app=Join-Path $root 'luma_book_reader_native.exe'
  $info=(Get-Item -LiteralPath $app).VersionInfo
  if($info.CompanyName -cne 'com.centurykoshi' -or $info.ProductName -cne 'Luma Book Reader'){throw 'Unexpected exact native binary.'}
  $process=Open-App
  $initial=Wait-StableInitial 'classic'
  [void](GuestBook)
  $cr=Real-Turn 1 'right' 'stpageflip' $initial
  $cl=Real-Turn 2 'left' 'stpageflip' $cr.hash
  Choose-Style 3 'smooth' $cl.hash
  $sr=Real-Turn 4 'right' 'luma-lite-paper' $cl.hash
  $sl=Real-Turn 5 'left' 'luma-lite-paper' $sr.hash
  $vr=Real-Turn 6 'right' 'luma-lite-paper' $sl.hash (Join-Path $out 'Luma-Windows-Smooth-Actual-Mid-Right.png') 250
  $vl=Real-Turn 7 'left' 'luma-lite-paper' $vr.hash (Join-Path $out 'Luma-Windows-Smooth-Actual-Mid-Left.png') 540
  Close-App
  $phase='reopen'
  $trace="$local.paper-$phase.jsonl"
  $process=Open-App
  $reopen=Wait-StableInitial 'smooth'
  if((Current-Style) -cne 'smooth' -or $reopen -cne $vl.hash -or (SavedHash) -cne $vl.hash){throw 'Reopened Smooth preference or exact saved CFI mismatch.'}
  $rr=Real-Turn 1 'right' 'luma-lite-paper' $reopen
  $rl=Real-Turn 2 'left' 'luma-lite-paper' $rr.hash
  Choose-Style 3 'classic' $rl.hash
  $br=Real-Turn 4 'right' 'stpageflip' $rl.hash
  $bl=Real-Turn 5 'left' 'stpageflip' $br.hash
  if((Current-Style) -cne 'classic' -or (SavedHash) -cne $bl.hash){throw 'Restored Classic setting or actual CFI not saved.'}
  $summary=[ordered]@{sourceId=$raw;interaction='ownedOsSyntheticKeyInputOrHitTestedFallback';osSyntheticKeyInputAll=(@($cr,$cl,$sr,$sl,$vr,$vl,$rr,$rl,$br,$bl|Where-Object {$_.mode -cne 'osSyntheticKeyInput'}).Count -eq 0);physicalHumanKeyboardVerified=$false;platformCompositorFpsVerified=$false;bothDirectionsPaintedAndSaved=$true;classicDefault=$true;smoothChosenByVisibleUi=$true;smoothReopenExactCfi=$true;classicRestoredByVisibleUi=$true;classicTiming=@($cr,$cl);smoothTiming=@($sr,$sl);visualTurns=@($vr,$vl)}
  $summary|ConvertTo-Json -Depth 6 -Compress|Write-Output
  $summary|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Smooth-Actual-Proof.json') -Encoding UTF8
  $proofSucceeded=$true
}finally{
  # Only allowlisted synthetic stage records and a static failure screenshot,
  # never raw CFI, book text, account data, or arbitrary-window capture.
  if(!$proofSucceeded){
    try{
      @(Events)|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Smooth-Host-Failure-Trace.json') -Encoding UTF8
    }catch{}
    try{
      if($null -ne $process -and !$process.HasExited){
        [void](Capture-OwnedPaperFrame $process (Join-Path $out 'Luma-Windows-Smooth-Host-Failure.png'))
      }
    }catch{Write-Warning 'No genuine owned static failure capture available.'}
  }
  try{Write-Output ('Paper proof stages: '+(@(Events|ForEach-Object {$_.stage}) -join ','))}catch{}
  try{Close-App}catch{}
  if($clientAnimationChanged){
    try{
      [LumaDisposableRunnerMotion]::SetClientAnimation([bool]$clientAnimationBefore)
      $restored=([LumaDisposableRunnerMotion]::Read(0x1042) -eq $clientAnimationBefore)
      Write-Output "Disposable hosted prior client-area animation restored: $restored"
      if(!$restored){Write-Warning 'Temporary hosted client-animation restoration could not be verified.'}
    }catch{Write-Warning 'Temporary hosted client-animation restoration unavailable; disposable runner will be discarded.'}
  }
  if(Test-Path -LiteralPath $root){try{Remove-Item -LiteralPath $root -Recurse -Force}catch{Write-Warning 'Owned extracted fixture remains locked; runner will discard it.'}}
}
