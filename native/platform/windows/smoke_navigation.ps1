# Hosted fixture only; called by smoke_windows.ps1 after existing conversion proof.
# No interactive input unless we own and verify the foreground Luma window.
param(
    [Parameter(Mandatory)][string]$App,
    [Parameter(Mandatory)][string]$WorkingDirectory,
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][string]$AppData,
    [Parameter(Mandatory)][string]$OutputDir
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$raw='e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:OS -ne 'Windows_NT'){throw 'Navigation smoke is hosted Windows CI only.'}
$Fixture=(Resolve-Path -LiteralPath $Fixture).Path
if((Get-Item -LiteralPath $Fixture).Length -ne 1817 -or (Get-FileHash -LiteralPath $Fixture -Algorithm SHA256).Hash.ToLowerInvariant() -ne $raw){throw 'Unexpected navigation fixture.'}
$info=(Get-Item -LiteralPath $App).VersionInfo
if($info.CompanyName -ne 'com.centurykoshi' -or $info.ProductName -ne 'Luma Book Reader'){throw 'Unexpected navigation smoke binary.'}
$expected=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'com.centurykoshi/Luma Book Reader/luma-native-v1'
if([IO.Path]::GetFullPath($AppData) -cne [IO.Path]::GetFullPath($expected)){throw 'Unexpected app-private root.'}
$local=Join-Path $AppData "books/$raw.epub"
if(!(Test-Path -LiteralPath $local -PathType Leaf) -or (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant() -ne $raw){throw 'Exact already-imported local EPUB not found.'}
$receipts=@{first="$local.nav-first.jsonl";reopen="$local.nav-reopen.jsonl"}
foreach($p in $receipts.Values){if(Test-Path -LiteralPath $p){throw 'Stale navigation receipt; never overwrite.'}}
$manifest=Join-Path $AppData 'library-v1.json'
function Read-SyntheticGuest {
    # This clean CI profile must contain only the three deliberately imported
    # public fixtures, never an authenticated owner's data.
    $info=Get-Item -LiteralPath $manifest -ErrorAction Stop
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 1048576){throw 'Unexpected library metadata.'}
    $meta=Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    if($meta.version -ne 2 -or @($meta.scopes).Count -ne 1 -or $meta.scopes[0].scope -ne 'guest'){throw 'Expected isolated guest-only fixture library.'}
    $rows=@($meta.scopes[0].books)
    $book=@($rows | Where-Object {$_.id -ceq $raw})
    $expectedIds=@($raw,'375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55','5067a2264a5a31b5b3e06e9f744ea3cfb014370b210b5bbee15f51a9025395c3')
    $ids=@($rows | ForEach-Object {$_.id})
    if($rows.Count -ne 3 -or @($ids | Sort-Object -Unique).Count -ne 3 -or @($ids | Where-Object {$expectedIds -cnotcontains $_}).Count -ne 0 -or $book.Count -ne 1 -or $book[0].format -ne 'epub' -or $book[0].bytes -ne 1817){throw 'Expected exact three synthetic identities in guest library.'}
    return $book[0]
}
function Saved-CfiHash {
    try{
        $book=Read-SyntheticGuest
        if($book.PSObject.Properties.Name -cnotcontains 'position'){return $null}
        $position=$book.position
        if($null -eq $position -or $position.PSObject.Properties.Name -cnotcontains 'cfi' -or $position.PSObject.Properties.Name -cnotcontains 'representation' -or $position.representation -cne 'epub'){return $null}
        $cfi=$position.cfi
        if($cfi -isnot [string] -or $cfi.Length -gt 4096 -or !$cfi.StartsWith('epubcfi(') -or !$cfi.EndsWith(')')){return $null}
        $h=[Security.Cryptography.SHA256]::Create()
        try{return ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($cfi)))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
    }catch{return $null}
}
function Get-NavEvents([string]$path){
    if(!(Test-Path -LiteralPath $path -PathType Leaf)){return @()}
    $info=Get-Item -LiteralPath $path
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 8192){throw 'Unexpected navigation trace size or type.'}
    $events=@()
    foreach($line in @(Get-Content -LiteralPath $path -Encoding UTF8 -TotalCount 32)){
        if([string]::IsNullOrWhiteSpace($line) -or $line.Length -gt 256){continue}
        try{
            $v=$line | ConvertFrom-Json -ErrorAction Stop
            $keys=@($v.PSObject.Properties.Name)
            switch -CaseSensitive ($v.stage){
                'ready' {if($keys.Count -eq 2 -and $keys -ccontains 'sections' -and $v.sections -eq 2){$events+=@($v)}}
                'position' {if($keys.Count -eq 3 -and $keys -ccontains 'moved' -and $keys -ccontains 'cfiSha256' -and $v.moved -is [bool] -and $v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$events+=@($v)}}
                'paint' {if($keys.Count -eq 3 -and $keys -ccontains 'chapter' -and $keys -ccontains 'cfiSha256' -and $v.chapter -in @(1,2) -and $v.cfiSha256 -cmatch '^[0-9a-f]{64}$'){$events+=@($v)}}
                'sound' {if($keys.Count -eq 3 -and $keys -ccontains 'started' -and $keys -ccontains 'enabled' -and $v.started -is [bool] -and $v.enabled -is [bool]){$events+=@($v)}}
            }
        }catch{continue}
    }
    return $events
}
function Wait-NavState([Diagnostics.Process]$p,[string]$receipt,[int]$chapter,[bool]$moved,[bool]$requirePersistence){
    $wait=[Diagnostics.Stopwatch]::StartNew()
    do{
        Start-Sleep -Milliseconds 250
        $p.Refresh()
        if($p.HasExited -or !$p.Responding){throw 'Reader stopped during navigation smoke.'}
        $events=@(Get-NavEvents $receipt)
        $ready=@($events | Where-Object {$_.stage -ceq 'ready'})
        $paint=@($events | Where-Object {$_.stage -ceq 'paint' -and $_.chapter -eq $chapter})
        if($ready.Count -eq 0 -or $paint.Count -eq 0){continue}
        foreach($view in $paint){
            $positions=@($events | Where-Object {$_.stage -ceq 'position' -and $_.moved -eq $moved -and $_.cfiSha256 -ceq $view.cfiSha256})
            if($positions.Count -eq 0){continue}
            if($requirePersistence -and (Saved-CfiHash) -cne $view.cfiSha256){continue}
            return $view.cfiSha256
        }
    }while($wait.Elapsed.TotalSeconds -lt 35)
    # Only counts and fixed stage codes; no actual CFI, content or raw path.
    $stageList=@(Get-NavEvents $receipt | ForEach-Object {$_.stage})
    Write-Output ('Navigation proof stages: '+($stageList -join ','))
    throw "No rendered chapter $chapter with required genuine relocation/persistence."
}
function Launch-NavFixture([string]$phase){
    $old=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_EPUB_NAV_SMOKE','Process')
    try{
        $env:LUMA_NATIVE_EPUB_NAV_SMOKE=$phase
        return Start-Process -FilePath $App -WorkingDirectory $WorkingDirectory -ArgumentList @('"' + $Fixture + '"') -PassThru
    }finally{[Environment]::SetEnvironmentVariable('LUMA_NATIVE_EPUB_NAV_SMOKE',$old,'Process')}
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class LumaFixtureInput {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int left,top,right,bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int x,y; }
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr w);
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr w,out RECT r);
  [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr w,ref POINT p);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
  [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
  // Report the precise failed input stage, never a fabricated key delivery.
  public static int Turn(IntPtr hwnd, bool next) {
    if(GetForegroundWindow()!=hwnd) return -1;
    RECT r; if(!GetClientRect(hwnd,out r))return -2;
    if(r.right<500||r.bottom<300)return -3;
    POINT p=new POINT{x=r.right*78/100,y=r.bottom*64/100};
    if(!ClientToScreen(hwnd,ref p))return -4;
    if(!SetCursorPos(p.x,p.y))return -5;
    if(GetForegroundWindow()!=hwnd)return -6;
    mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);
    Thread.Sleep(150);
    if(GetForegroundWindow()!=hwnd)return -7;
    byte key=(byte)(next?0x27:0x25);
    keybd_event(key,0,1,UIntPtr.Zero);Thread.Sleep(40);keybd_event(key,0,3,UIntPtr.Zero);
    return 1;
  }
}
'@
function Send-NativePageTurn([Diagnostics.Process]$p,[bool]$next) {
    $p.Refresh()
    if($p.HasExited -or $p.MainWindowTitle -ne 'Luma Book Reader' -or $p.MainWindowHandle -eq 0){throw 'No exact owned Luma window for input.'}
    $handle=$p.MainWindowHandle
    if([LumaFixtureInput]::GetForegroundWindow() -ne $handle){
        [void][LumaFixtureInput]::SetForegroundWindow($handle)
        Start-Sleep -Milliseconds 300
    }
    if([LumaFixtureInput]::GetForegroundWindow() -ne $handle){throw 'Owned Luma app is not foreground; refusing input.'}
    $result=[LumaFixtureInput]::Turn($handle,$next)
    if($result -eq 1){Write-Host 'Native navigation input: real keyboard page turn sent.';return 'keyboard'}
    # A hosted service desktop can refuse SetCursorPos even while the actual
    # application window is running and foreground. Do not force a JS command.
    # Fall back only to the actual native Flutter position dialog's controls,
    # via Windows accessibility InvokePattern scoped to the owned PID/HWND.
    Write-Warning ("Native keyboard input unavailable at stage "+$result+"; trying actual Flutter position-control action.")
    if([LumaFixtureInput]::GetForegroundWindow() -ne $handle){
        [void][LumaFixtureInput]::SetForegroundWindow($handle)
        Start-Sleep -Milliseconds 300
    }
    if([LumaFixtureInput]::GetForegroundWindow() -ne $handle){throw 'Owned Luma window no longer foreground; refusing alternate input.'}
    $ps5=Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $helper=Join-Path $PSScriptRoot 'invoke_navigation_control.ps1'
    if(!(Test-Path -LiteralPath $ps5 -PathType Leaf) -or !(Test-Path -LiteralPath $helper -PathType Leaf)){throw 'Native accessibility helper unavailable.'}
    $stdout=Join-Path $WorkingDirectory ('nav-control-'+[guid]::NewGuid().ToString('N')+'.out')
    $stderr="$stdout.err"
    $direction=if($next){'next'}else{'previous'}
    $worker=$null
    try {
        $helperArgs=@('-NoLogo','-NoProfile','-NonInteractive','-File',('"' + $helper + '"'),
            '-ProcessId',([string]$p.Id),'-WindowHandle',([string]($handle.ToInt64())),
            '-AppPath',('"' + $App + '"'),'-Direction',$direction)
        $worker=Start-Process -FilePath $ps5 -ArgumentList $helperArgs -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        if(!$worker.WaitForExit(20000)){
            try{$worker.Kill()}catch{}
            [void]$worker.WaitForExit(2000)
            throw 'Scoped native accessibility action timed out.'
        }
        $worker.Refresh()
        # Emit only the fixed stage vocabulary, not raw accessibility names,
        # arbitrary exceptions, paths or window contents.
        foreach($line in @(Get-Content -LiteralPath $stdout -TotalCount 12 -ErrorAction SilentlyContinue)){
            if($line -cmatch '^uia-(ready|position-invoked|next-invoked|previous-invoked|position-unavailable|action-unavailable|wrong-window|assembly-unavailable|invoke-failed)$'){
                Write-Host ('Native navigation input: '+$line)
            }
        }
        if($worker.ExitCode -ne 0){throw 'Actual Flutter accessibility page-turn action was unavailable.'}
        return 'native-accessibility-control'
    }finally{
        if($null -ne $worker){try{if(!$worker.HasExited){$worker.Kill()}}catch{}}
        Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue
    }
}
function Wait-SoundCommit([string]$receipt,[bool]$enabled) {
    $wait=[Diagnostics.Stopwatch]::StartNew()
    do{
        Start-Sleep -Milliseconds 250
        $records=@(Get-NavEvents $receipt | Where-Object {$_.stage -ceq 'sound' -and $_.enabled -eq $enabled})
        if($records.Count -gt 0){return $records[-1].started}
    }while($wait.Elapsed.TotalSeconds -lt 8)
    return $null
}
$before=Read-SyntheticGuest
if($before.PSObject.Properties.Name -ccontains 'position' -and $null -ne $before.position){throw 'Unexpected pre-existing navigation position.'}
$owned=$null
$started=$null
$muted=$null
try {
    $owned=Launch-NavFixture 'first'
    $initial=Wait-NavState $owned $receipts.first 1 $false $false
    $nextInput=Send-NativePageTurn $owned $true
    $second=Wait-NavState $owned $receipts.first 2 $true $true
    if($initial -ceq $second){throw 'Native page turn did not change CFI.'}
    $started=Wait-SoundCommit $receipts.first $true
    Close-OwnedProcess $owned
    $owned=$null
    if((Saved-CfiHash) -cne $second){throw 'Saved CFI was not retained after close.'}
    # Only in the fresh hosted guest profile; seed the app's existing
    # preference to exercise its normal disabled-sound setting on reopen.
    # Never change the user's own preference files or the app's defaults.
    $pref=Join-Path $AppData 'appearance-v1.json'
    if(Test-Path -LiteralPath $pref){
        $pi=Get-Item -LiteralPath $pref
        if(($pi.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $pi.Length -gt 65536){throw 'Unexpected hosted settings file.'}
        $prefs=Get-Content -LiteralPath $pref -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        if($prefs -isnot [PSCustomObject]){throw 'Invalid hosted preference object.'}
    }else{$prefs=[PSCustomObject]@{}}
    $prefs | Add-Member -NotePropertyName 'pageTurnSound' -NotePropertyValue $false -Force
    $temp="$pref.nav-test-new"
    if(Test-Path -LiteralPath $temp){throw 'Unexpected temporary settings file.'}
    [IO.File]::WriteAllText($temp,($prefs | ConvertTo-Json -Compress -Depth 10),[Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temp -Destination $pref -Force
    $owned=Launch-NavFixture 'reopen'
    $restored=Wait-NavState $owned $receipts.reopen 2 $false $true
    if($restored -cne $second){throw 'Restored EPUB CFI differs from persisted position.'}
    Start-Sleep -Milliseconds 500
    $image=Join-Path $OutputDir 'Luma-Windows-EPUB-Reopen.png'
    & "$PSScriptRoot/capture_window.ps1" -Process $owned -Output $image
    if(!(Test-Path -LiteralPath $image -PathType Leaf) -or (Get-Item -LiteralPath $image).Length -lt 1000){throw 'Missing actual reopened reader screenshot.'}
    $previousInput=Send-NativePageTurn $owned $false
    $firstAgain=Wait-NavState $owned $receipts.reopen 1 $true $true
    if($firstAgain -ceq $restored){throw 'Reverse navigation did not change position.'}
    $muted=Wait-SoundCommit $receipts.reopen $false
    if($muted -eq $true){throw 'Muted native page turn unexpectedly started audio.'}
    # Do not equate an actual audio-start event to audible physical output.
    # A missing host event is explicit unverified, never a false success.
    $proof=[ordered]@{
        schema=1; fixture='two-chapter-synthetic-epub';
        nativePageTurnVerified=$true; persistedCfiVerified=$true;
        nextInputMethod=$nextInput; previousInputMethod=$previousInput;
        reopenedSameCfiVerified=$true; reversePageTurnVerified=$true;
        soundStartVerified=($started -eq $true);
        mutedCommitVerified=($null -ne $muted -and $muted -eq $false);
        physicalAudioOutputVerified=$false;
        scope='Hosted Windows actual EPUB page navigation via scoped keyboard or actual native accessibility controls, visible chapter ranges, and normal local persistence. Sound start is WebAudio scheduling only; physical listening not verified.'
    }
    if(!$proof.soundStartVerified -or !$proof.mutedCommitVerified){Write-Warning 'Hosted audio-start or muted-commit evidence is incomplete; do not claim audio runtime verification.'}
    $proof | ConvertTo-Json -Compress | Write-Output
    $proof | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutputDir 'Luma-Windows-EPUB-Navigation.json') -Encoding UTF8
}catch{
    $primary=$_
    try{
        if($null -ne $owned -and !$owned.HasExited -and $owned.MainWindowTitle -eq 'Luma Book Reader'){
            $diag=Join-Path $OutputDir 'windows-conversion-diagnostics'
            [void][IO.Directory]::CreateDirectory($diag)
            & "$PSScriptRoot/capture_window.ps1" -Process $owned -Output (Join-Path $diag 'Luma-Windows-Navigation-Failure.png')
        }
    }catch{Write-Warning 'Could not capture actual failed navigation window.'}
    throw $primary
}finally{if($null -ne $owned){Close-OwnedProcess $owned}}
