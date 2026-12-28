#requires -Version 5.1
# Exact GitHub-hosted synthetic reader only; actual Flutter accessibility
# controls, no JavaScript injection or global desktop/process search.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][int]$ProcessId,
    [Parameter(Mandatory)][long]$WindowHandle,
    [Parameter(Mandatory)][string]$AppPath,
    [Parameter(Mandatory)][ValidateSet('next','previous')][string]$Direction
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Fail([string]$stage){Write-Output $stage;exit 2}
if($env:GITHUB_ACTIONS -ne 'true' -or $env:OS -ne 'Windows_NT'){Fail 'uia-wrong-window'}
try{
    $p=Get-Process -Id $ProcessId -ErrorAction Stop
    $p.Refresh()
    if($p.HasExited -or $p.MainWindowTitle -cne 'Luma Book Reader' -or
       $p.MainWindowHandle.ToInt64() -ne $WindowHandle -or
       ![string]::Equals([IO.Path]::GetFullPath($p.MainModule.FileName),[IO.Path]::GetFullPath($AppPath),[StringComparison]::OrdinalIgnoreCase)){
       Fail 'uia-wrong-window'
    }
    $info=(Get-Item -LiteralPath $AppPath).VersionInfo
    if($info.CompanyName -cne 'com.centurykoshi' -or $info.ProductName -cne 'Luma Book Reader'){Fail 'uia-wrong-window'}
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaOwnedAutomation {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
'@
    if([LumaOwnedAutomation]::GetForegroundWindow().ToInt64() -ne $WindowHandle){Fail 'uia-wrong-window'}
}catch{Fail 'uia-wrong-window'}
try{
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $root=[System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]$WindowHandle)
    if($null -eq $root -or $root.Current.ProcessId -ne $ProcessId){Fail 'uia-wrong-window'}
}catch{Fail 'uia-assembly-unavailable'}
Write-Output 'uia-ready'
function Own-Window {
    $p.Refresh()
    return !$p.HasExited -and $p.MainWindowHandle.ToInt64() -eq $WindowHandle -and
      [LumaOwnedAutomation]::GetForegroundWindow().ToInt64() -eq $WindowHandle
}
function Find-OwnedButton([string]$Name) {
    if(!(Own-Window)){return $null}
    $condition=[System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::NameProperty,$Name)
    $found=$root.FindAll([System.Windows.Automation.TreeScope]::Descendants,$condition)
    $candidates=@{}
    foreach($candidate in $found){
        $element=$candidate
        # Flutter may expose the visible button label as a child text node.
        # Follow only its own control ancestors, never a foreign process.
        for($depth=0;$depth -lt 5 -and $null -ne $element;$depth++){
            try {
                if($element.Current.ProcessId -ne $ProcessId){break}
                if($element.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and
                    $element.Current.IsEnabled -and !$element.Current.IsOffscreen){
                    $pattern=$null
                    if($element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){
                        $id=($element.GetRuntimeId() -join ',')
                        if(!$candidates.ContainsKey($id)){$candidates.Add($id,$pattern)}
                        break
                    }
                }
                $element=[System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($element)
            }catch{break}
        }
    }
    if($candidates.Count -ne 1){return $null}
    return @($candidates.Values)[0]
}
function Wait-Button([string]$Name){
    $clock=[Diagnostics.Stopwatch]::StartNew()
    do{
        $pattern=Find-OwnedButton $Name
        if($null -ne $pattern){return $pattern}
        if(!(Own-Window)){return $null}
        Start-Sleep -Milliseconds 200
    }while($clock.Elapsed.TotalSeconds -lt 5)
    return $null
}
# The exact two-chapter fixture's current chapter is the existing native
# EPUB position button. That opens the actual Go to position dialog, where
# the user-visible Next and Previous buttons call normal native navigation.
$chapter=if($Direction -eq 'next'){'The sill'}else{'The lamp'}
$action=if($Direction -eq 'next'){'Next'}else{'Previous'}
try{
    $position=Wait-Button $chapter
    if($null -eq $position){Fail 'uia-position-unavailable'}
    if(!(Own-Window)){Fail 'uia-wrong-window'}
    $position.Invoke()
    Write-Output 'uia-position-invoked'
    $button=Wait-Button $action
    if($null -eq $button){Fail 'uia-action-unavailable'}
    if(!(Own-Window)){Fail 'uia-wrong-window'}
    $button.Invoke()
    Write-Output ("uia-"+$Direction+"-invoked")
    exit 0
}catch{Fail 'uia-invoke-failed'}
