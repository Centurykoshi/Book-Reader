#requires -Version 5.1
# One scoped direct EPUB keyboard proof: the packaged native app owns focus.
# OS SendInput is optional on service desktops; exact synthetic Flutter fallback
# is separately labeled and still requires actual painted/persisted CFI.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -ne 'true' -or $env:OS -ne 'Windows_NT'){throw 'Hosted Windows keyboard proof only.'}
$raw='e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443'
$fixture=(Resolve-Path -LiteralPath $Fixture).Path
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
if((Get-Item -LiteralPath $fixture).Length -ne 1817 -or (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Unexpected exact keyboard fixture.'}
$base=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'com.centurykoshi/Luma Book Reader/luma-native-v1'
if(Test-Path -LiteralPath $base){throw 'Needs entirely fresh hosted guest. Never delete or alter an existing library.'}
$out=[IO.Path]::GetDirectoryName($zip)
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-keyboard-smoke-'+[guid]::NewGuid().ToString('N'))
$local=Join-Path $base "books/$raw.epub"
$trace="$local.nav-first.jsonl"
$manifest=Join-Path $base 'library-v1.json'
$process=$null

function Events {
    if(!(Test-Path -LiteralPath $trace -PathType Leaf)){return}
    $info=Get-Item -LiteralPath $trace
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 8192){throw 'Unexpected synthetic trace size or type.'}
    foreach($line in @(Get-Content -LiteralPath $trace -Encoding UTF8 -TotalCount 32)){
      if([string]::IsNullOrWhiteSpace($line) -or $line.Length -gt 256){continue}
      try{
        $v=$line|ConvertFrom-Json -ErrorAction Stop
        $keys=@($v.PSObject.Properties.Name)
        switch -CaseSensitive ($v.stage){
          'ready' {if($keys.Count -eq 2 -and $keys -ccontains 'sections' -and $v.sections -eq 2){$v}}
          'position' {if($keys.Count -eq 3 -and $keys -ccontains 'moved' -and $keys -ccontains 'cfiSha256' -and $v.moved -is [bool] -and $v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$v}}
          'paint' {if($keys.Count -eq 3 -and $keys -ccontains 'chapter' -and $keys -ccontains 'cfiSha256' -and $v.chapter -in @(1,2) -and $v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$v}}
          'flutter-key' {if($keys.Count -eq 3 -and $keys -ccontains 'direction' -and $keys -ccontains 'handled' -and $v.direction -cin @('left','right') -and $v.handled -is [bool]){$v}}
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
    if($b.id -cne $raw -or $b.format -cne 'epub' -or $b.bytes -ne 1817 -or (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Wrong exact synthetic book.'}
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
function Wait-Paint([int]$chapter,[bool]$moved,[int]$from,[int]$seconds) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do{
      Start-Sleep -Milliseconds 200
      $process.Refresh()
      if($process.HasExited -or !$process.Responding){throw 'Actual app stopped before keyboard proof.'}
      $all=@(Events)
      if(@($all|Where-Object {$_.stage -ceq 'ready'}).Count -lt 1){continue}
      $now=@($all|Select-Object -Skip $from)
      foreach($paint in @($now|Where-Object {$_.stage -ceq 'paint' -and $_.chapter -eq $chapter})){
        if(@($now|Where-Object {$_.stage -ceq 'position' -and $_.moved -eq $moved -and $_.cfiSha256 -ceq $paint.cfiSha256}).Count -eq 0){continue}
        if($moved -and (SavedHash) -cne $paint.cfiSha256){continue}
        return $paint.cfiSha256
      }
    }while($timer.Elapsed.TotalSeconds -lt $seconds)
    return $null
}

# No mouse click: it switched the service desktop foreground in the prior test.
# No OS keystrokes at all unless the exact owned app HWND is foreground.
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
function Write-ExactSignal([string]$direction) {
    [void](GuestBook)
    if($direction -cnotin @('right','left')){throw 'Invalid fixture direction.'}
    $signal="$local.host-key-$direction.flag"
    $part="$signal.part"
    $file=[IO.File]::Open($part,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$b=[Text.Encoding]::ASCII.GetBytes("dispatch-arrow-$direction");$file.Write($b,0,$b.Length);$file.Flush($true)}finally{$file.Dispose()}
    [IO.File]::Move($part,$signal)
}
function Real-Turn([string]$direction,[int]$origin,[int]$target,[string]$before) {
    $baseline=@(Events).Count
    $os=Submit-OwnedArrow ($direction -ceq 'right')
    $hash=$null
    # Wait for real renderer + persistence even if submission returned 0
    # or only one event, preventing a fallback from duplicating a late turn.
    if($os -ge 0){$hash=Wait-Paint $target $true $baseline 12}
    if($null -ne $hash -and $hash -cne $before){
      return [pscustomobject]@{mode='osSyntheticKeyInput';hash=$hash;osSubmissionCount=$os}
    }
    $latest=@(Events|Where-Object {$_.stage -ceq 'paint'})
    if($latest.Count -eq 0 -or $latest[-1].chapter -ne $origin){throw 'Unexpected chapter after OS input; refusing duplicate fallback.'}
    Write-ExactSignal $direction
    $hash=Wait-Paint $target $true $baseline 15
    $sent=@(Events|Select-Object -Skip $baseline|Where-Object {$_.stage -ceq 'flutter-key' -and $_.direction -ceq $direction -and $_.handled -eq $true})
    if($sent.Count -ne 1 -or $null -eq $hash -or $hash -ceq $before){throw "No actual focused Flutter $direction keyboard paint/persistence proof."}
    return [pscustomobject]@{mode='programmaticFlutterKeyDispatch';hash=$hash;osSubmissionCount=$os}
}

try {
  Expand-Archive -LiteralPath $zip -DestinationPath $root
  $app=Join-Path $root 'luma_book_reader_native.exe'
  $info=(Get-Item -LiteralPath $app).VersionInfo
  if($info.CompanyName -cne 'com.centurykoshi' -or $info.ProductName -cne 'Luma Book Reader'){throw 'Unexpected exact native binary.'}
  $oldPhase=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_EPUB_NAV_SMOKE','Process')
  $oldGate=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_EPUB_FOCUS_SMOKE','Process')
  try{
    $env:LUMA_NATIVE_EPUB_NAV_SMOKE='first'
    $env:LUMA_NATIVE_EPUB_FOCUS_SMOKE=$raw
    $process=Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList @('"'+$fixture+'"') -PassThru
  }finally{
    [Environment]::SetEnvironmentVariable('LUMA_NATIVE_EPUB_NAV_SMOKE',$oldPhase,'Process')
    [Environment]::SetEnvironmentVariable('LUMA_NATIVE_EPUB_FOCUS_SMOKE',$oldGate,'Process')
  }
  $initial=Wait-Paint 1 $false 0 35
  if($null -eq $initial){throw 'Missing real initial chapter1 paint.'}
  [void](GuestBook)
  $right=Real-Turn 'right' 1 2 $initial
  & "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path $out 'Luma-Windows-Keyboard-Actual-Right.png')
  $left=Real-Turn 'left' 2 1 $right.hash
  if($left.hash -ceq $right.hash -or (SavedHash) -cne $left.hash){throw 'Actual returned chapter1 CFI was not saved.'}
  & "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path $out 'Luma-Windows-Keyboard-Actual-Left.png')
  $summary=[ordered]@{sourceId=$raw;rightActualPaintSaved=$true;leftActualPaintSaved=$true;rightMode=$right.mode;leftMode=$left.mode;rightOsSubmissionCount=$right.osSubmissionCount;leftOsSubmissionCount=$left.osSubmissionCount;osSyntheticKeyInputBoth=($right.mode -ceq 'osSyntheticKeyInput' -and $left.mode -ceq 'osSyntheticKeyInput');physicalHumanKeyboardVerified=$false}
  $summary|ConvertTo-Json -Compress|Write-Output
  $summary|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Keyboard-Actual-Proof.json') -Encoding UTF8
}finally{
  try{Write-Output ('Keyboard proof stages: '+(@(Events|ForEach-Object {$_.stage}) -join ','))}catch{}
  if($null -ne $process){
    try{if(!$process.HasExited){[void]$process.CloseMainWindow();if(!$process.WaitForExit(6000)){$process.Kill($true);[void]$process.WaitForExit(4000)}}}catch{}
  }
  if(Test-Path -LiteralPath $root){try{Remove-Item -LiteralPath $root -Recurse -Force}catch{Write-Warning 'Owned extracted fixture remains locked; runner will discard it.'}}
}
