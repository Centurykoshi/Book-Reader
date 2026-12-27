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
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $bookArgs=@()
    foreach($file in $BookPath){
        $resolved=(Resolve-Path -LiteralPath $file).Path
        if ([IO.Path]::GetExtension($resolved) -notin @('.pdf','.epub')) { throw 'Unsupported smoke book fixture' }
        $bookArgs+=('"' + $resolved + '"')
    }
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
    if($bookArgs.Count -gt 0){Start-Sleep -Seconds 8}else{Start-Sleep -Seconds 2}
    $process.Refresh()
    if ($process.HasExited -or !$process.Responding) { throw 'Luma stopped responding after first window.' }
    [ordered]@{ test='native Windows ZIP top-level launch'; title=$process.MainWindowTitle; windowObservedMs=$ms;
       processWorkingSetBytes=$process.WorkingSet64; zipBytes=(Get-Item -LiteralPath $zip).Length;
       unpackedBytes=(Get-ChildItem -LiteralPath $root -File -Recurse | Measure-Object -Property Length -Sum).Sum;
       scope='Windows CI process startup and real client screenshot; native local import args passed when specified, no asserted PDF/EPUB rendering or user-device performance.' } | ConvertTo-Json
    try {
        & "$PSScriptRoot/capture_window.ps1" -Process $process -Output (Join-Path ([IO.Path]::GetDirectoryName($zip)) 'Luma-Windows-Actual-Shell.png')
    } catch {
        Write-Warning "Actual window screenshot unavailable: $_. The native startup test itself succeeded."
    }
} finally {
    if ($null -ne $process -and !$process.HasExited) { Stop-Process -Id $process.Id -Force; $process.WaitForExit() }
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
