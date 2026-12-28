#requires -Version 5.1
[CmdletBinding()]
param(
    [string] $ProjectRoot = (Join-Path $PSScriptRoot '../..'),
    [string] $OutputDirectory = '',
    [switch] $ResolveDependencies,
    [switch] $SkipTests,
    [switch] $V6Preview,
    [switch] $HybridPreview
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($HybridPreview -and !$V6Preview) { throw 'Hybrid preview requires the progressive V6 reader.' }
if ($V6Preview -and ($env:GITHUB_ACTIONS -ne 'true' -or $env:GITHUB_REF -ne 'refs/heads/native/windows-reader-controls-20261228')) { throw 'V6 preview build is restricted to its isolated hosted branch.' }
function Invoke-Checked ([string] $Program, [string[]] $ArgList) {
    & $Program @ArgList
    if ($LASTEXITCODE -ne 0) { throw "$Program exited with code $LASTEXITCODE" }
}
if ($env:OS -ne 'Windows_NT') { throw 'Build this target on Windows 10/11 x64 with Visual Studio Desktop development with C++.' }
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$projectName = 'luma_book_reader_native'
$flutterVersion = '3.50.4'
$revision = 'fd84ba6db81a704a5cc59ea539c3ecc244c930b3'
if (!(Test-Path -LiteralPath "$root/lib/main.dart") -or
    !(Select-String -LiteralPath "$root/pubspec.yaml" -Pattern '^name:\s*luma_book_reader_native\s*$' -Quiet)) {
    throw 'Choose the integrated Luma Flutter application root, not the website or only the platform overlay.'
}
if (!$ResolveDependencies -and !(Test-Path -LiteralPath "$root/pubspec.lock")) {
    throw 'A committed pubspec.lock is required. For a development checkout only, run with -ResolveDependencies once and retain that lockfile.'
}
$flutter = (Get-Command 'flutter' -ErrorAction Stop).Source
$json = & $flutter --version --machine
if ($LASTEXITCODE -ne 0) { throw 'Flutter toolchain unavailable.' }
$v = ($json -join "`n") | ConvertFrom-Json
if ($v.frameworkVersion -ne $flutterVersion -or $v.frameworkRevision -ne $revision) {
    throw "Expected Flutter $flutterVersion exact revision $revision. Found $($v.frameworkVersion) $($v.frameworkRevision)."
}
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'dist/windows' }
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$dist = (Resolve-Path -LiteralPath $OutputDirectory).Path
Push-Location $root
try {
    if (!(Test-Path -LiteralPath "$root/windows")) {
        # Refuse to overwrite an existing Windows runner. The temp directory is
        # ours alone, so removal can never remove any user-selected project.
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('luma-runner-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-Checked $flutter @('create','--no-pub','--platforms=windows','--org','com.centurykoshi','--project-name',$projectName,$temp)
            $python = (Get-Command 'python' -ErrorAction Stop).Source
            Invoke-Checked $python @("$PSScriptRoot/configure_runner.py", "$temp/windows")
            Invoke-Checked $python @("$PSScriptRoot/auth/install_auth_runner.py", "$temp/windows")
            if (Test-Path -LiteralPath "$root/windows") { throw 'Runner appeared during preparation; stopping.' }
            Copy-Item -LiteralPath "$temp/windows" -Destination "$root/windows" -Recurse
        } finally {
            if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
        }
    } elseif (!(Test-Path -LiteralPath "$root/windows/runner/main.cpp") -or
              !(Select-String -LiteralPath "$root/windows/runner/main.cpp" -SimpleMatch 'window.Create(L"Luma Book Reader",' -Quiet)) {
        throw 'Unrecognized pre-existing Windows runner. No changes made. Use a fresh copy of the native source or configure the generated runner explicitly.'
    }
    $python = (Get-Command 'python' -ErrorAction Stop).Source
    Invoke-Checked $python @("$PSScriptRoot/auth/install_auth_runner.py", "$root/windows")
    Invoke-Checked $python @("$PSScriptRoot/chrome/install_window_chrome.py", "$root/windows")
    Invoke-Checked $python @('-B','-m','unittest','discover','-s',"$PSScriptRoot/chrome",'-p','test_install_window_chrome.py')
    Invoke-Checked $python @('-B','-m','unittest','discover','-s',"$PSScriptRoot/auth",'-p','test_install_auth.py')
    $pub = @('pub','get')
    if (!$ResolveDependencies) { $pub += '--enforce-lockfile' }
    Invoke-Checked $flutter $pub
    if (!$SkipTests) { Invoke-Checked $flutter @('test','--no-pub') }
    $buildArgs = @('build','windows','--release','--no-pub')
    if ($V6Preview) { $buildArgs += '--dart-define=LUMA_PDF_V6_PREVIEW=true' }
    if ($HybridPreview) { $buildArgs += '--dart-define=LUMA_PDF_HYBRID1_ENABLED=true' }
    Invoke-Checked $flutter $buildArgs
    $release = Join-Path $root 'build/windows/x64/runner/Release'
    $python = (Get-Command 'python' -ErrorAction Stop).Source
    Invoke-Checked $python @("$PSScriptRoot/verify_bundle.py", $release)
    Invoke-Checked $python @("$PSScriptRoot/verify_dictionary.py", "$release/data/flutter_assets", "$root/test/fixtures/native_sample/dictionary-shards.sha256")
    foreach ($required in @("$projectName.exe", 'flutter_windows.dll','data/app.so','data/icudtl.dat','data/flutter_assets')) {
        if (!(Test-Path -LiteralPath (Join-Path $release $required))) { throw "Incomplete Windows bundle: missing $required" }
    }
    $zip = Join-Path $dist 'Luma-Book-Reader-Windows-x64.zip'
    $tmpZip = Join-Path $dist ('luma-bundle-' + [guid]::NewGuid().ToString('N') + '.zip')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try {
        [IO.Compression.ZipFile]::CreateFromDirectory($release,$tmpZip,[IO.Compression.CompressionLevel]::Optimal,$false)
        $z = [IO.Compression.ZipFile]::OpenRead($tmpZip)
        try {
            if (!($z.Entries | Where-Object { $_.FullName -eq "$projectName.exe" -and $_.Length -gt 0 })) {
                throw 'Zip did not include application executable.'
            }
        } finally { $z.Dispose() }
        Move-Item -LiteralPath $tmpZip -Destination $zip -Force
    } finally { if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force } }
    $hash=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$zip.sha256",("$hash  "+[IO.Path]::GetFileName($zip)+"`n"))
    Write-Output "Built complete private test bundle: $zip"
    Write-Output "SHA256 $hash"
} finally { Pop-Location }
