#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BundleZip,[string[]]$BookPath=@())
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT') { throw 'This native smoke test must run on Windows.' }
$zip=(Resolve-Path -LiteralPath $BundleZip).Path
$root=Join-Path ([IO.Path]::GetTempPath()) ('luma-zip-smoke-'+[guid]::NewGuid().ToString('N'))
$process=$null
try {
    # Unpack our own CI output, not a user-provided archive.
    Expand-Archive -LiteralPath $zip -DestinationPath $root
    $app=Join-Path $root 'luma_book_reader_native.exe'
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
        $rawPath=Join-Path $smokeAppData "books/$raw.pdf"
        if((Test-Path -LiteralPath $receiptPath) -or (Test-Path -LiteralPath $epubPath) -or (Test-Path -LiteralPath $rawPath)){
            throw 'Synthetic source or receipt already exists; use a fresh hosted runner, never delete prior files.'
        }
    }
    $startedMs=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $sw=[Diagnostics.Stopwatch]::StartNew()
    if($bookArgs.Count -gt 0) { $process=Start-Process -FilePath $app -WorkingDirectory $root -ArgumentList $bookArgs -PassThru }
    else { $process=Start-Process -FilePath $app -WorkingDirectory $root -PassThru }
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
        do {
            Start-Sleep -Milliseconds 500
            $process.Refresh()
            if($process.HasExited -or !$process.Responding){throw 'Native application stopped before PDF conversion receipt.'}
            if(Test-Path -LiteralPath $receiptPath){break}
        } while($sw.Elapsed.TotalSeconds -lt 90)
        if(!(Test-Path -LiteralPath $receiptPath)){throw 'No genuine prose-dialogue-v3 conversion receipt within 90 seconds; do not advertise a successful native EPUB conversion.'}
        $python=(Get-Command 'python' -ErrorAction Stop).Source
        & $python "$PSScriptRoot/verify_conversion_smoke.py" $smokeAppData $firstFixture $startedMs
        if($LASTEXITCODE -ne 0){throw 'Native PDF-to-EPUB artifact verification failed.'}
        # Give the actual converted-EPUB view time to mount before screen capture.
        Start-Sleep -Seconds 5
    } elseif($bookArgs.Count -gt 0){Start-Sleep -Seconds 8}else{Start-Sleep -Seconds 2}
    $process.Refresh()
    if ($process.HasExited -or !$process.Responding) { throw 'Luma stopped responding after first window.' }
    [ordered]@{ test='native Windows ZIP top-level launch'; title=$process.MainWindowTitle; windowObservedMs=$ms;
       processWorkingSetBytes=$process.WorkingSet64; zipBytes=(Get-Item -LiteralPath $zip).Length;
       unpackedBytes=(Get-ChildItem -LiteralPath $root -File -Recurse | Measure-Object -Property Length -Sum).Sum;
       pdfConversionVerified=[bool]$conversionGate; scope='Windows CI process startup and, when requested by the first synthetic PDF, actual fresh derived EPUB bytes/identity/receipt. Screenshot requires independent visual review; no user-device performance claim.' } | ConvertTo-Json
    try {
        & "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path ([IO.Path]::GetDirectoryName($zip)) 'Luma-Windows-Actual-Shell.png')
    } catch {
        Write-Warning "Actual window screenshot unavailable: $_. The native startup test itself succeeded."
    }
} finally {
    if ($null -ne $process -and !$process.HasExited) { Stop-Process -Id $process.Id -Force; $process.WaitForExit() }
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
