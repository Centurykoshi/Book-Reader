#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[string[]]$BookPath=@())
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT') { throw 'This native smoke test must run on Windows.' }
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-zip-smoke-'+[guid]::NewGuid().ToString('N'))
$process=$null
$sw=$null
$conversionGate=$false
$smokeAppData=$null
$receiptPath=$null
$readerReadyPath=$null
$readerStagePath=$null
$epubPath=$null
$rawPath=$null
$cache=$null
$stage='extract-package'
$diagnosticsDir=Join-Path ([IO.Path]::GetDirectoryName($zip)) 'windows-conversion-diagnostics'
function Get-ConversionStage {
    # Never read receipt or book contents for diagnostics, only the known
    # synthetic paths and bounded converter temp-directory counts/sizes.
    $d=[ordered]@{
        elapsedMs=if($null -ne $sw){$sw.ElapsedMilliseconds}else{0}
        stage=$stage
        sourcePresent=($null -ne $rawPath -and (Test-Path -LiteralPath $rawPath -PathType Leaf))
        receiptPresent=($null -ne $receiptPath -and (Test-Path -LiteralPath $receiptPath -PathType Leaf))
        readerReadyPresent=($null -ne $readerReadyPath -and (Test-Path -LiteralPath $readerReadyPath -PathType Leaf))
        epubPresent=($null -ne $epubPath -and (Test-Path -LiteralPath $epubPath -PathType Leaf))
        workingStages=0
        partBytes=0
        readerStages=@()
    }
    # Synthetic CI receipt only: allowlisted fixed phase labels and bounded elapsed integers.
    # Ignore partial/malformed lines, paths, extra fields, reparse points, and oversized receipts.
    if($null -ne $readerStagePath -and (Test-Path -LiteralPath $readerStagePath -PathType Leaf)){
        try{
            $traceInfo=Get-Item -LiteralPath $readerStagePath -ErrorAction Stop
            if(($traceInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and $traceInfo.Length -le 16384){
                $labels=@(
                    'content-init','controller-created','asset-load-requested','asset-load-dispatched','asset-load-failed',
                    'stale-controller-rejected','untrusted-load-stop-rejected','trusted-load-stop','bridge-ready','bridge-timeout',
                    'book-identity-accepted','begin-rejected','begin-accepted','transfer-complete','finish-rejected','finish-accepted',
                    'native-failure','ready-received','fixture-position-received','fixture-paint-received','reader-ready-marker-written',
                    'js-begin-accepted','js-zip-preflight-start','js-zip-preflight-pass','js-makeBook-start','js-makeBook-pass',
                    'js-section-loader-start','js-section-loader-returned','js-section-blob-fetch','js-section-blob-read',
                    'js-section-sanitized-blob-created','js-actual-chapter-document-loaded','js-chapter-document-unavailable',
                    'js-view-open-start','js-view-open-pass','js-theme-applied','js-initial-location-start','js-initial-location-pass',
                    'js-initial-fallback-start','js-initial-fallback-pass','js-ready-emitting','js-initial-position-emitting',
                    'js-failure','js-csp-block'
                )
                foreach($line in @(Get-Content -LiteralPath $readerStagePath -Encoding UTF8 -TotalCount 64 -ErrorAction Stop)){
                    if([string]::IsNullOrWhiteSpace($line) -or $line.Length -gt 256){continue}
                    try{
                        $record=$line | ConvertFrom-Json -ErrorAction Stop
                        if($null -eq $record -or $record -isnot [PSCustomObject]){continue}
                        $keys=@($record.PSObject.Properties.Name)
                        if($keys.Count -ne 2 -or $keys -cnotcontains 'stage' -or $keys -cnotcontains 'elapsedMs'){continue}
                        if($record.stage -isnot [string] -or $labels -cnotcontains $record.stage){continue}
                        if(($record.elapsedMs -isnot [int] -and $record.elapsedMs -isnot [long]) -or $record.elapsedMs -lt 0 -or $record.elapsedMs -gt 300000){continue}
                        $d.readerStages+=@([ordered]@{stage=$record.stage;elapsedMs=[long]$record.elapsedMs})
                    }catch{continue}
                }
            }
        }catch{}
    }
    if($null -ne $cache -and (Test-Path -LiteralPath $cache -PathType Container)){
        $work=@(Get-ChildItem -LiteralPath $cache -Directory -Filter 'convert-*' -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Select-Object -First 12)
        $d.workingStages=$work.Count
        foreach($dir in $work){
            $part=Join-Path $dir.FullName 'book.epub.part'
            if(Test-Path -LiteralPath $part -PathType Leaf){
                $item=Get-Item -LiteralPath $part -ErrorAction SilentlyContinue
                if($null -ne $item -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){ $d.partBytes+=$item.Length }
            }
        }
    }
    if($null -ne $process){
        $process.Refresh()
        $d['appExited']=$process.HasExited
        if(!$process.HasExited){$d['appResponsive']=$process.Responding}
    }
    return $d
}
function Close-OwnedProcess([Diagnostics.Process]$p){
    if($null -eq $p){return}
    # Snapshot descendants before graceful close so a reparented WebView can
    # be recognized by PID + creation date. No command line or credentials.
    $desc=@()
    try{
        $all=@(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate,Name)
        $ids=@([uint32]$p.Id)
        for($i=0;$i -lt 12;$i++){
            $new=@($all | Where-Object { $_.ParentProcessId -in $ids -and $_.ProcessId -notin $ids })
            if($new.Count -eq 0){break}
            $desc+=$new; $ids+=@($new | ForEach-Object {[uint32]$_.ProcessId})
        }
    }catch{Write-Warning 'Could not inventory owned child processes; continuing scoped app shutdown.'}
    try{
        $p.Refresh()
        if(!$p.HasExited){
            [void]$p.CloseMainWindow()
            if(!$p.WaitForExit(6000)){
                # This PID is the exact process started by this test, not a
                # process-name sweep or unrelated browser shutdown.
                $p.Refresh()
                if(!$p.HasExited){
                    try{$p.Kill($true)}catch{Stop-Process -Id $p.Id -Force -ErrorAction Stop}
                }
                [void]$p.WaitForExit(4000)
            }
        }
    }catch{Write-Warning 'Graceful app shutdown incomplete; continuing own sandbox cleanup.'}
    foreach($child in $desc){
        if($child.Name -notin @('msedgewebview2.exe','crashpad_handler.exe')){continue}
        try{
            $still=Get-CimInstance Win32_Process -Filter ("ProcessId="+$child.ProcessId) -Property ProcessId,CreationDate,Name
            if($null -ne $still -and $still.Name -eq $child.Name -and $still.CreationDate -eq $child.CreationDate){
                Stop-Process -Id $child.ProcessId -Force -ErrorAction Stop
            }
        }catch{Write-Warning 'An owned WebView child was already gone or still shutting down.'}
    }
}
try {
    # Unpack our own CI output, not a user-provided archive.
    Expand-Archive -LiteralPath $zip -DestinationPath $root
    $app=Join-Path $root 'luma_book_reader_native.exe'
    $stage='fixture-preflight'
    $bookArgs=@()
    $firstFixture=$null
    foreach($file in $BookPath){
        $resolved=(Resolve-Path -LiteralPath $file).Path
        if ([IO.Path]::GetExtension($resolved) -notin @('.pdf','.epub')) { throw 'Unsupported smoke book fixture' }
        if($null -eq $firstFixture){$firstFixture=$resolved}
        $bookArgs+=('"' + $resolved + '"')
    }
    # This branch's required conversion smoke is for the exact synthetic PDF
    # imported first on the clean GitHub-hosted runner. Never inspect or remove
    # user books or prior application data. Refuse preexisting test receipts.
    $conversionGate=$null -ne $firstFixture -and [IO.Path]::GetExtension($firstFixture) -eq '.pdf'
    $smokeAppData=$null
    $receiptPath=$null
    if($conversionGate){
        if($env:GITHUB_ACTIONS -ne 'true'){throw 'Native conversion smoke is hosted CI only.'}
        $raw='375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55'
        if((Get-FileHash -LiteralPath $firstFixture -Algorithm SHA256).Hash.ToLowerInvariant() -ne $raw){throw 'Expected exact synthetic prose.pdf as first smoke argument.'}
        $info=(Get-Item -LiteralPath $app).VersionInfo
        if($info.CompanyName -ne 'com.centurykoshi' -or $info.ProductName -ne 'Luma Book Reader'){throw 'Unexpected executable VERSIONINFO; refusing any app-private directory lookup.'}
        $roaming=[Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
        $smokeAppData=Join-Path $roaming 'com.centurykoshi/Luma Book Reader/luma-native-v1'
        $cache=Join-Path $smokeAppData 'guest-conversion/derived-pdf-v1'
        $receiptPath=Join-Path $cache "$raw-prose-dialogue-v3.json"
        $epubPath=Join-Path $cache "$raw-prose-dialogue-v3.epub"
        $readerReadyPath=Join-Path $cache "$raw-prose-dialogue-v3.reader-ready.json"
        $readerStagePath=Join-Path $cache "$raw-prose-dialogue-v3.reader-stage.jsonl"
        $rawPath=Join-Path $smokeAppData "books/$raw.pdf"
        if((Test-Path -LiteralPath $receiptPath) -or (Test-Path -LiteralPath $epubPath) -or (Test-Path -LiteralPath $rawPath) -or (Test-Path -LiteralPath $readerReadyPath) -or (Test-Path -LiteralPath $readerStagePath)){
            throw 'Synthetic source or receipt already exists; use a fresh hosted runner, never delete prior files.'
        }
    }
    $stage='launch-window'
    $startedMs=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $sw=[Diagnostics.Stopwatch]::StartNew()
    # Enable the bounded reader proof only for the exact public synthetic
    # PDF in a GitHub-hosted run. The application does not write user text.
    $savedSmokeFlag=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_EPUB_SMOKE','Process')
    try{
        if($conversionGate){$env:LUMA_NATIVE_EPUB_SMOKE=$raw}
        if($bookArgs.Count -gt 0) { $process=Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList $bookArgs -PassThru }
        else { $process=Start-Process -FilePath $app -WorkingDirectory $root -PassThru }
    } finally {
        [Environment]::SetEnvironmentVariable('LUMA_NATIVE_EPUB_SMOKE',$savedSmokeFlag,'Process')
    }
    do {
        Start-Sleep -Milliseconds 250
        $process.Refresh()
        if ($process.HasExited) { throw "Startup failed before window: exit $($process.ExitCode)" }
        if ($process.MainWindowHandle -ne 0 -and $process.MainWindowTitle -eq 'Luma Book Reader') { break }
    } while ($sw.Elapsed.TotalSeconds -lt 30)
    if ($process.MainWindowHandle -eq 0 -or $process.MainWindowTitle -ne 'Luma Book Reader') {
        throw 'No titled Luma window was observed on this Windows runner; do not mark launch verified.'
    }
    $ms=$sw.ElapsedMilliseconds
    if($conversionGate){
        $stage='await-fresh-pdf-receipt'
        $lastDiagnostic=-5000
        do {
            Start-Sleep -Milliseconds 500
            $process.Refresh()
            if($process.HasExited -or !$process.Responding){throw 'Native application stopped before PDF conversion receipt.'}
            if($sw.ElapsedMilliseconds-$lastDiagnostic -ge 5000){
                try{ Write-Output ((Get-ConversionStage) | ConvertTo-Json -Compress -Depth 5) }catch{}
                $lastDiagnostic=$sw.ElapsedMilliseconds
            }
            if(Test-Path -LiteralPath $receiptPath){break}
        } while($sw.Elapsed.TotalSeconds -lt 90)
        if(!(Test-Path -LiteralPath $receiptPath)){throw 'No genuine prose-dialogue-v3 conversion receipt within 90 seconds; do not advertise a successful native EPUB conversion.'}
        $stage='validate-native-pdf-receipt'
        $python=(Get-Command 'python' -ErrorAction Stop).Source
        & $python "$PSScriptRoot/verify_conversion_smoke.py" $smokeAppData $firstFixture $startedMs
        if($LASTEXITCODE -ne 0){throw 'Native PDF-to-EPUB artifact verification failed.'}
        # A conversion ZIP is not proof of an open reader. Wait for the
        # exact synthetic text visibility + first real Foliate position.
        $stage='await-rendered-epub-reader-ready'
        $readerWait=[Diagnostics.Stopwatch]::StartNew()
        $readerLastDiagnostic=-5000
        do {
            Start-Sleep -Milliseconds 400
            $process.Refresh()
            if($process.HasExited -or !$process.Responding){throw 'Native reader stopped before actual EPUB display.'}
            if($readerWait.ElapsedMilliseconds-$readerLastDiagnostic -ge 5000){
                try{ Write-Output ((Get-ConversionStage) | ConvertTo-Json -Compress -Depth 5) }catch{}
                $readerLastDiagnostic=$readerWait.ElapsedMilliseconds
            }
            if(Test-Path -LiteralPath $readerReadyPath){break}
        } while($readerWait.Elapsed.TotalSeconds -lt 45)
        if(!(Test-Path -LiteralPath $readerReadyPath)){throw 'No trusted rendered EPUB reader-ready receipt within 45 seconds after conversion; do not advertise the reader as open.'}
        $stage='verify-rendered-epub-reader-ready'
        & $python "$PSScriptRoot/verify_conversion_smoke.py" $smokeAppData $firstFixture $startedMs --reader-ready
        if($LASTEXITCODE -ne 0){throw 'Native EPUB reader first-position or synthetic visible-text proof failed.'}
        # Allow final Flutter spinner removal / compositor paint.
        Start-Sleep -Milliseconds 800
    } elseif($bookArgs.Count -gt 0){Start-Sleep -Seconds 8}else{Start-Sleep -Seconds 2}
    $stage='post-conversion-reader'
    $process.Refresh()
    if ($process.HasExited -or !$process.Responding) { throw 'Luma stopped responding after first window.' }
    [ordered]@{ test='native Windows ZIP top-level launch'; title=$process.MainWindowTitle; windowObservedMs=$ms;
       processWorkingSetBytes=$process.WorkingSet64; zipBytes=(Get-Item -LiteralPath $zip).Length;
       unpackedBytes=(Get-ChildItem -LiteralPath $root -File -Recurse | Measure-Object -Property Length -Sum).Sum;
       pdfConversionVerified=[bool]$conversionGate; epubReaderRenderedVerified=[bool]$conversionGate; scope='Windows CI process startup and, for the exact synthetic PDF, fresh derived EPUB identity plus actual trusted Foliate position and synthetic visible text. Screenshot requires independent visual review; no user-device performance claim.' } | ConvertTo-Json
    try {
        & "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path ([IO.Path]::GetDirectoryName($zip)) 'Luma-Windows-Actual-Shell.png')
    } catch {
        Write-Warning "Actual window screenshot unavailable: $_. The native startup test itself succeeded."
    }
    if($conversionGate){
        $stage='native-epub-navigation-reopen'
        if($BookPath.Count -lt 2){throw 'Missing required synthetic two-chapter EPUB.'}
        Close-OwnedProcess $process
        $process=$null
        & "$PSScriptRoot/smoke_navigation.ps1" -App $app -WorkingDirectory $root -Fixture $BookPath[1] -AppData $smokeAppData -OutputDir ([IO.Path]::GetDirectoryName($zip))
    }
} catch {
    $primary=$_
    Write-Warning ("PRIMARY NATIVE SMOKE FAILURE ["+$stage+"]: "+$primary.Exception.Message)
    if($conversionGate -and $env:GITHUB_ACTIONS -eq 'true'){
        # Fresh hosted fixture only, never the user's desktop/browser or files.
        try{
            [void][IO.Directory]::CreateDirectory($diagnosticsDir)
            $state=Get-ConversionStage
            # Error text stays in the ordinary job log; diagnostic artifact
            # contains no raw engine/browser logs, paths, URLs or credentials.
            $state['result']='failed'
            $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $diagnosticsDir 'conversion-state.json') -Encoding utf8
        }catch{Write-Warning 'Could not save scoped diagnostic state.'}
        try{
            if($null -ne $process -and !$process.HasExited -and $process.Responding -and $process.MainWindowTitle -eq 'Luma Book Reader'){
                & "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path $diagnosticsDir 'Luma-Windows-Conversion-Failure.png')
            }
        }catch{Write-Warning 'Could not capture actual failed native reader window.'}
    }
    # Never allow cleanup or diagnostic capture to replace the primary error.
    throw $primary
} finally {
    try{Close-OwnedProcess $process}catch{Write-Warning 'Scoped shutdown warning (not a smoke-test result).'}
    for($attempt=0;$attempt -lt 6;$attempt++){
        try{
            if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
            break
        }catch{
            if($attempt -eq 5){Write-Warning 'Own temporary unpack remains locked; hosted runner will discard it. Primary smoke result is unchanged.'}
            else{Start-Sleep -Milliseconds (500*($attempt+1))}
        }
    }
}
