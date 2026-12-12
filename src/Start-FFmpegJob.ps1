#Requires -Version 5.1
<#
.SYNOPSIS
    Runs an FFmpeg action for the collected files in one console window.

.DESCRIPTION
    Called by the launcher FFmpegContextMenu.exe with -JobFile. Can also be
    called directly, e.g. by a future native Explorer extension:

        Start-FFmpegJob.ps1 -Action convert-mp4 -Path a.mov, b.avi
        Start-FFmpegJob.ps1 -Action scale-720 -Folder -Path D:\Videos
        Start-FFmpegJob.ps1 -Action scale-custom -Path a.mov -Options @{ Resolution = '1600x900'; Quality = 'medium' }
        Start-FFmpegJob.ps1 -Action compress-target -Path a.mov -Options @{ Mode = 'Size'; Value = 25 }
        Start-FFmpegJob.ps1 -Action image-custom -Path a.jpg -Options @{ Size = '1600x900' }
#>
[CmdletBinding(DefaultParameterSetName = 'Job')]
param(
    [Parameter(ParameterSetName = 'Job', Mandatory)]
    [string]$JobFile,

    [Parameter(ParameterSetName = 'Direct', Mandatory)]
    [string]$Action,

    [Parameter(ParameterSetName = 'Direct')]
    [switch]$Folder,

    [Parameter(ParameterSetName = 'Direct', Mandatory, ValueFromRemainingArguments)]
    [string[]]$Path,

    # en, de or auto (language.txt of the installation, else Windows display language).
    [string]$Language = 'auto',

    # Do not wait for a key press or close with a delay (for tests).
    [switch]$NoPause,

    # Options instead of a dialog, e.g. trim: @{ Start = 5; End = 12; Fast = $false }
    [hashtable]$Options
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'FFmpegContextMenu.psm1') -Force
$installRoot = Split-Path -Parent $PSScriptRoot
Set-Language (Resolve-Language -Language $Language -InstallRoot $installRoot)
$settings = Get-Settings -InstallRoot $installRoot

function Write-Status([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }

function Exit-Job([int]$Failures) {
    # Full success closes the window at once; failures, warnings and skipped
    # files keep it open until a key is pressed (always with KeepWindowOpen).
    if ($NoPause) { return }
    if ($Failures -eq 0 -and $script:Warnings -eq 0 -and $script:SkippedCount -eq 0 -and -not $settings.KeepWindowOpen) { return }
    Write-Host ''
    # Keys pressed while FFmpeg was running must not close the window.
    try { while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) } } catch { }
    Write-Host (Get-Text 'Common.PressKey')
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}

function Invoke-FFmpegProcess([string]$FFmpeg, [string[]]$Arguments, [string]$Output) {
    # Returns $true on success; deletes half-written output.
    & $FFmpeg @Arguments
    $exitCode = $LASTEXITCODE
    if ($exitCode -eq 0 -and (Test-Path -LiteralPath $Output)) { return $true }
    if (Test-Path -LiteralPath $Output) { Remove-Item -LiteralPath $Output -Force -ErrorAction SilentlyContinue }
    Write-Status ('  ' + (Get-Text 'Job.FFmpegFailed' @($exitCode))) 'Red'
    return $false
}

function Write-Ok([System.Diagnostics.Stopwatch]$Clock) {
    Write-Status ('  ' + (Get-Text 'Job.Ok' @($Clock.Elapsed.TotalSeconds))) 'Green'
}

