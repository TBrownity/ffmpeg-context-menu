#Requires -Version 5.1
<#
.SYNOPSIS
    Removes the FFmpeg context menu completely (menu entries, "Send to"
    shortcut, program files including the downloaded FFmpeg).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Windows only.' }

Import-Module (Join-Path $PSScriptRoot 'FFmpegContextMenu.psm1') -Force
$root = Join-Path $env:LOCALAPPDATA 'FFmpegContextMenu'
Set-Language (Resolve-Language -InstallRoot $root)

Write-Host (Get-Text 'Uninstall.Title') -ForegroundColor Cyan

try {
    # Check first, then change: running programs cannot be deleted, and a
    # half-done uninstall could not be repeated from "Installed apps".
    if (Test-Path -LiteralPath $root) {
        $busy = @(Wait-InstallIdle -InstallRoot $root)
        if ($busy.Count -gt 0) { throw (Get-Text 'Uninstall.Busy' @($root, ($busy -join ', '))) }
    }

    Remove-RegistryEntries
    Write-Host (Get-Text 'Uninstall.MenuRemoved')

    $sendTo = [Environment]::GetFolderPath('SendTo')
    foreach ($name in Get-SendToShortcutNames) {
        Remove-Item -LiteralPath (Join-Path $sendTo $name) -Force -ErrorAction SilentlyContinue
    }
    Write-Host (Get-Text 'Uninstall.SendToRemoved')

    Remove-Item -LiteralPath (Join-Path ([System.IO.Path]::GetTempPath()) 'FFmpegContextMenu') -Recurse -Force -ErrorAction SilentlyContinue

    # This script may live in $root itself; PowerShell has already read it.
    Set-Location ([System.IO.Path]::GetTempPath())
    if (Test-Path -LiteralPath $root) {
        Remove-Item -LiteralPath $root -Recurse -Force
        Write-Host (Get-Text 'Uninstall.Deleted' @($root))
    }
}
catch {
    # Started from "Installed apps", the window would close immediately otherwise.
    Write-Host ''
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host (Get-Text 'Common.PressKey')
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    exit 1
}

Write-Host (Get-Text 'Common.Done') -ForegroundColor Green
Start-Sleep -Seconds 2
