#requires -Version 5.1
# Separate actual hybrid reader test after the V6 host proof, same binary and
# disposable synthetic guest. Never remove the existing V6 book or cache.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:OS -ne 'Windows_NT' -or $env:GITHUB_ACTIONS -ne 'true'){throw 'Hosted Windows hybrid proof only.'}
$raw='b6ff3605fac0fcf4888a723f482aacf8e381cb5726c12084d796527835d83df4'
$oldRaw='80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff'
$revision='english-scan-v6-hybrid1'
$artSha='0bb2f00ea8b154db9b84fd0e8e7ccfb31c425e020a417b286b9cbecffaa6dc49'
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
$fixture=(Resolve-Path -LiteralPath $Fixture).Path
function HashFile([string]$file) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() }
function HashText([string]$text) {
    $hash=[Security.Cryptography.SHA256]::Create()
    try{([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)))).Replace('-','').ToLowerInvariant()}finally{$hash.Dispose()}
}
function Read-BoundedJson([string]$file,[long]$limit){
    $info=Get-Item -LiteralPath $file -ErrorAction Stop
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -lt 2 -or $info.Length -gt $limit){throw 'Unexpected synthetic receipt type or size.'}
    return Get-Content -LiteralPath $file -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
}
if((Get-Item -LiteralPath $fixture).Length -ne 161869 -or (HashFile $fixture) -cne $raw){throw 'Unexpected exact authored hybrid fixture.'}
$guest=HashText 'guest'
$key=HashText (ConvertTo-Json -InputObject @($guest,$raw,$revision) -Compress)
$oldKey=HashText (ConvertTo-Json -InputObject @($guest,$oldRaw,'english-scan-v6') -Compress)
$base=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'com.centurykoshi/Luma Book Reader/luma-native-v1'
$oldCache=Join-Path $base "derived-pdf-v6/$oldKey"
$cache=Join-Path $base "derived-pdf-v6-hybrid1/$key"
$oldProof=Read-BoundedJson (Join-Path $oldCache 'v6-host-proof.json') 8192
$oldPositionFile=Join-Path $oldCache 'reader-position-v1.json'
$oldPosition=Read-BoundedJson $oldPositionFile 16384
if($oldProof.revision -cne 'english-scan-v6' -or $oldProof.sourceId -cne $oldRaw -or
   $oldPosition.sourceId -cne $oldRaw -or $oldPosition.position.page -ne 31 -or
   $oldPosition.generation -cnotmatch '^g-[a-f0-9]{32}$'){throw 'V6 native proof/position missing before hybrid launch.'}