$failures = 0
$script:Warnings = 0   # keeps the window open without counting as a failure
$script:SkippedCount = 0    # skipped files (not cancelled ones) keep it open, too
try {
    if ($PSCmdlet.ParameterSetName -eq 'Job') {
        $job = Read-JobFile -Path $JobFile
        $actionId = $job.Action
        $items = $job.Items
    }
    else {
        $actionId = $Action
        $items = @($Path | ForEach-Object { [pscustomobject]@{ Path = $_; Folder = [bool]$Folder } })
    }

    $definition = Get-FFmpegAction $actionId
    $title = "FFmpeg – " + $definition.Label.TrimEnd([char]0x2026)
    try { $Host.UI.RawUI.WindowTitle = $title } catch { }
    Write-Status $title 'Cyan'
    Write-Host ''

    $ffmpeg = Find-FFmpegTool -Name 'ffmpeg' -InstallRoot $installRoot
    if (-not $ffmpeg) { throw (Get-Text 'Error.FFmpegNotFound') }
    $ffprobe = Find-FFmpegTool -Name 'ffprobe' -InstallRoot $installRoot

    $files = @(Resolve-InputFiles -Action $definition -Items $items)
    $todo = @($files | Where-Object { -not $_.SkipReason })
    foreach ($skipped in $files | Where-Object { $_.SkipReason }) {
        $script:SkippedCount++
        Write-Status (Get-Text 'Job.Skipped' @([System.IO.Path]::GetFileName($skipped.Path), $skipped.SkipReason)) 'DarkGray'
    }
    if ($todo.Count -eq 0) {
        Write-Status (Get-Text 'Job.NoFiles') 'Yellow'
        $failures = 1
        return
    }

    if ($actionId -eq 'merge') {
        $paths = [string[]]@($todo | ForEach-Object { $_.Path })
        $media = @($paths | ForEach-Object { Get-MediaInfo -FFprobe $ffprobe -Path $_ })
        $listFile = Join-Path ([System.IO.Path]::GetTempPath()) ("FFmpegContextMenu-concat-" + [guid]::NewGuid().ToString('N') + '.txt')
        try {
            $outputDirectory = Get-OutputDirectory -InputPath $paths[0] -Settings $settings
            if ($outputDirectory) { [void][System.IO.Directory]::CreateDirectory($outputDirectory) }
            $plan = Get-MergePlan -Paths $paths -Media $media -ListFile $listFile -OutputDirectory $outputDirectory
            if ($plan.ListLines.Count -gt 0) {
                [System.IO.File]::WriteAllLines($listFile, [string[]]$plan.ListLines, (New-Object System.Text.UTF8Encoding $false))
            }
            Write-Status (Get-Text 'Job.Merging' @($paths.Count, (Get-Text "Merge.$($plan.Mode)"), [System.IO.Path]::GetFileName($plan.Output))) 'White'
            foreach ($p in $paths) { Write-Status "  $([System.IO.Path]::GetFileName($p))" 'DarkGray' }
            $clock = [System.Diagnostics.Stopwatch]::StartNew()
            if (Invoke-FFmpegProcess -FFmpeg $ffmpeg -Arguments $plan.Arguments -Output $plan.Output) { Write-Ok $clock }
            else { $failures = 1 }
        }
        finally {
            Remove-Item -LiteralPath $listFile -Force -ErrorAction SilentlyContinue
        }
        return
    }

    # Options asked once for the whole run (custom resolution, target size,
    # custom picture size).
    $runOptions = $Options
    if ($definition.Options -eq 'Batch' -and -not $runOptions) {
        if ($actionId -eq 'compress-target') { $runOptions = Show-TargetDialog -FileCount $todo.Count }
        elseif ($actionId -eq 'image-custom') { $runOptions = Show-ImageSizeDialog -FileCount $todo.Count }
        else { $runOptions = Show-ScaleDialog -FileCount $todo.Count }
        if (-not $runOptions) {
            Write-Status (Get-Text 'Job.Cancelled') 'Yellow'
            return
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    $index = 0
    foreach ($file in $todo) {
        $index++
        $name = [System.IO.Path]::GetFileName($file.Path)
        $media = Get-MediaInfo -FFprobe $ffprobe -Path $file.Path
        $status = 'Ok'
        $reason = $null
        try {
            if ($definition.NeedsAudio -and $media -and -not $media.Audio) {
                $status = 'Skipped'; $reason = Get-Text 'Skip.NoAudio'
                continue
            }
            if ($definition.Inputs -eq 'Video' -and $media -and -not $media.Video) {
                $status = 'Skipped'; $reason = Get-Text 'Skip.NoVideo'
                continue
            }

            $fileOptions = $runOptions
            if ($definition.Options -eq 'PerFile' -and -not $fileOptions) {
                $duration = $null
                if ($media) { $duration = $media.Duration }
                $fileOptions = Show-TrimDialog -FileName $name -Duration $duration
                if (-not $fileOptions) {
                    $status = 'Skipped'; $reason = Get-Text 'Skip.Cancelled'
                    continue
                }
            }

            $extension = Get-OutputExtension -Action $definition -InputPath $file.Path -Options $fileOptions
            $suffix = Get-OutputSuffix -Action $definition -Options $fileOptions
            $outputDirectory = Get-OutputDirectory -InputPath $file.Path -Settings $settings
            if ($outputDirectory) { [void][System.IO.Directory]::CreateDirectory($outputDirectory) }
            $output = Get-OutputPath -InputPath $file.Path -Suffix $suffix -Extension $extension -Directory $outputDirectory
            Write-Status ("[{0}/{1}] {2} -> {3}" -f $index, $todo.Count, $name, [System.IO.Path]::GetFileName($output)) 'White'

            $passLog = Join-Path ([System.IO.Path]::GetTempPath()) ('FFmpegContextMenu-pass-' + [guid]::NewGuid().ToString('N'))
            try {
                $passes = @(Get-FFmpegPasses -ActionId $actionId -InputPath $file.Path -OutputPath $output -Media $media -Options $fileOptions -PassLogFile $passLog -Settings $settings)
                $clock = [System.Diagnostics.Stopwatch]::StartNew()
                for ($pass = 0; $pass -lt $passes.Count -and $status -eq 'Ok'; $pass++) {
                    if ($passes.Count -gt 1) { Write-Status (Get-Text 'Job.Pass' @(($pass + 1), $passes.Count)) 'DarkGray' }
                    if ($pass -lt $passes.Count - 1) {
                        # Analysis pass: writes statistics only, no output file.
                        & $ffmpeg @($passes[$pass].Arguments)
                        if ($LASTEXITCODE -ne 0) {
                            Write-Status ('  ' + (Get-Text 'Job.FFmpegFailed' @($LASTEXITCODE))) 'Red'
                            $status = 'Failed'
                        }
                    }
                    elseif (-not (Invoke-FFmpegProcess -FFmpeg $ffmpeg -Arguments $passes[$pass].Arguments -Output $output)) { $status = 'Failed' }
                }

                # A target size is a promise: if the encoder overshot, repeat the
                # last pass with a lower bitrate (the pass-1 statistics stay valid).
                if ($status -eq 'Ok' -and $actionId -eq 'compress-target' -and $fileOptions.Mode -eq 'Size') {
                    $limit = [double]$fileOptions.Value * 1000000
                    $scale = 1.0
                    $previous = $null
                    for ($retry = 1; $retry -le 3 -and $status -eq 'Ok'; $retry++) {
                        $size = (Get-Item -LiteralPath $output).Length
                        if ($size -le $limit) { break }
                        Write-Status ('  ' + (Get-Text 'Job.TooLarge' @(($size / 1000000).ToString('0.##')))) 'Yellow'
                        # How strongly did the size follow the last bitrate change?
                        # Very noisy video reacts weakly, so it needs a bigger step.
                        $response = 1.0
                        if ($previous -and $previous.Size -gt $size) {
                            $response = [Math]::Log($previous.Size / $size) / [Math]::Log($previous.Scale / $scale)
                            $response = [Math]::Min(1.0, [Math]::Max(0.25, $response))
                        }
                        $previous = @{ Size = $size; Scale = $scale }
                        $scale = $scale * [Math]::Pow($limit * 0.97 / $size, 1.0 / $response)
                        Remove-Item -LiteralPath $output -Force
                        $passes = @(Get-FFmpegPasses -ActionId $actionId -InputPath $file.Path -OutputPath $output -Media $media -Options $fileOptions -PassLogFile $passLog -BitrateScale $scale -Settings $settings)
                        if (-not (Invoke-FFmpegProcess -FFmpeg $ffmpeg -Arguments $passes[-1].Arguments -Output $output)) { $status = 'Failed' }
                    }
                    if ($status -eq 'Ok' -and (Get-Item -LiteralPath $output).Length -gt $limit) {
                        Write-Status ('  ' + (Get-Text 'Job.StillTooLarge')) 'Yellow'
                        $script:Warnings++
                    }
                }
                if ($status -eq 'Ok') { Write-Ok $clock }
            }
            finally {
                $passDirectory = [System.IO.Path]::GetDirectoryName($passLog)
                foreach ($statistics in [System.IO.Directory]::GetFiles($passDirectory, [System.IO.Path]::GetFileName($passLog) + '*')) {
                    Remove-Item -LiteralPath $statistics -Force -ErrorAction SilentlyContinue
                }
            }
        }
        catch {
            $status = 'Failed'
            Write-Status "  $($_.Exception.Message)" 'Red'
        }
        finally {
            if ($status -eq 'Skipped') {
                if ($reason -ne (Get-Text 'Skip.Cancelled')) { $script:SkippedCount++ }
                Write-Status ("[{0}/{1}] {2}" -f $index, $todo.Count, (Get-Text 'Job.Skipped' @($name, $reason))) 'DarkGray'
            }
            $results.Add([pscustomobject]@{ Name = $name; Status = $status })
        }
    }

    $failed = @($results | Where-Object { $_.Status -eq 'Failed' })
    $succeeded = @($results | Where-Object { $_.Status -eq 'Ok' })
    $failures = $failed.Count
    if ($results.Count -gt 1) {
        Write-Host ''
        Write-Status (Get-Text 'Job.Summary' @($succeeded.Count, $failed.Count, ($results.Count - $succeeded.Count - $failed.Count))) 'Cyan'
        foreach ($result in $failed) { Write-Status ('  ' + (Get-Text 'Job.Failed' @($result.Name))) 'Red' }
    }
}
catch {
    $failures = 1
    Write-Status $_.Exception.Message 'Red'
}
finally {
    if ($JobFile) { Remove-Item -LiteralPath $JobFile -Force -ErrorAction SilentlyContinue }
    Exit-Job $failures
    exit $failures
}
