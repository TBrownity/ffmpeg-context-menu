#Requires -Version 5.1
<#
.SYNOPSIS
    Installs the FFmpeg context menu for the current user (no admin rights).

.PARAMETER Language
    Menu language: en, de, or auto (Windows display language; default).

.PARAMETER SkipFFmpegDownload
    Do not download FFmpeg; ffmpeg from PATH is used instead.

.PARAMETER UpdateFFmpeg
    Download FFmpeg even if it is already installed or found in PATH.
#>
[CmdletBinding()]
param(
    [string]$Language = 'auto',
    [switch]$SkipFFmpegDownload,
    [switch]$UpdateFFmpeg
)

$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'The FFmpeg context menu can only be installed on Windows.' }

$version = '1.3.0'
$source = $PSScriptRoot
Import-Module (Join-Path $source 'FFmpegContextMenu.psm1') -Force
$menuLanguage = Resolve-Language -Language $Language
Set-Language $menuLanguage

$root = Join-Path $env:LOCALAPPDATA 'FFmpegContextMenu'
$scripts = Join-Path $root 'scripts'
$bin = Join-Path $root 'bin'
$launcher = Join-Path $root 'FFmpegContextMenu.exe'
$icons = Join-Path $root 'icons'

Write-Host (Get-Text 'Install.Title' @($version, $root)) -ForegroundColor Cyan
Write-Host (Get-Text 'Install.Language' @($menuLanguage))

if (Test-Path -LiteralPath $root) {
    $busy = @(Wait-InstallIdle -InstallRoot $root)
    if ($busy.Count -gt 0) { throw (Get-Text 'Install.Busy' @($root, ($busy -join ', '))) }
}

# 1. Copy scripts and translations; remember the language for the job window.
Write-Host (Get-Text 'Install.StepScripts')
New-Item -ItemType Directory -Path (Join-Path $scripts 'i18n') -Force | Out-Null
$files = @('FFmpegContextMenu.psm1', 'Start-FFmpegJob.ps1', 'Show-Settings.ps1', 'Uninstall.ps1') +
    @(Get-SupportedLanguage | ForEach-Object { "i18n\$_.psd1" })
foreach ($file in $files) {
    $target = Join-Path $scripts $file
    Copy-Item -LiteralPath (Join-Path $source $file) -Destination $target -Force
    Unblock-File -LiteralPath $target
}
[System.IO.File]::WriteAllText((Join-Path $root 'language.txt'), $menuLanguage)
Initialize-SettingsFile -InstallRoot $root

# 2. Draw the menu icons, then compile the launcher with the FFmpeg icon
#    (csc.exe ships with .NET Framework 4.x, part of Windows 10/11).
Write-Host (Get-Text 'Install.StepLauncher')
Remove-Item -LiteralPath $icons -Recurse -Force -ErrorAction SilentlyContinue
try { $haveIcons = New-MenuIcons -Folder $icons }
catch {
    Write-Warning $_.Exception.Message
    $haveIcons = $false
}
if (-not $haveIcons) { Write-Host (Get-Text 'Install.NoIcons') }
elseif (Install-FFmpegLogo -Folder $icons) { Write-Host (Get-Text 'Install.Logo') }
else { Write-Host (Get-Text 'Install.NoLogo') }
$csc = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $csc) { throw (Get-Text 'Install.CscMissing') }
$cscArguments = @('/nologo', '/target:winexe', '/optimize+', "/out:$launcher")
if ($haveIcons) {
    $programIcon = Join-Path $icons 'ffmpeg-logo.ico'
    if (-not (Test-Path -LiteralPath $programIcon)) { $programIcon = Join-Path $icons 'ffmpeg.ico' }
    $cscArguments += "/win32icon:$programIcon"
}
& $csc @cscArguments (Join-Path $source 'launcher\Launcher.cs')
if ($LASTEXITCODE -ne 0) { throw (Get-Text 'Install.CscFailed' @($LASTEXITCODE)) }

# 3. FFmpeg
Write-Host (Get-Text 'Install.StepFFmpeg')
$haveFFmpeg = Test-Path -LiteralPath (Join-Path $bin 'ffmpeg.exe')
# The jobs need both tools; a PATH installation (winget, Chocolatey, ...) only counts when both are there.
$pathFFmpeg = Find-FFmpegTool -Name 'ffmpeg'
$havePathTools = $pathFFmpeg -and (Find-FFmpegTool -Name 'ffprobe')
if ($SkipFFmpegDownload) {
    Write-Host (Get-Text 'Install.SkipDownload')
}
elseif ($haveFFmpeg -and -not $UpdateFFmpeg) {
    Write-Host (Get-Text 'Install.AlreadyPresent')
}
elseif ($havePathTools -and -not $UpdateFFmpeg) {
    Write-Host (Get-Text 'Install.FoundInPath' @($pathFFmpeg))
}
else {
    try {
        $build = Install-FFmpegBuild -Destination $bin
        Write-Host (Get-Text 'Install.FFmpegInstalled' @($build.Name))
    }
    catch {
        if ($haveFFmpeg -or (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
            Write-Warning (Get-Text 'Install.DownloadFailedKeep' @($_.Exception.Message))
        }
        else {
            throw ((Get-Text 'Install.DownloadFailed' @($_.Exception.Message)) + "`n" + (Get-Text 'Install.DownloadAlternative' @($bin)))
        }
    }
}
if (-not (Find-FFmpegTool -Name 'ffmpeg' -InstallRoot $root)) {
    Write-Warning (Get-Text 'Install.NoFFmpeg' @($bin))
}

# 4. Context menu and "Send to" (old entries are removed first)
Write-Host (Get-Text 'Install.StepRegistry' @(Get-Text 'SendTo.Name'))
Remove-RegistryEntries
Register-ContextMenu -InstallRoot $root

$uninstall = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-UninstallRegistryKey))
try {
    $uninstall.SetValue('DisplayName', (Get-Text 'App.Name'))
    $uninstall.SetValue('DisplayVersion', $version)
    $uninstall.SetValue('DisplayIcon', $launcher)
    $uninstall.SetValue('Publisher', (Get-Text 'App.Name'))
    $uninstall.SetValue('InstallLocation', $root)
    $uninstall.SetValue('UninstallString', ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $scripts 'Uninstall.ps1')))
    # "Modify" opens the settings window.
    $uninstall.SetValue('ModifyPath', ('"{0}" -Settings' -f $launcher))
    $uninstall.SetValue('NoRepair', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
}
finally { $uninstall.Close() }

Write-Host ''
Write-Host (Get-Text 'Install.Done') -ForegroundColor Green
Write-Host (Get-Text 'Install.Windows11')
Write-Host (Get-Text 'Install.Settings' @(Join-Path $root 'settings.json'))
