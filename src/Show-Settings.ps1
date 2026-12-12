#Requires -Version 5.1
<#
.SYNOPSIS
    Shows the settings window (FFmpeg ▸ Settings…, Installed apps ▸ Modify).

.DESCRIPTION
    Started by FFmpegContextMenu.exe -Settings without a console window.
    Saves settings.json; a new language also rewrites the menu entries.
#>
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FFmpegContextMenu.psm1') -Force
$installRoot = Split-Path -Parent $PSScriptRoot
$language = Resolve-Language -InstallRoot $installRoot
Set-Language $language

# One settings window at a time.
$mutex = New-Object System.Threading.Mutex($false, 'Local\FFmpegContextMenu-Settings')
if (-not $mutex.WaitOne(0)) { exit 0 }
try {
    $result = Show-SettingsDialog -Settings (Get-Settings -InstallRoot $installRoot) -Language $language
    if (-not $result) { exit 0 }
    Save-Settings -InstallRoot $installRoot -Settings $result.Settings
    if ($result.Language -ne $language) {
        [System.IO.File]::WriteAllText((Join-Path $installRoot 'language.txt'), $result.Language)
        Set-Language $result.Language
        Register-ContextMenu -InstallRoot $installRoot
    }
}
catch {
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show((Get-Text 'Settings.Failed' @($_.Exception.Message)), (Get-Text 'App.Name'), 'OK', 'Error')
    exit 1
}
finally {
    $mutex.ReleaseMutex()
}