$oldEpub=Join-Path $oldCache "$($oldPosition.generation)/book.epub"
$oldReceipt=Join-Path $oldCache "$($oldPosition.generation)/receipt.json"
$oldRawFile=Join-Path $base "books/$oldRaw.pdf"
if((HashFile $oldRawFile) -cne $oldRaw -or (HashFile $oldEpub) -cne $oldProof.finalSha256){throw 'V6 previous copy changed before hybrid launch.'}
$oldPositionHash=HashFile $oldPositionFile
$oldReceiptHash=HashFile $oldReceipt
if((Test-Path -LiteralPath $cache) -or (Test-Path -LiteralPath (Join-Path $base "books/$raw.pdf"))){throw 'Hybrid fixture must have a fresh local identity.'}
$beforeLibrary=Read-BoundedJson (Join-Path $base 'library-v1.json') 1048576
if($beforeLibrary.version -ne 2 -or @($beforeLibrary.scopes).Count -ne 1 -or $beforeLibrary.scopes[0].scope -cne 'guest' -or @($beforeLibrary.scopes[0].books).Count -ne 1 -or $beforeLibrary.scopes[0].books[0].id -cne $oldRaw){throw 'Expected only the disposable prior V6 guest fixture.'}
$proofFile=Join-Path $cache 'hybrid-host-proof.json'
$trace=Join-Path $cache 'hybrid-host-stage.jsonl'
$signal=Join-Path $cache 'hybrid-page2-captured.flag'
$inlineSignal=Join-Path $cache 'hybrid-page3-captured.flag'
$inlineProof=Join-Path $cache 'hybrid-inline-actions-proof.json'
$out=[IO.Path]::GetDirectoryName($zip)
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-hybrid-smoke-'+[guid]::NewGuid().ToString('N'))
$process=$null
function Safe-Trace {
    if(!(Test-Path -LiteralPath $trace -PathType Leaf)){return}
    $info=Get-Item -LiteralPath $trace
    if(($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $info.Length -gt 4096){return}
    $allowed=@('hybrid-host-start','hybrid-initial-source-1-accepted','hybrid-source-2-command-rejected','hybrid-page2-text-artwork-verified','hybrid-page2-capture-signal-unavailable','hybrid-page2-capture-signal-accepted','hybrid-page2-origin-changed','hybrid-source-3-command-rejected','hybrid-page3-text-artwork-selection-saved','hybrid-inline-dictionary-captured','hybrid-inline-dictionary-more-verified','hybrid-inline-dictionary-saved','hybrid-inline-highlight-saved','hybrid-inline-actions-verified','hybrid-inline-actions-failed')
    foreach($line in @(Get-Content -LiteralPath $trace -Encoding UTF8 -TotalCount 24)){
        try{$v=$line|ConvertFrom-Json -ErrorAction Stop;if(@($v.PSObject.Properties.Name).Count -eq 1 -and $allowed -ccontains $v.stage){Write-Output $v.stage}}catch{}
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
try{
    Expand-Archive -LiteralPath $zip -DestinationPath $root
    $app=Join-Path $root 'luma_book_reader_native.exe'
    $info=(Get-Item -LiteralPath $app).VersionInfo
    if($info.CompanyName -ne 'com.centurykoshi' -or $info.ProductName -ne 'Luma Book Reader'){throw 'Unexpected hybrid preview binary.'}
    $started=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $previous=[Environment]::GetEnvironmentVariable('LUMA_NATIVE_PDF_HYBRID1_SMOKE','Process')
    try{
      $env:LUMA_NATIVE_PDF_HYBRID1_SMOKE=$raw
      $process=Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList @('"'+$fixture+'"') -PassThru
    }finally{[Environment]::SetEnvironmentVariable('LUMA_NATIVE_PDF_HYBRID1_SMOKE',$previous,'Process')}
    $wait=[Diagnostics.Stopwatch]::StartNew()
    $page2Captured=$false
    $p2=Join-Path $out 'Luma-Windows-Hybrid-Actual-Text-Artwork-P2.png'
    $p3=Join-Path $out 'Luma-Windows-Hybrid-Actual-Text-Artwork-P3-Selection.png'
    do{
        Start-Sleep -Milliseconds 350
        $process.Refresh()
        if($process.HasExited){throw 'Hybrid app exited before actual native proof.'}
        if(Test-Path -LiteralPath $proofFile -PathType Leaf){break}
        $stages=@(Safe-Trace)
        if($stages -ccontains 'hybrid-source-2-command-rejected' -or $stages -ccontains 'hybrid-source-3-command-rejected'){throw 'Actual native source navigation was rejected.'}
        if($stages -ccontains 'hybrid-inline-actions-failed'){throw 'Actual native inline dictionary/color readiness failed.'}
        if(!$page2Captured -and $stages -ccontains 'hybrid-page2-text-artwork-verified'){
            & "$PSScriptRoot/capture_window.ps1" -Process $process -Output $p2
            if(!(Test-Path -LiteralPath $p2 -PathType Leaf) -or (Get-Item -LiteralPath $p2).Length -lt 1000){throw 'Missing actual hybrid page2 screenshot.'}
            $signalTemp=$signal+'.part'
            $flag=[IO.File]::Open($signalTemp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try{$bytes=[Text.Encoding]::ASCII.GetBytes('preview-captured');$flag.Write($bytes,0,$bytes.Length);$flag.Flush($true)}finally{$flag.Dispose()}
            [IO.File]::Move($signalTemp,$signal) # publish complete closed sentinel atomically; no overwrite
            $page2Captured=$true
        }
    }while($wait.Elapsed.TotalSeconds -lt 180)
    if(!(Test-Path -LiteralPath $proofFile -PathType Leaf) -or !$page2Captured){throw 'No actual native hybrid text/art/selection proof within 180 seconds.'}
    if(!$process.Responding -or $process.MainWindowTitle -ne 'Luma Book Reader'){throw 'Actual hybrid reader window is not responsive.'}
    $proof=Read-BoundedJson $proofFile 8192
    $keys=@('schema','revision','sourceId','sourceBytes','generation','totalSourcePages','finalSha256','initialSourcePageAccepted','page2TextPainted','page2ArtworkDecoded','page2ArtworkVisible','page2ActualCfiSaved','page3TextPainted','page3ArtworkVisible','page3ActualCfiSaved','artworkRgbaSha256','selectionBridgeCfiMatched','mode','createdAtMs')
    if(@($proof.PSObject.Properties.Name).Count -ne $keys.Count -or @($proof.PSObject.Properties.Name|Where-Object {$keys -cnotcontains $_}).Count -ne 0){throw 'Unexpected hybrid proof schema.'}
    if($proof.schema -ne 1 -or $proof.revision -cne $revision -or $proof.sourceId -cne $raw -or $proof.sourceBytes -ne 161869 -or
        $proof.generation -cnotmatch '^g-[a-f0-9]{32}$' -or $proof.totalSourcePages -ne 5 -or $proof.initialSourcePageAccepted -ne 1 -or
        $proof.finalSha256 -cnotmatch '^[a-f0-9]{64}$' -or $proof.artworkRgbaSha256 -cne $artSha -or
        $proof.mode -cne 'programmatic-native-host-hybrid-dom-range-not-os-input' -or $proof.createdAtMs -lt $started -or
        $proof.createdAtMs -gt ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()+1000)){throw 'Hybrid native proof identity mismatch.'}
    foreach($field in @('page2TextPainted','page2ArtworkDecoded','page2ArtworkVisible','page2ActualCfiSaved','page3TextPainted','page3ArtworkVisible','page3ActualCfiSaved','selectionBridgeCfiMatched')){
      if($proof.$field -isnot [bool] -or !$proof.$field){throw "Missing actual native hybrid $field evidence."}
    }
    $generation=Join-Path $cache $proof.generation
    $receipt=Read-BoundedJson (Join-Path $generation 'receipt.json') 16384
    $book=Join-Path $generation 'book.epub'
    if($receipt.revision -cne $revision -or $receipt.rawId -cne $raw -or $receipt.sourceBytes -ne 161869 -or
       $receipt.ownerDigest -cne $guest -or $receipt.generation -cne $proof.generation -or
       $receipt.output.kind -cne 'final' -or $receipt.output.ready -ne 5 -or $receipt.output.total -ne 5 -or
       $receipt.output.stats.fixed -ne 1 -or $receipt.output.stats.recognized -ne 1 -or
       $receipt.output.bytes -ne (Get-Item -LiteralPath $book).Length -or
       $receipt.sha256 -cne $proof.finalSha256 -or (HashFile $book) -cne $proof.finalSha256){throw 'Hybrid final generated copy/quality receipt mismatch.'}
    $position=Read-BoundedJson (Join-Path $cache 'reader-position-v1.json') 16384
    if($position.schema -ne 1 -or $position.sourceId -cne $raw -or $position.sourceBytes -ne 161869 -or $position.revision -cne $revision -or
       $position.generation -cne $proof.generation -or $position.ownerDigest -cne $guest -or $position.position.representation -cne "reflow-$revision" -or
       $position.position.page -ne 3 -or $position.position.pageCount -ne 5 -or $position.position.cfi -isnot [string] -or
       !$position.position.cfi.StartsWith('epubcfi(') -or !$position.position.cfi.EndsWith(')') -or $position.position.cfi.Length -gt 4096){throw 'Actual hybrid page3 CFI did not persist.'}
    $library=Read-BoundedJson (Join-Path $base 'library-v1.json') 1048576
    if($library.version -ne 2 -or @($library.scopes).Count -ne 1 -or $library.scopes[0].scope -cne 'guest' -or
       @($library.scopes[0].books).Count -ne 2 -or @($library.scopes[0].books|Where-Object {$_.id -ceq $raw -and $_.format -ceq 'pdf'}).Count -ne 1 -or
       (HashFile (Join-Path $base "books/$raw.pdf")) -cne $raw -or (HashFile $oldRawFile) -cne $oldRaw -or
       (HashFile $oldPositionFile) -cne $oldPositionHash -or (HashFile $oldReceipt) -cne $oldReceiptHash -or
       (HashFile $oldEpub) -cne $oldProof.finalSha256){throw 'Original fixture identity or previous V6 copy/position changed.'}
    & "$PSScriptRoot/capture_window.ps1" -Process $process -Output $p3
    if(!(Test-Path -LiteralPath $p3 -PathType Leaf) -or (Get-Item -LiteralPath $p3).Length -lt 1000){throw 'Missing actual hybrid page3 selected-text screenshot.'}
    # App waits with real selected word and rendered inline definition while we
    # capture the actual window. Then normal Flutter pointer hit-tests may run.
    $inlineTemp=$inlineSignal+'.part'
    $flag=[IO.File]::Open($inlineTemp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$bytes=[Text.Encoding]::ASCII.GetBytes('preview-captured');$flag.Write($bytes,0,$bytes.Length);$flag.Flush($true)}finally{$flag.Dispose()}
    [IO.File]::Move($inlineTemp,$inlineSignal)
    $inlineWait=[Diagnostics.Stopwatch]::StartNew()
    do{
        Start-Sleep -Milliseconds 250
        $process.Refresh()
        if($process.HasExited){throw 'App exited before inline actions proof.'}
        if(@(Safe-Trace) -ccontains 'hybrid-inline-actions-failed'){throw 'Actual native inline dictionary/Highlight hit-test or persistence failed.'}
        if(Test-Path -LiteralPath $inlineProof -PathType Leaf){break}
    }while($inlineWait.Elapsed.TotalSeconds -lt 45)
    if(!(Test-Path -LiteralPath $inlineProof -PathType Leaf)){throw 'Missing actual native inline actions proof.'}
    $inline=Read-BoundedJson $inlineProof 8192
    $inlineKeys=@('schema','sourceId','revision','generation','autoInlineDefinitionVisible','moreLessHitTested','saveHitTestedAndPersisted','highlightHitTestedAndCfiColorPersisted','selectedColor','dismissalStable','sourcePage3CfiPreserved','mode','createdAtMs')
    if(@($inline.PSObject.Properties.Name).Count -ne $inlineKeys.Count -or @($inline.PSObject.Properties.Name|Where-Object {$inlineKeys -cnotcontains $_}).Count -ne 0 -or
      $inline.schema -ne 1 -or $inline.sourceId -cne $raw -or $inline.revision -cne $revision -or $inline.generation -cne $proof.generation -or
      $inline.selectedColor -cne '#f5b8ce' -or $inline.mode -cne 'synthetic-dom-range-real-flutter-control-hit-tests-not-os-input' -or
      $inline.createdAtMs -lt $started -or $inline.createdAtMs -gt ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()+1000)){throw 'Inline actions proof identity mismatch.'}
    foreach($field in @('autoInlineDefinitionVisible','moreLessHitTested','saveHitTestedAndPersisted','highlightHitTestedAndCfiColorPersisted','dismissalStable','sourcePage3CfiPreserved')){
      if($inline.$field -isnot [bool] -or !$inline.$field){throw "Missing actual inline action $field evidence."}
    }
    $appearance=Read-BoundedJson (Join-Path $base 'appearance-v1.json') 1048576
    if([uint64]$appearance.highlight -ne [uint64]4294293710){throw 'Actual selected H swatch did not persist.'}
    $vocabulary=Read-BoundedJson (Join-Path $base 'vocabulary-v1.json') 1048576
    $morning=@($vocabulary.meanings|Where-Object {$_.term -ceq 'morning'})
    if($vocabulary.version -ne 1 -or $morning.Count -ne 1 -or
      $morning[0].source -cne 'WordNet 3.0' -or [string]::IsNullOrWhiteSpace($morning[0].definition)){throw 'Saved inline offline dictionary meaning missing or duplicated.'}
    $marks=Read-BoundedJson (Join-Path $base "marks-v1/guest/$raw.json") 1048576
    $mark=@($marks.marks|Where-Object {$_.variant -ceq "reflow-$revision" -and $_.excerpt -ceq 'morning' -and $_.highlight -eq $true})
    if($marks.version -ne 1 -or $marks.bookId -cne $raw -or $mark.Count -ne 1 -or $mark[0].highlightColor -cne '#f5b8ce' -or
      $mark[0].anchor.kind -cne 'epub' -or $mark[0].anchor.cfi -isnot [string] -or
      !$mark[0].anchor.cfi.StartsWith('epubcfi(') -or !$mark[0].anchor.cfi.EndsWith(')') -or $mark[0].anchor.cfi.Length -gt 4096){throw 'Actual selected CFI/color mark missing.'}
    $afterActionPosition=Read-BoundedJson (Join-Path $cache 'reader-position-v1.json') 16384
    if($afterActionPosition.position.page -ne 3 -or $afterActionPosition.position.cfi -cne $position.position.cfi -or
      (HashFile $oldPositionFile) -cne $oldPositionHash -or (HashFile $oldReceipt) -cne $oldReceiptHash -or (HashFile $oldEpub) -cne $oldProof.finalSha256){throw 'Inline actions moved reading position or changed previous V6 copy.'}
    $summary=[ordered]@{mode=$proof.mode;revision=$revision;sourceId=$raw;finalSha256=$proof.finalSha256;page2TextAndOriginalArtworkVisible=$true;page3TextAndOriginalArtworkVisible=$true;artworkRgbaSha256=$artSha;actualSelectionBridgeCfiMatched=$true;sourcePage3ActualCfiPersisted=$true;previousV6BytesAndPositionPreserved=$true;autoInlineDictionaryVisible=$true;actualFlutterMoreLessHitTested=$true;actualFlutterSaveAndGuestVocabularyPersisted=$true;actualFlutterHighlightAndSelectedCfiColorPersisted=$true;selectionDismissalStable=$true;physicalInputVerified=$false;elapsedMs=$wait.ElapsedMilliseconds}
    $summary|ConvertTo-Json -Compress|Write-Output
    $summary|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $out 'Luma-Windows-Hybrid-Actual-Proof.json') -Encoding UTF8
}finally{
    try{Safe-Trace|ForEach-Object {Write-Output "hybrid-stage: $_"}}catch{}
    if($null -ne $process){Close-Owned $process}
    if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force}
}
