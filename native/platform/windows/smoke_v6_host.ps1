#requires -Version 5.1
# Exact synthetic v6 host lifecycle with existing Original PDF history.
# Real hit-tested Flutter pointer and normal ReaderSession seek; not OS input.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:OS -ne 'Windows_NT' -or $env:GITHUB_ACTIONS -ne 'true'){throw 'Hosted Windows v6 proof only.'}
$raw='80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff'
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
$fixture=(Resolve-Path -LiteralPath $Fixture).Path
if((Get-Item -LiteralPath $fixture).Length -ne 20704 -or (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Unexpected v6 synthetic fixture.'}
$ownerHash=[Security.Cryptography.SHA256]::Create()
try{$guest=([BitConverter]::ToString($ownerHash.ComputeHash([Text.Encoding]::UTF8.GetBytes('guest')))).Replace('-','').ToLowerInvariant()}finally{$ownerHash.Dispose()}
$base=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'com.centurykoshi/Luma Book Reader/luma-native-v1'
if(Test-Path -LiteralPath $base){throw 'Expected entirely fresh hosted guest data. Never remove prior library.'}
$keyHash=[Security.Cryptography.SHA256]::Create()
try{$keyJson=ConvertTo-Json -InputObject @($guest,$raw,'english-scan-v6') -Compress
    $key=([BitConverter]::ToString($keyHash.ComputeHash([Text.Encoding]::UTF8.GetBytes($keyJson)))).Replace('-','').ToLowerInvariant()
}finally{$keyHash.Dispose()}
if($key -cne '0bb753ccda04f84ba036031777a8320905d8632eeebc550bc2bb8859e9a03eec'){throw 'Unexpected compact synthetic cache key.'}
$cache=Join-Path $base "derived-pdf-v6/$key"
$prepareTrace=Join-Path $base 'v6-host-prepare.jsonl'
$proofFile=Join-Path $cache 'v6-host-proof.json'
$trace=Join-Path $cache 'v6-host-stage.jsonl'
$out=[IO.Path]::GetDirectoryName($zip)
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-v6-smoke-'+[guid]::NewGuid().ToString('N'))
$process=$null
function Read-BoundedJson([string]$file,[long]$limit){
    $info=Get-Item -LiteralPath $file -ErrorAction Stop
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -lt 2 -or $info.Length -gt $limit){throw 'Unexpected synthetic receipt type or size.'}
    return Get-Content -LiteralPath $file -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
}
function Read-PrepareTrace {
    if(!(Test-Path -LiteralPath $prepareTrace -PathType Leaf)){return}
    $info=Get-Item -LiteralPath $prepareTrace
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 4096){return}
    $allowed=@('prepare-validate','prepare-source-type','prepare-source-hash','prepare-root','prepare-base','prepare-cache','prepare-lock-open','prepare-lock-acquire','prepare-source-open','prepare-cleanup','prepare-recover','prepare-ready','prepare-position','prepare-host-ready')
    foreach($line in @(Get-Content -LiteralPath $prepareTrace -Encoding UTF8 -TotalCount 24)){
        try{
            $v=$line|ConvertFrom-Json -ErrorAction Stop
            $keys=@($v.PSObject.Properties.Name)
            if($keys.Count -eq 1 -and $keys[0] -ceq 'stage' -and $allowed -ccontains $v.stage){[pscustomobject]@{stage=$v.stage}}
            elseif($keys.Count -eq 3 -and $keys -ccontains 'stage' -and $keys -ccontains 'category' -and $keys -ccontains 'code' -and $v.stage -ceq 'prepare-error' -and @('filesystem','format','state','other') -ccontains $v.category -and ($v.code -is [int] -or $v.code -is [long]) -and $v.code -ge 0 -and $v.code -le 65535){[pscustomobject]@{stage='prepare-error';category=$v.category;code=$v.code}}
        }catch{}
    }
}
function Safe-Trace {
    foreach($v in @(Read-PrepareTrace)){
      if($v.stage -ceq 'prepare-error'){Write-Output ('v6-prepare: '+$v.stage+' '+$v.category+' '+$v.code)}
      else{Write-Output ('v6-prepare: '+$v.stage)}
    }
    if(!(Test-Path -LiteralPath $trace -PathType Leaf)){return}
    $info=Get-Item -LiteralPath $trace
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 4096){return}
    $allowed=@('host-start','loading-widget-visible','checkpoint-reader-opened','checkpoint-30-painted','next-widget-pointer-real-cfi-saved','previous-widget-pointer-historical-spread-saved','preview-card-ready-no-move','preview-capture-signal-unavailable','preview-capture-signal-accepted','preview-origin-changed-before-go','preview-origin-still-current','preview-go-pointer-dispatched','preview-go-pointer-unavailable','preview-go-target-position-received','preview-go-unexpected-position-received','preview-go-pointer-real-cfi-saved','page-25-real-cfi-saved','normal-display-final','final-31-same-cfi-painted','page-31-painted-and-saved')
    foreach($line in @(Get-Content -LiteralPath $trace -Encoding UTF8 -TotalCount 40)){
        try{$v=$line|ConvertFrom-Json -ErrorAction Stop;if(@($v.PSObject.Properties.Name).Count -eq 1 -and $allowed -ccontains $v.stage){Write-Output ('v6-stage: '+$v.stage)}}catch{}
    }
}
function Close-Owned([Diagnostics.Process]$p){
    if($null -eq $p){return}
    $desc=@()
    try{
        $all=@(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate,Name)
        $ids=@([uint32]$p.Id)
        for($i=0;$i -lt 12;$i++){
            $new=@($all|Where-Object {$_.ParentProcessId -in $ids -and $_.ProcessId -notin $ids})
            if($new.Count -eq 0){break};$desc+=$new;$ids+=@($new|ForEach-Object {[uint32]$_.ProcessId})
        }
    }catch{}
    try{if(!$p.HasExited){[void]$p.CloseMainWindow();if(!$p.WaitForExit(6000)){try{$p.Kill($true)}catch{Stop-Process -Id $p.Id -Force};[void]$p.WaitForExit(4000)}}}catch{}
    foreach($child in $desc){
        if($child.Name -notin @('msedgewebview2.exe','crashpad_handler.exe')){continue}
        try{$still=Get-CimInstance Win32_Process -Filter ("ProcessId="+$child.ProcessId) -Property ProcessId,CreationDate,Name
            if($null -ne $still -and $still.Name -eq $child.Name -and $still.CreationDate -eq $child.CreationDate){Stop-Process -Id $child.ProcessId -Force -ErrorAction Stop}}catch{}
    }
}
# Optional wide actual owned-window capture only after the strict final31
# lifecycle proof. A service desktop may limit size/capture; that cannot be
# counted as a wide screenshot or invalidate the earlier reading proof.
function Capture-WideReader([Diagnostics.Process]$p,[string]$png) {
    $result=[ordered]@{captured=$false;clientWidth=0;clientHeight=0}
    try {
      Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaOwnedWideReader {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left,Top,Right,Bottom; }
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out RECT r);
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h,out RECT r);
  [DllImport("user32.dll",SetLastError=true)] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int cx,int cy,uint flags);
  static bool Owned(IntPtr h,uint pid) {
    uint owner; return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out owner)!=0 && owner==pid && IsWindowVisible(h);
  }
  public static bool Client(IntPtr h,uint pid,out int width,out int height) {
    width=0;height=0; RECT c;
    if(!Owned(h,pid)||!GetClientRect(h,out c))return false;
    width=c.Right-c.Left;height=c.Bottom-c.Top;
    return width>0&&height>0&&width<=8192&&height<=8192;
  }
  public static bool Resize(IntPtr h,uint pid,int wantedWidth,int wantedHeight) {
    int cw,ch;RECT r;
    if(wantedWidth!=1919||wantedHeight!=976||!Client(h,pid,out cw,out ch)||!GetWindowRect(h,out r))return false;
    int dx=r.Right-r.Left-cw,dy=r.Bottom-r.Top-ch;
    if(dx<0||dy<0||dx>300||dy>300||!Owned(h,pid))return false;
    // SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER |
    // SWP_ASYNCWINDOWPOS: no foreground or other-window manipulation.
    return SetWindowPos(h,IntPtr.Zero,0,0,wantedWidth+dx,wantedHeight+dy,0x4216);
  }
}
'@
      $p.Refresh()
      if($p.HasExited -or $p.MainWindowTitle -cne 'Luma Book Reader' -or $p.MainWindowHandle -eq 0){return [pscustomobject]$result}
      $hwnd=$p.MainWindowHandle
      [int]$w=0;[int]$h=0
      if(![LumaOwnedWideReader]::Client($hwnd,[uint32]$p.Id,[ref]$w,[ref]$h)){return [pscustomobject]$result}
      $result.clientWidth=$w;$result.clientHeight=$h
      if(![LumaOwnedWideReader]::Resize($hwnd,[uint32]$p.Id,1919,976)){return [pscustomobject]$result}
      $timer=[Diagnostics.Stopwatch]::StartNew()
      do {
        Start-Sleep -Milliseconds 250
        $p.Refresh()
        if($p.HasExited -or $p.MainWindowTitle -cne 'Luma Book Reader' -or $p.MainWindowHandle -ne $hwnd){return [pscustomobject]$result}
        if(![LumaOwnedWideReader]::Client($hwnd,[uint32]$p.Id,[ref]$w,[ref]$h)){return [pscustomobject]$result}
        $result.clientWidth=$w;$result.clientHeight=$h
        if($w -ge 1500 -and $h -ge 800){break}
      }while($timer.Elapsed.TotalSeconds -lt 6)
      if($w -lt 1500 -or $h -lt 800){return [pscustomobject]$result}
      # Allow the actual WebView layout to settle; screenshot only this HWND.
      Start-Sleep -Milliseconds 1200
      $p.Refresh()
      if($p.HasExited -or $p.MainWindowTitle -cne 'Luma Book Reader' -or $p.MainWindowHandle -ne $hwnd -or ![LumaOwnedWideReader]::Client($hwnd,[uint32]$p.Id,[ref]$w,[ref]$h) -or $w -lt 1500 -or $h -lt 800){return [pscustomobject]$result}
      $result.clientWidth=$w;$result.clientHeight=$h
      & "$PSScriptRoot/capture_window.ps1" -Process $p -Output $png | Out-Host
      if(!(Test-Path -LiteralPath $png -PathType Leaf) -or (Get-Item -LiteralPath $png).Length -lt 1000){return [pscustomobject]$result}
      Add-Type -AssemblyName System.Drawing
      $image=[Drawing.Image]::FromFile($png)
      try{$exact=$image.Width -eq $w -and $image.Height -eq $h}finally{$image.Dispose()}
      $p.Refresh()
      [int]$afterW=0;[int]$afterH=0
      if(!$exact -or $p.HasExited -or $p.MainWindowHandle -ne $hwnd -or ![LumaOwnedWideReader]::Client($hwnd,[uint32]$p.Id,[ref]$afterW,[ref]$afterH) -or $afterW -ne $w -or $afterH -ne $h){return [pscustomobject]$result}
      $result.captured=$true
    }catch {
      Write-Warning 'Wide actual owned-window capture unavailable on this hosted display.'
    }finally {
      if(!$result.captured -and (Test-Path -LiteralPath $png -PathType Leaf)){Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue}
    }
    return [pscustomobject]$result
}
try{
    Expand-Archive -LiteralPath $zip -DestinationPath $root
    $app=Join-Path $root 'luma_book_reader_native.exe'
    $info=(Get-Item -LiteralPath $app).VersionInfo
    if($info.CompanyName -ne 'com.centurykoshi' -or $info.ProductName -ne 'Luma Book Reader'){throw 'Unexpected v6 preview binary.'}
    # The previous release incorrectly routed any position to legacy V3. Seed
    # an exact synthetic Original page17 history in this fresh CI guest only.
    $books=Join-Path $base 'books'
    New-Item -ItemType Directory -Path $books -Force | Out-Null
    Copy-Item -LiteralPath $fixture -Destination (Join-Path $books "$raw.pdf")
    $row=[ordered]@{id=$raw;name='Synthetic imported PDF';title='Synthetic imported PDF';format='pdf';bytes=20704;addedAt='2026-01-01T00:00:00.000Z';position=[ordered]@{representation='pdf';page=17;pageCount=31;fraction=(16.0/30.0)}}
    $seed=[ordered]@{version=2;scopes=@([ordered]@{scope='guest';books=@($row)})}
    [IO.File]::WriteAllText((Join-Path $base 'library-v1.json'),($seed|ConvertTo-Json -Depth 8 -Compress),([System.Text.UTF8Encoding]::new($false)))
    # Same user-equivalent per-book V6 choice in a hybrid-enabled build. Only
    # this exact disposable guest fixture; no fake converter receipt.
    $choiceRoot=Join-Path $base 'guest-conversion/current-pdf-v1'
    New-Item -ItemType Directory -Path $choiceRoot -Force | Out-Null
    $choice=[ordered]@{schema=1;sourceId=$raw;sourceBytes=20704;variant='reflow-english-scan-v6'}
    [IO.File]::WriteAllText((Join-Path $choiceRoot "$raw.json"),($choice|ConvertTo-Json -Compress),([System.Text.UTF8Encoding]::new($false)))
    $started=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $old=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_PDF_V6_SMOKE','Process')
    try{
        $env:LUMA_NATIVE_PDF_V6_SMOKE=$raw
        $process=Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList @('"'+$fixture+'"') -PassThru
    }finally{[Environment]::SetEnvironmentVariable('LUMA_NATIVE_PDF_V6_SMOKE',$old,'Process')}
    $wait=[Diagnostics.Stopwatch]::StartNew()
    $previewDone=$false
    $loadingTried=$false
    $loadingCaptured=$false
    $previewPng=Join-Path $out 'Luma-Windows-V6-Actual-Page-Preview.png'
    $loadingPng=Join-Path $out 'Luma-Windows-V6-Actual-Conversion-Loading.png'
    $previewSignal=Join-Path $cache 'v6-host-preview-captured.flag'
    do{
        Start-Sleep -Milliseconds 350
        $process.Refresh()
        if($process.HasExited){throw 'V6 app exited before synthetic host proof.'}
        if(Test-Path -LiteralPath $proofFile -PathType Leaf){break}
        if(Test-Path -LiteralPath $trace -PathType Leaf){
          $hostStages=@(Safe-Trace)
          if(!$loadingTried -and $hostStages -ccontains 'v6-stage: loading-widget-visible' -and $hostStages -cnotcontains 'v6-stage: checkpoint-reader-opened'){
            $loadingTried=$true
            try{
              & "$PSScriptRoot/capture_window.ps1" -Process $process -Output $loadingPng
              $afterLoading=@(Safe-Trace)
              $loadingCaptured=(Test-Path -LiteralPath $loadingPng -PathType Leaf) -and (Get-Item -LiteralPath $loadingPng).Length -ge 1000 -and $afterLoading -cnotcontains 'v6-stage: checkpoint-reader-opened'
              if(!$loadingCaptured -and (Test-Path -LiteralPath $loadingPng -PathType Leaf)){Remove-Item -LiteralPath $loadingPng -Force}
            }catch{$loadingCaptured=$false;if(Test-Path -LiteralPath $loadingPng -PathType Leaf){Remove-Item -LiteralPath $loadingPng -Force}}
          }
          if(!$previewDone -and $hostStages -ccontains 'v6-stage: preview-card-ready-no-move'){
            & "$PSScriptRoot/capture_window.ps1" -Process $process -Output $previewPng
            if(!(Test-Path -LiteralPath $previewPng -PathType Leaf) -or (Get-Item -LiteralPath $previewPng).Length -lt 1000){throw 'Missing actual page preview screenshot.'}
            $signalTemp=$previewSignal+'.part'
            $flag=[IO.File]::Open($signalTemp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try{$bytes=[Text.Encoding]::ASCII.GetBytes('preview-captured');$flag.Write($bytes,0,$bytes.Length);$flag.Flush($true)}finally{$flag.Dispose()}
            [IO.File]::Move($signalTemp,$previewSignal) # publish complete closed sentinel atomically; no overwrite
            $previewDone=$true
          }
        }
        if(@(Read-PrepareTrace | Where-Object {$_.stage -ceq 'prepare-error'}).Count -gt 0){throw 'Exact synthetic v6 prepare failed; bounded stage trace follows.'}
    }while($wait.Elapsed.TotalSeconds -lt 180)
    if(!(Test-Path -LiteralPath $proofFile -PathType Leaf)){throw 'No actual programmatic native v6 30-to-31 lifecycle proof within 180 seconds.'}
    if(!$process.Responding -or $process.MainWindowTitle -ne 'Luma Book Reader'){throw 'Actual v6 reader window is not responsive.'}
    $expectedPrepare=@('prepare-validate','prepare-source-type','prepare-source-hash','prepare-root','prepare-base','prepare-cache','prepare-lock-open','prepare-lock-acquire','prepare-source-open','prepare-cleanup','prepare-recover','prepare-ready','prepare-position','prepare-host-ready')
    $actualPrepare=@(Read-PrepareTrace | ForEach-Object {$_.stage})
    if(($actualPrepare -join ',') -cne ($expectedPrepare -join ',')){throw 'Missing exact compact-cache prepare lifecycle trace.'}
    $proof=Read-BoundedJson $proofFile 8192
    $keys=@('schema','revision','sourceId','checkpointReady','totalSourcePages','checkpointPainted','historicalOriginalPagePainted','previewTarget','previewCardDidNotMove','previewGoPointerPaintedSaved','previewScreenshotCaptured','nextWidgetPointerToPaintMs','previousWidgetPointerToPaintMs','nextWidgetPointerActualRendered','previousWidgetPointerReturnedHistoricalSpread','previousWidgetSpreadCfiSame','nextWidgetSourcePage','previousWidgetSourcePage','widgetPointerInput','page25ActualMovedCfiSaved','finalSameCfiPainted','page31ActualMovedCfiSaved','page31FreshSurfaceSameCfiPainted','checkpointSha256','finalSha256','mode','physicalKeyboardVerified','createdAtMs')
    if(@($proof.PSObject.Properties.Name).Count -ne $keys.Count -or @($proof.PSObject.Properties.Name|Where-Object {$keys -cnotcontains $_}).Count -ne 0){throw 'Unexpected lifecycle proof schema.'}
    if($proof.schema -ne 1 -or $proof.revision -cne 'english-scan-v6' -or $proof.sourceId -cne $raw -or $proof.checkpointReady -ne 30 -or $proof.totalSourcePages -ne 31 -or
        $proof.checkpointPainted -isnot [bool] -or !$proof.checkpointPainted -or $proof.page25ActualMovedCfiSaved -isnot [bool] -or !$proof.page25ActualMovedCfiSaved -or $proof.finalSameCfiPainted -isnot [bool] -or !$proof.finalSameCfiPainted -or $proof.page31ActualMovedCfiSaved -isnot [bool] -or !$proof.page31ActualMovedCfiSaved -or $proof.page31FreshSurfaceSameCfiPainted -isnot [bool] -or !$proof.page31FreshSurfaceSameCfiPainted -or
        $proof.previewTarget -lt 1 -or $proof.previewTarget -gt 30 -or $proof.previewTarget -eq $proof.previousWidgetSourcePage -or $proof.previewCardDidNotMove -isnot [bool] -or !$proof.previewCardDidNotMove -or $proof.previewGoPointerPaintedSaved -isnot [bool] -or !$proof.previewGoPointerPaintedSaved -or $proof.previewScreenshotCaptured -isnot [bool] -or !$proof.previewScreenshotCaptured -or !$previewDone -or
        $proof.historicalOriginalPagePainted -ne 17 -or ($proof.nextWidgetPointerToPaintMs -isnot [int] -and $proof.nextWidgetPointerToPaintMs -isnot [long]) -or $proof.nextWidgetPointerToPaintMs -lt 0 -or $proof.nextWidgetPointerToPaintMs -gt 20000 -or ($proof.previousWidgetPointerToPaintMs -isnot [int] -and $proof.previousWidgetPointerToPaintMs -isnot [long]) -or $proof.previousWidgetPointerToPaintMs -lt 0 -or $proof.previousWidgetPointerToPaintMs -gt 20000 -or
        $proof.nextWidgetPointerActualRendered -isnot [bool] -or !$proof.nextWidgetPointerActualRendered -or $proof.previousWidgetPointerReturnedHistoricalSpread -isnot [bool] -or !$proof.previousWidgetPointerReturnedHistoricalSpread -or $proof.previousWidgetSpreadCfiSame -isnot [bool] -or $proof.nextWidgetSourcePage -le 17 -or $proof.nextWidgetSourcePage -gt 30 -or $proof.previousWidgetSourcePage -lt 1 -or $proof.previousWidgetSourcePage -ge $proof.nextWidgetSourcePage -or $proof.widgetPointerInput -cne 'programmatic-flutter-hit-test-not-os-input' -or
        $proof.mode -cne 'programmatic-native-host-lifecycle' -or $proof.physicalKeyboardVerified -isnot [bool] -or $proof.physicalKeyboardVerified -or
        $proof.checkpointSha256 -cnotmatch '^[a-f0-9]{64}$' -or $proof.finalSha256 -cnotmatch '^[a-f0-9]{64}$' -or
        $proof.checkpointSha256 -ceq $proof.finalSha256 -or $proof.createdAtMs -lt $started -or $proof.createdAtMs -gt ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()+1000)){throw 'Incomplete real host lifecycle evidence.'}
    $generations=@(Get-ChildItem -LiteralPath $cache -Directory|Where-Object {$_.Name -cmatch '^g-[a-f0-9]{32}$' -and ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0})
    if($generations.Count -ne 2){throw 'Expected the two verified immutable fixture generations.'}
    $finalGen=$null;$checkpointVerified=$false
    foreach($g in $generations){
        $r=Read-BoundedJson (Join-Path $g.FullName 'receipt.json') 16384
        $epub=Join-Path $g.FullName 'book.epub'
        $epubInfo=Get-Item -LiteralPath $epub -ErrorAction Stop
        if(($epubInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            $r.revision -cne 'english-scan-v6' -or $r.rawId -cne $raw -or $r.sourceBytes -ne 20704 -or
            $r.ownerDigest -cne $guest -or $r.generation -cne $g.Name -or
            $r.output.total -ne 31 -or $r.output.bytes -ne $epubInfo.Length -or
            (Get-FileHash -LiteralPath $epub -Algorithm SHA256).Hash.ToLowerInvariant() -cne $r.sha256){throw 'Immutable fixture generation digest or identity mismatch.'}
        if($r.output.kind -ceq 'checkpoint' -and $r.output.ready -eq 30 -and $r.sha256 -ceq $proof.checkpointSha256){$checkpointVerified=$true}
        if($r.output.kind -ceq 'final' -and $r.output.ready -eq 31 -and $r.sha256 -ceq $proof.finalSha256){$finalGen=$g.Name}
    }
    if(!$checkpointVerified -or $null -eq $finalGen){throw 'Both actual checkpoint and final ZIPs must be sealed.'}
    $position=Read-BoundedJson (Join-Path $cache 'reader-position-v1.json') 16384
    if($position.schema -ne 1 -or $position.sourceId -cne $raw -or $position.sourceBytes -ne 20704 -or
        $position.revision -cne 'english-scan-v6' -or $position.generation -cne $finalGen -or $position.ownerDigest -cne $guest -or
        $position.position.representation -cne 'reflow-english-scan-v6' -or $position.position.page -ne 31 -or $position.position.pageCount -ne 31 -or
        $position.position.cfi -isnot [string] -or $position.position.cfi.Length -gt 4096 -or !$position.position.cfi.StartsWith('epubcfi(') -or !$position.position.cfi.EndsWith(')')){throw 'Normal local v6 progress did not retain the real final source-anchored CFI.'}
    $library=Read-BoundedJson (Join-Path $base 'library-v1.json') 1048576
    if($library.version -ne 2 -or @($library.scopes).Count -ne 1 -or $library.scopes[0].scope -cne 'guest' -or @($library.scopes[0].books).Count -ne 1 -or
        $library.scopes[0].books[0].id -cne $raw -or $library.scopes[0].books[0].format -cne 'pdf' -or
        (Get-FileHash -LiteralPath (Join-Path $base "books/$raw.pdf") -Algorithm SHA256).Hash.ToLowerInvariant() -cne $raw){throw 'Original raw PDF identity changed or derived book duplicated the shelf.'}
    $originalPosition=$library.scopes[0].books[0].position
    if($null -eq $originalPosition -or $originalPosition.representation -cne 'pdf' -or $originalPosition.page -ne 17 -or $originalPosition.pageCount -ne 31 -or [math]::Abs($originalPosition.fraction-(16.0/30.0)) -gt 0.000001 -or $originalPosition.PSObject.Properties.Name -ccontains 'cfi'){throw 'V6 unexpectedly changed original reading history.'}
    Safe-Trace
    Start-Sleep -Milliseconds 800
    $png=Join-Path $out 'Luma-Windows-V6-Actual-Final-Reader.png'
    & "$PSScriptRoot/capture_window.ps1" -Process $process -Output $png
    if(!(Test-Path -LiteralPath $png -PathType Leaf) -or (Get-Item -LiteralPath $png).Length -lt 1000){throw 'Missing actual v6 final reader screenshot.'}
    # The resize is deliberately non-user navigation. Any changed sidecar
    # bytes or final CFI is a real regression, not an optional capture miss.
    $positionFile=Join-Path $cache 'reader-position-v1.json'
    $positionHash=(Get-FileHash -LiteralPath $positionFile -Algorithm SHA256).Hash.ToLowerInvariant()
    $widePng=Join-Path $out 'Luma-Windows-V6-Actual-Wide-Reader.png'
    $wide=Capture-WideReader $process $widePng
    $afterPosition=Read-BoundedJson $positionFile 16384
    if((Get-FileHash -LiteralPath $positionFile -Algorithm SHA256).Hash.ToLowerInvariant() -cne $positionHash -or
       $afterPosition.position.page -ne 31 -or $afterPosition.position.pageCount -ne 31 -or
       $afterPosition.position.cfi -cne $position.position.cfi -or $afterPosition.generation -cne $finalGen){
      if(Test-Path -LiteralPath $widePng -PathType Leaf){Remove-Item -LiteralPath $widePng -Force}
      throw 'Wide display resize changed the previously verified exact final reading position.'
    }
    Write-Output ("Actual wide owned capture: "+$wide.captured+"; client "+$wide.clientWidth+"x"+$wide.clientHeight+"; saved CFI unchanged")
    $summary=[ordered]@{mode='programmatic-native-host-lifecycle';checkpointActualRendered=$true;historicalOriginalPagePainted=17;previewTarget=$proof.previewTarget;previewCardDidNotMove=$true;previewGoPointerPaintedSaved=$true;previewScreenshotCaptured=$true;loadingScreenshotCaptured=$loadingCaptured;wideScreenshotCaptured=$wide.captured;wideClientWidth=$wide.clientWidth;wideClientHeight=$wide.clientHeight;wideSavedPositionUnchanged=$true;nextWidgetPointerToPaintMs=$proof.nextWidgetPointerToPaintMs;previousWidgetPointerToPaintMs=$proof.previousWidgetPointerToPaintMs;nextWidgetPointerActualRendered=$true;previousWidgetPointerReturnedHistoricalSpread=$true;previousWidgetSpreadCfiSame=$proof.previousWidgetSpreadCfiSame;nextWidgetSourcePage=$proof.nextWidgetSourcePage;previousWidgetSourcePage=$proof.previousWidgetSourcePage;widgetPointerInput='programmatic-flutter-hit-test-not-os-input';sourcePage25ActualMovedPersisted=$true;finalSameCfiActualRendered=$true;sourcePage31ActualMovedPersisted=$true;freshSurfaceSameCfiPainted=$true;rawIdentityAndShelfPreserved=$true;physicalKeyboardVerified=$false;elapsedMs=$wait.ElapsedMilliseconds;checkpointSha256=$proof.checkpointSha256;finalSha256=$proof.finalSha256}
    $summary|ConvertTo-Json -Compress|Write-Output
    $summary|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-V6-Host-Proof.json') -Encoding UTF8
}catch{
    $primary=$_
    try{Safe-Trace}catch{}
    try{if($null -ne $process -and !$process.HasExited -and $process.MainWindowTitle -eq 'Luma Book Reader'){& "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path $out 'Luma-Windows-V6-Host-Failure.png')}}catch{}
    throw $primary
}finally{
    Close-Owned $process
    try{if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}}catch{Write-Warning 'Own extracted fixture bundle remains locked; hosted runner will discard it.'}
}

