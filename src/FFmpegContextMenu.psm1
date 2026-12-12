#Requires -Version 5.1
# Core logic of the FFmpeg context menu: actions, FFmpeg arguments, output
# names, menu and registry layout, translations. Everything except the
# functions marked "Windows only" is platform-independent and covered by tests/.
# Must run on Windows PowerShell 5.1: no ?? or ?: operators, no pipeline chains.

$script:ProductName = 'FFmpegContextMenu'
$script:Culture = [System.Globalization.CultureInfo]::InvariantCulture

$script:VideoExtensions = @(
    '.3gp', '.asf', '.avi', '.flv', '.m2ts', '.m4v', '.mkv', '.mov', '.mp4',
    '.mpeg', '.mpg', '.mts', '.mxf', '.ogv', '.ts', '.vob', '.webm', '.wmv'
)
$script:AudioExtensions = @(
    '.aac', '.aif', '.aiff', '.ape', '.flac', '.m4a', '.mka', '.mp2', '.mp3',
    '.oga', '.ogg', '.opus', '.wav', '.wma'
)
# No .gif: mostly animated, and those are short videos rather than pictures.
$script:ImageExtensions = @(
    '.avif', '.bmp', '.heic', '.heif', '.jpeg', '.jpg', '.png', '.tif', '.tiff', '.webp'
)
# FFmpeg cannot write these; image actions that keep the format save them as JPG.
$script:ReadOnlyImageExtensions = @('.avif', '.heic', '.heif')

#region Translations

$script:Languages = @('en', 'de')
$script:Language = $null
$script:Strings = $null

function Get-SupportedLanguage { $script:Languages }

function Resolve-Language {
    # Explicit language > language.txt written by the installer > Windows
    # display language > English.
    param([string]$Language = 'auto', [string]$InstallRoot)
    if ($Language -and $Language -ne 'auto') {
        if ($script:Languages -notcontains $Language) {
            throw "Unsupported language '$Language'. Supported: $($script:Languages -join ', ')."
        }
        return $Language
    }
    if ($InstallRoot) {
        $file = Join-Path $InstallRoot 'language.txt'
        if (Test-Path -LiteralPath $file) {
            $saved = ([System.IO.File]::ReadAllText($file)).Trim()
            if ($script:Languages -contains $saved) { return $saved }
        }
    }
    $ui = [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
    if ($script:Languages -contains $ui) { return $ui }
    'en'
}

function Get-LanguageStrings {
    param([Parameter(Mandatory)][string]$Language)
    Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot "i18n\$Language.psd1")
}

function Set-Language {
    param([Parameter(Mandatory)][string]$Language)
    $resolved = Resolve-Language -Language $Language
    $script:Strings = Get-LanguageStrings -Language $resolved
    $script:Language = $resolved
}

function Get-Language {
    if (-not $script:Language) { Set-Language (Resolve-Language) }
    $script:Language
}

function Get-Text {
    # Returns the text for $Key in the current language, formatted with
    # $Arguments ("{0}" placeholders).
    param([Parameter(Mandatory)][string]$Key, [object[]]$Arguments)
    if (-not $script:Strings) { Set-Language (Resolve-Language) }
    $text = $script:Strings[$Key]
    if ($null -eq $text) { throw "Missing text '$Key' for language '$script:Language'." }
    if ($Arguments) { return ($text -f $Arguments) }
    $text
}

#endregion

#region Actions

# Icon: name of the menu icon ($script:MenuIcons).
# Inputs: Video = video files only, Any = video and audio files, Image = images only.
# Extension: output extension; $null keeps the input's extension.
# Suffix: fixed file name suffix; LocalizedSuffix takes it from the
#   translations ("Suffix.<id>"); actions with Batch options build it
#   from those options.
# SkipSameExtension: skip inputs that already have the output extension;
#   the menu of that extension does not offer the action at all.
# NeedsAudio: skip inputs without an audio track.
# SingleFile: offered in the menu only when exactly one file is selected.
# Options: PerFile = ask for every file (trim), Batch = ask once per run
#   (custom resolution, target size or bitrate, custom picture size).
$script:ActionDefinitions = [ordered]@{}
foreach ($definition in @(
        @{ Id = 'convert-mp4'; Icon = 'video'; Inputs = 'Video'; Extension = '.mp4'; SkipSameExtension = $true }
        @{ Id = 'convert-hevc'; Icon = 'video'; Inputs = 'Video'; Extension = '.mp4'; Suffix = '_hevc' }
        @{ Id = 'convert-mkv'; Icon = 'video'; Inputs = 'Video'; Extension = '.mkv'; SkipSameExtension = $true }
        @{ Id = 'convert-webm'; Icon = 'video'; Inputs = 'Video'; Extension = '.webm'; SkipSameExtension = $true }
        @{ Id = 'convert-mov'; Icon = 'video'; Inputs = 'Video'; Extension = '.mov'; SkipSameExtension = $true }
        @{ Id = 'convert-gif'; Icon = 'video'; Inputs = 'Video'; Extension = '.gif'; SkipSameExtension = $true }
        @{ Id = 'audio-mp3'; Icon = 'audio'; Inputs = 'Any'; Extension = '.mp3'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-m4a'; Icon = 'audio'; Inputs = 'Any'; Extension = '.m4a'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-opus'; Icon = 'audio'; Inputs = 'Any'; Extension = '.opus'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-ogg'; Icon = 'audio'; Inputs = 'Any'; Extension = '.ogg'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-wma'; Icon = 'audio'; Inputs = 'Any'; Extension = '.wma'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-flac'; Icon = 'audio'; Inputs = 'Any'; Extension = '.flac'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-alac'; Icon = 'audio'; Inputs = 'Any'; Extension = '.m4a'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-wav'; Icon = 'audio'; Inputs = 'Any'; Extension = '.wav'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'audio-aiff'; Icon = 'audio'; Inputs = 'Any'; Extension = '.aiff'; SkipSameExtension = $true; NeedsAudio = $true }
        @{ Id = 'compress-high'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; LocalizedSuffix = $true }
        @{ Id = 'compress-medium'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; LocalizedSuffix = $true }
        @{ Id = 'compress-small'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; LocalizedSuffix = $true }
        @{ Id = 'compress-target'; Icon = 'target'; Inputs = 'Video'; Extension = '.mp4'; Options = 'Batch' }
        @{ Id = 'scale-2160'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; Suffix = '_2160p' }
        @{ Id = 'scale-1440'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; Suffix = '_1440p' }
        @{ Id = 'scale-1080'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; Suffix = '_1080p' }
        @{ Id = 'scale-720'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; Suffix = '_720p' }
        @{ Id = 'scale-480'; Icon = 'shrink'; Inputs = 'Video'; Extension = '.mp4'; Suffix = '_480p' }
        @{ Id = 'scale-custom'; Icon = 'custom'; Inputs = 'Video'; Extension = '.mp4'; Options = 'Batch' }
        @{ Id = 'trim'; Icon = 'trim'; Inputs = 'Video'; Extension = $null; LocalizedSuffix = $true; SingleFile = $true; Options = 'PerFile' }
        @{ Id = 'rotate-cw'; Icon = 'rotate-cw'; Inputs = 'Video'; Extension = '.mp4'; LocalizedSuffix = $true }
        @{ Id = 'rotate-ccw'; Icon = 'rotate-ccw'; Inputs = 'Video'; Extension = '.mp4'; LocalizedSuffix = $true }
        @{ Id = 'mute'; Icon = 'mute'; Inputs = 'Video'; Extension = $null; LocalizedSuffix = $true; NeedsAudio = $true }
        @{ Id = 'thumbnail'; Icon = 'camera'; Inputs = 'Video'; Extension = '.jpg'; LocalizedSuffix = $true }
        @{ Id = 'merge'; Icon = 'ffmpeg'; Inputs = 'Any'; Extension = $null; LocalizedSuffix = $true }
        @{ Id = 'image-jpg'; Icon = 'picture'; Inputs = 'Image'; Extension = '.jpg'; SkipSameExtension = $true }
        @{ Id = 'image-png'; Icon = 'picture'; Inputs = 'Image'; Extension = '.png'; SkipSameExtension = $true }
        @{ Id = 'image-webp'; Icon = 'picture'; Inputs = 'Image'; Extension = '.webp'; SkipSameExtension = $true }
        @{ Id = 'image-3840'; Icon = 'resize'; Inputs = 'Image'; Extension = $null; Suffix = '_3840px' }
        @{ Id = 'image-2560'; Icon = 'resize'; Inputs = 'Image'; Extension = $null; Suffix = '_2560px' }
        @{ Id = 'image-1920'; Icon = 'resize'; Inputs = 'Image'; Extension = $null; Suffix = '_1920px' }
        @{ Id = 'image-1280'; Icon = 'resize'; Inputs = 'Image'; Extension = $null; Suffix = '_1280px' }
        @{ Id = 'image-640'; Icon = 'resize'; Inputs = 'Image'; Extension = $null; Suffix = '_640px' }
        @{ Id = 'image-custom'; Icon = 'custom'; Inputs = 'Image'; Extension = $null; Options = 'Batch' }
        @{ Id = 'image-rotate-cw'; Icon = 'rotate-cw'; Inputs = 'Image'; Extension = $null; LocalizedSuffix = $true }
        @{ Id = 'image-rotate-ccw'; Icon = 'rotate-ccw'; Inputs = 'Image'; Extension = $null; LocalizedSuffix = $true }
    )) {
    $script:ActionDefinitions[$definition.Id] = $definition
}

# Menu icons: glyphs of the Windows symbol font (Segoe Fluent Icons on
# Windows 11, Segoe MDL2 Assets on Windows 10, same code points), drawn into
# .ico files at install time. Mirror flips the glyph horizontally.
$script:MenuIcons = [ordered]@{
    'ffmpeg'     = @{ Glyph = 0xE8B2 } # film strip, used when the official logo could not be fetched
    'convert'    = @{ Glyph = 0xE8AB } # two arrows
    'video'      = @{ Glyph = 0xE714 }
    'audio'      = @{ Glyph = 0xE8D6 } # note
    'picture'    = @{ Glyph = 0xE91B }
    'shrink'     = @{ Glyph = 0xE73F }
    'resize'     = @{ Glyph = 0xE740 } # arrows pointing outward
    'target'     = @{ Glyph = 0xE9F9 } # report
    'custom'     = @{ Glyph = 0xE70F } # pencil
    'more'       = @{ Glyph = 0xE712 }
    'trim'       = @{ Glyph = 0xE8C6 } # scissors
    'rotate-cw'  = @{ Glyph = 0xE7AD }
    'rotate-ccw' = @{ Glyph = 0xE7AD; Mirror = $true }
    'mute'       = @{ Glyph = 0xE74F }
    'camera'     = @{ Glyph = 0xE722 }
    'settings'   = @{ Glyph = 0xE713 } # gear
}

function Get-FFmpegAction {
    # One action (or all) with label and suffix in the current language.
    param([string]$Id)
    if ($Id -and -not $script:ActionDefinitions.Contains($Id)) { throw "Unknown action '$Id'." }
    $ids = @($script:ActionDefinitions.Keys)
    if ($Id) { $ids = @($Id) }
    foreach ($actionId in $ids) {
        $definition = $script:ActionDefinitions[$actionId]
        $suffix = ''
        if ($definition['Suffix']) { $suffix = $definition.Suffix }
        if ($definition['LocalizedSuffix']) { $suffix = Get-Text "Suffix.$actionId" }
        [pscustomobject]@{
            Id                = $actionId
            Label             = Get-Text "Action.$actionId"
            Icon              = $definition.Icon
            Inputs            = $definition.Inputs
            Extension         = $definition.Extension
            Suffix            = $suffix
            SkipSameExtension = [bool]$definition['SkipSameExtension']
            NeedsAudio        = [bool]$definition['NeedsAudio']
            SingleFile        = [bool]$definition['SingleFile']
            Options           = $definition['Options']
        }
    }
}

function Get-MediaKind {
    # 'Video', 'Audio', 'Image' or $null (unknown extension)
    param([string]$Path)
    $extension = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($script:VideoExtensions -contains $extension) { return 'Video' }
    if ($script:AudioExtensions -contains $extension) { return 'Audio' }
    if ($script:ImageExtensions -contains $extension) { return 'Image' }
    return $null
}

function ConvertTo-FormatExtension {
    # Lower-case extension for format comparisons; .jpeg counts as .jpg,
    # .aif as .aiff and .oga as .ogg.
    param([Parameter(Mandatory)][string]$Path)
    $extension = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    $aliases = @{ '.jpeg' = '.jpg'; '.aif' = '.aiff'; '.oga' = '.ogg' }
    if ($aliases.ContainsKey($extension)) { return $aliases[$extension] }
    $extension
}

#endregion

#region Menu and registry

function Get-MenuTree {
    # The submenus as objects with Id, Label, Icon and Actions (action ids).
    # $Extension: the menu of that file type, without conversions to the
    # format the file already has.
    param(
        [Parameter(Mandatory)][ValidateSet('Video', 'Audio', 'Image', 'Folder')][string]$Kind,
        [string]$Extension
    )

    # Audio formats live under "Extract audio" only, not under "Convert".
    $convertVideo = @('convert-mp4', 'convert-hevc', 'convert-mkv', 'convert-webm', 'convert-mov', 'convert-gif')
    $audioFormats = @('audio-mp3', 'audio-m4a', 'audio-opus', 'audio-ogg', 'audio-wma',
        'audio-flac', 'audio-alac', 'audio-wav', 'audio-aiff')
    $compress = @('compress-high', 'compress-medium', 'compress-small', 'compress-target',
        'scale-2160', 'scale-1440', 'scale-1080', 'scale-720', 'scale-480', 'scale-custom')
    $convertImage = @('image-jpg', 'image-png', 'image-webp')
    $resizeImage = @('image-3840', 'image-2560', 'image-1920', 'image-1280', 'image-640', 'image-custom')

    $menus = switch ($Kind) {
        'Video' {
            @{ Id = 'convert'; Icon = 'convert'; Actions = $convertVideo }
            @{ Id = 'extract'; Icon = 'audio'; Actions = $audioFormats }
            @{ Id = 'compress'; Icon = 'shrink'; Actions = $compress }
            @{ Id = 'more'; Icon = 'more'; Actions = @('trim', 'rotate-cw', 'rotate-ccw', 'mute', 'thumbnail') }
        }
        'Audio' {
            @{ Id = 'convert'; Icon = 'convert'; Actions = $audioFormats }
        }
        'Image' {
            @{ Id = 'convert'; Icon = 'convert'; Actions = $convertImage }
            @{ Id = 'resize'; Icon = 'resize'; Actions = $resizeImage }
            @{ Id = 'rotate'; Icon = 'rotate-cw'; Actions = @('image-rotate-cw', 'image-rotate-ccw') }
        }
        'Folder' {
            # No trim: start and end differ for every video. No image rotation:
            # it rarely applies to every picture in a folder.
            @{ Id = 'convert'; Icon = 'convert'; Actions = $convertVideo }
            @{ Id = 'extract'; Icon = 'audio'; Actions = $audioFormats }
            @{ Id = 'compress'; Icon = 'shrink'; Actions = $compress }
            @{ Id = 'more'; Icon = 'more'; Actions = @('rotate-cw', 'rotate-ccw', 'mute', 'thumbnail') }
            @{ Id = 'image-convert'; Icon = 'picture'; Actions = $convertImage }
            @{ Id = 'image-resize'; Icon = 'resize'; Actions = $resizeImage }
        }
    }
    $format = $null
    if ($Extension) { $format = ConvertTo-FormatExtension $Extension }
    foreach ($menu in $menus) {
        $actions = @($menu.Actions | Where-Object {
                $definition = $script:ActionDefinitions[$_]
                -not ($definition['SkipSameExtension'] -and $definition.Extension -eq $format)
            })
        [pscustomobject]@{ Id = $menu.Id; Label = Get-Text "Menu.$($menu.Id)"; Icon = $menu.Icon; Actions = $actions }
    }
}

function Get-MenuLocations {
    # Where the FFmpeg menu appears and which menu tree hangs there.
    # Registered per extension instead of SystemFileAssociations\video: many
    # extensions (.flv, .ogg, .opus …) have no PerceivedType out of the box,
    # and developer tools often register .ts as text (TypeScript).
    # Extensions whose own format is a conversion target (.mp4, .mp3, .jpg …)
    # get their own tree without it, e.g. "Image-jpg" for .jpg and .jpeg.
    $kinds = [ordered]@{ Video = $script:VideoExtensions; Audio = $script:AudioExtensions; Image = $script:ImageExtensions }
    foreach ($kind in $kinds.Keys) {
        $all = @(Get-MenuTree -Kind $kind | ForEach-Object { $_.Actions }).Count
        foreach ($extension in $kinds[$kind]) {
            $tree = $kind
            if (@(Get-MenuTree -Kind $kind -Extension $extension | ForEach-Object { $_.Actions }).Count -lt $all) {
                $tree = $kind + '-' + (ConvertTo-FormatExtension $extension).TrimStart('.')
            }
            [pscustomobject]@{
                Key       = "Software\Classes\SystemFileAssociations\$extension\shell\FFmpegContextMenu"
                Tree      = $tree
                Kind      = $kind
                Extension = $extension
            }
        }
    }
    foreach ($key in 'Directory', 'Directory\Background', 'Drive') {
        [pscustomobject]@{ Key = "Software\Classes\$key\shell\FFmpegContextMenu"; Tree = 'Folder'; Kind = 'Folder'; Extension = $null }
    }
}

function Get-UninstallRegistryKey {
    # Entry under "Apps & features" / "Installed apps".
    'Software\Microsoft\Windows\CurrentVersion\Uninstall\FFmpegContextMenu'
}

function Get-RegistryRootKeys {
    # All keys (relative to HKCU) the installation creates.
    @(Get-MenuLocations | ForEach-Object { $_.Key }) + @(
        'Software\Classes\FFmpegContextMenu'
        (Get-UninstallRegistryKey)
    )
}

function Get-RegistryEntries {
    # Describes all registry keys and values without writing anything.
    # Result: objects with Key (relative to HKCU) and Values (name -> text,
    # '' is the default value). Labels use the current language.
    # $IconFolder: where New-MenuIcons drew the icons; without it the menu has none.
    param([Parameter(Mandatory)][string]$LauncherPath, [string]$IconFolder)

    $menuRoot = 'FFmpegContextMenu\Menus'
    # Folder verbs get the folder path via %V (works for the folder icon, the
    # folder background and drives), file verbs get the file via %1.
    $targets = @{ Video = '"%1"'; Audio = '"%1"'; Image = '"%1"'; Folder = '-Folder "%V"' }
    function Add-Icon($Values, [string]$Name) {
        if ($IconFolder) {
            $path = "$IconFolder\$Name.ico"
            # The official logo, if the installer could fetch it (Install-FFmpegLogo).
            if ($Name -eq 'ffmpeg' -and (Test-Path -LiteralPath "$IconFolder\ffmpeg-logo.ico")) { $path = "$IconFolder\ffmpeg-logo.ico" }
            $Values['Icon'] = $path
        }
        $Values
    }

    $locations = @(Get-MenuLocations)
    $trees = [ordered]@{}
    foreach ($location in $locations) {
        if (-not $trees.Contains($location.Tree)) { $trees[$location.Tree] = $location }
        [pscustomobject]@{
            Key    = $location.Key
            Values = Add-Icon ([ordered]@{
                    MUIVerb                = 'FFmpeg'
                    SubCommands            = ''
                    ExtendedSubCommandsKey = "$menuRoot\$($location.Tree)"
                    MultiSelectModel       = 'Player'
                }) 'ffmpeg'
        }
    }

    foreach ($tree in $trees.Keys) {
        $kind = $trees[$tree].Kind
        $menuIndex = 0
        foreach ($menu in Get-MenuTree -Kind $kind -Extension $trees[$tree].Extension) {
            $menuIndex++
            $subKey = "$menuRoot\$tree.$($menu.Id)"
            # Explorer sorts verbs by key name, hence the number prefix.
            [pscustomobject]@{
                Key    = "Software\Classes\$menuRoot\$tree\shell\{0:D2}-{1}" -f $menuIndex, $menu.Id
                Values = Add-Icon ([ordered]@{
                        MUIVerb                = $menu.Label
                        SubCommands            = ''
                        ExtendedSubCommandsKey = $subKey
                        MultiSelectModel       = 'Player'
                    }) $menu.Icon
            }
            $actionIndex = 0
            foreach ($actionId in $menu.Actions) {
                $actionIndex++
                $action = Get-FFmpegAction $actionId
                $verbKey = "Software\Classes\$subKey\shell\{0:D2}-{1}" -f $actionIndex, $actionId
                # Player lifts Explorer's limit of 15 selected files.
                $model = 'Player'
                if ($action.SingleFile) { $model = 'Single' }
                [pscustomobject]@{
                    Key    = $verbKey
                    Values = Add-Icon ([ordered]@{ MUIVerb = $action.Label; MultiSelectModel = $model }) $action.Icon
                }
                [pscustomobject]@{
                    Key    = "$verbKey\command"
                    Values = [ordered]@{ '' = ('"{0}" -Action {1} {2}' -f $LauncherPath, $actionId, $targets[$kind]) }
                }
            }
        }
        # Last entry of every FFmpeg menu, below a separator (CommandFlags
        # 0x20 = ECF_SEPARATORBEFORE). Single: one window, not one per file.
        $settingsKey = "Software\Classes\$menuRoot\$tree\shell\99-settings"
        [pscustomobject]@{
            Key    = $settingsKey
            Values = Add-Icon ([ordered]@{ MUIVerb = (Get-Text 'Menu.settings'); MultiSelectModel = 'Single'; CommandFlags = 0x20 }) 'settings'
        }
        [pscustomobject]@{
            Key    = "$settingsKey\command"
            Values = [ordered]@{ '' = ('"{0}" -Settings' -f $LauncherPath) }
        }
    }
}

function Write-RegistryEntries {
    # Windows only: writes the entries under HKEY_CURRENT_USER (numbers as
    # DWORD, everything else as text).
    param([Parameter(Mandatory)]$Entries)
    foreach ($entry in $Entries) {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($entry.Key)
        try {
            foreach ($name in $entry.Values.Keys) {
                $value = $entry.Values[$name]
                if ($value -is [int]) { $key.SetValue($name, $value, [Microsoft.Win32.RegistryValueKind]::DWord) }
                else { $key.SetValue($name, [string]$value, [Microsoft.Win32.RegistryValueKind]::String) }
            }
        }
        finally { $key.Close() }
    }
}

function Remove-RegistryEntries {
    # Windows only: removes all keys of the installation (missing ones are ignored).
    foreach ($key in Get-RegistryRootKeys) {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($key, $false)
    }
}

function Register-ContextMenu {
    # Windows only: (re)writes the menu entries and "Send to" in the current
    # language. Used by the installer and when the settings change the
    # language; the "Installed apps" entry is left alone.
    param([Parameter(Mandatory)][string]$InstallRoot)
    $launcher = Join-Path $InstallRoot 'FFmpegContextMenu.exe'
    $icons = Join-Path $InstallRoot 'icons'
    $iconFolder = $null
    if (Test-Path -LiteralPath (Join-Path $icons 'ffmpeg.ico')) { $iconFolder = $icons }
    foreach ($key in Get-RegistryRootKeys | Where-Object { $_ -ne (Get-UninstallRegistryKey) }) {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($key, $false)
    }
    Write-RegistryEntries -Entries (Get-RegistryEntries -LauncherPath $launcher -IconFolder $iconFolder)

    # "Send to" for merging (receives all selected files in one call)
    $sendTo = [Environment]::GetFolderPath('SendTo')
    foreach ($name in Get-SendToShortcutNames) {
        Remove-Item -LiteralPath (Join-Path $sendTo $name) -Force -ErrorAction SilentlyContinue
    }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut((Join-Path $sendTo ((Get-Text 'SendTo.Name') + '.lnk')))
    $shortcut.TargetPath = $launcher
    $shortcut.Arguments = '-Action merge'
    $shortcut.Description = Get-Text 'SendTo.Description'
    $shortcut.Save()

    # Explorer caches icons by path; tell it that they may have changed.
    Initialize-NativeMethods
    [FFmpegContextMenu.NativeMethods]::NotifyAssociationsChanged()
}

function Get-SendToShortcutNames {
    # "Send to" shortcut file names in all languages, so that uninstalling or
    # reinstalling in another language removes the old one.
    foreach ($language in $script:Languages) {
        (Get-LanguageStrings -Language $language)['SendTo.Name'] + '.lnk'
    }
}

#endregion

#region Settings

# settings.json in the installation folder, changed in the settings window
# (FFmpeg ▸ Settings…) or by hand. Missing or invalid entries take the default.
# KeepWindowOpen: the job window also waits for a key after success.
# OutputFolder:   next = next to the original, subfolder = its "FFmpeg" subfolder.
# VideoQuality:   .mp4 (H.264 / H.265) and .mov conversions.
# ImageQuality:   .jpg and .webp pictures.
# AudioBitrate:   kbit/s of .mp3, .m4a (AAC) and .wma.
$script:SettingDefinitions = [ordered]@{
    KeepWindowOpen = @{ Default = $false }
    OutputFolder   = @{ Default = 'next'; Allowed = @('next', 'subfolder') }
    VideoQuality   = @{ Default = 'standard'; Allowed = @('high', 'standard', 'small') }
    ImageQuality   = @{ Default = 'standard'; Allowed = @('high', 'standard', 'small') }
    AudioBitrate   = @{ Default = 192; Allowed = @(128, 192, 256, 320) }
}

function Get-Settings {
    # Without $InstallRoot (or without a file): the defaults.
    param([string]$InstallRoot)
    $settings = [ordered]@{}
    foreach ($key in $script:SettingDefinitions.Keys) { $settings[$key] = $script:SettingDefinitions[$key].Default }
    $path = $null
    if ($InstallRoot) { $path = Join-Path $InstallRoot 'settings.json' }
    if ($path -and (Test-Path -LiteralPath $path)) {
        try {
            $file = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json
            foreach ($key in @($settings.Keys)) {
                $entry = $file.PSObject.Properties[$key]
                if (-not $entry -or $null -eq $entry.Value) { continue }
                $value = $entry.Value
                $definition = $script:SettingDefinitions[$key]
                # PowerShell 7 reads JSON numbers as Int64, 5.1 as Int32.
                if ($value -is [long] -and $value -ge [int]::MinValue -and $value -le [int]::MaxValue) { $value = [int]$value }
                # Only values of the right type count: "false" in quotes is no switch.
                if ($value.GetType() -ne $definition.Default.GetType()) { continue }
                if ($definition.Allowed) {
                    # Spelling of the allowed value ("Standard" -> "standard").
                    $value = $definition.Allowed | Where-Object { $_ -eq $value } | Select-Object -First 1
                    if ($null -eq $value) { continue }
                }
                $settings[$key] = $value
            }
        }
        catch { Write-Warning (Get-Text 'Settings.Invalid' @($path, $_.Exception.Message)) }
    }
    [pscustomobject]$settings
}

function Save-Settings {
    # Writes all settings as readable JSON (also for editing by hand).
    param([Parameter(Mandatory)][string]$InstallRoot, [Parameter(Mandatory)]$Settings)
    $lines = foreach ($key in $script:SettingDefinitions.Keys) {
        $value = $Settings.$key
        if ($null -eq $value) { $value = $script:SettingDefinitions[$key].Default }
        if ($value -is [bool]) { $text = ([string]$value).ToLowerInvariant() }
        elseif ($value -is [int]) { $text = [string]$value }
        else { $text = '"' + $value + '"' }
        '    "{0}": {1}' -f $key, $text
    }
    $json = "{`r`n" + ($lines -join ",`r`n") + "`r`n}`r`n"
    [System.IO.File]::WriteAllText((Join-Path $InstallRoot 'settings.json'), $json, (New-Object System.Text.UTF8Encoding $false))
}

function Initialize-SettingsFile {
    # Writes settings.json with the defaults unless it exists (keeps the
    # user's changes across reinstalls).
    param([Parameter(Mandatory)][string]$InstallRoot)
    if (Test-Path -LiteralPath (Join-Path $InstallRoot 'settings.json')) { return }
    Save-Settings -InstallRoot $InstallRoot -Settings (Get-Settings)
}

function Get-OutputDirectory {
    # Where the result of $InputPath goes: $null = next to it, otherwise its
    # "FFmpeg" subfolder (the caller creates it).
    param([Parameter(Mandatory)][string]$InputPath, $Settings)
    if (-not $Settings -or $Settings.OutputFolder -ne 'subfolder') { return $null }
    Join-Path ([System.IO.Path]::GetDirectoryName($InputPath)) 'FFmpeg'
}

#endregion

#region Inputs and outputs

function Get-NaturalSortKey {
    # "clip2" before "clip10": numbers are padded for the comparison.
    param([string]$Text)
    [regex]::Replace($Text.ToLowerInvariant(), '\d+', { param($m) $m.Value.PadLeft(20, '0') })
}

function Read-JobFile {
    # Format (UTF-8): first line is the action id, then one line per item,
    # "F|path" (file) or "D|path" (folder). Written by FFmpegContextMenu.exe.
    param([Parameter(Mandatory)][string]$Path)
    $lines = @([System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8) | Where-Object { $_ -ne '' })
    if ($lines.Count -lt 1) { throw "Job file '$Path' is empty." }
    $items = foreach ($line in $lines | Select-Object -Skip 1) {
        if ($line -notmatch '^([FD])\|(.+)$') { throw "Invalid line in job file: $line" }
        [pscustomobject]@{ Path = $Matches[2]; Folder = ($Matches[1] -eq 'D') }
    }
    [pscustomobject]@{ Action = $lines[0].Trim(); Items = @($items) }
}

function Resolve-InputFiles {
    # Turns the selected files and folders into the list of files to process.
    # Folders: only files directly inside that fit the action.
    # Result: objects with Path and SkipReason ($null = process).
    param(
        [Parameter(Mandatory)]$Action,
        [Parameter(Mandatory)][AllowEmptyCollection()]$Items
    )

    $accepts = @('Video')
    if ($Action.Inputs -eq 'Any') { $accepts = @('Video', 'Audio') }
    if ($Action.Inputs -eq 'Image') { $accepts = @('Image') }

    $candidates = New-Object System.Collections.Generic.List[object]
    foreach ($item in $Items) {
        # Explorer passes drive roots as "D:\"; a trailing quote comes from
        # that command line.
        $path = $item.Path.TrimEnd('"')
        if ($item.Folder) {
            if (-not (Test-Path -LiteralPath $path -PathType Container)) {
                $candidates.Add([pscustomobject]@{ Path = $path; SkipReason = (Get-Text 'Skip.FolderNotFound') })
                continue
            }
            Get-ChildItem -LiteralPath $path -File |
                Where-Object { -not ($_.Attributes -band [System.IO.FileAttributes]::Hidden) } |
                Where-Object { $accepts -contains (Get-MediaKind $_.Name) } |
                ForEach-Object { $candidates.Add([pscustomobject]@{ Path = $_.FullName; SkipReason = $null }) }
        }
        elseif (Test-Path -LiteralPath $path -PathType Leaf) {
            $candidates.Add([pscustomobject]@{ Path = (Get-Item -LiteralPath $path).FullName; SkipReason = $null })
        }
        else {
            $candidates.Add([pscustomobject]@{ Path = $path; SkipReason = (Get-Text 'Skip.FileNotFound') })
        }
    }

    $seen = @{}
    $unique = foreach ($candidate in $candidates) {
        $key = $candidate.Path.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $candidate
    }

    foreach ($candidate in @($unique) | Sort-Object { Get-NaturalSortKey $_.Path }) {
        if ($null -eq $candidate) { continue }
        if (-not $candidate.SkipReason) {
            $extension = ConvertTo-FormatExtension $candidate.Path
            # Files of unknown type are tried anyway; known ones must fit.
            $kind = Get-MediaKind $candidate.Path
            if ($kind -and $accepts -notcontains $kind) {
                $candidate.SkipReason = Get-Text "Skip.Not$($Action.Inputs)"
            }
            elseif ($Action.SkipSameExtension -and $extension -eq $Action.Extension) {
                $candidate.SkipReason = Get-Text 'Skip.AlreadyFormat' @($extension.TrimStart('.').ToUpperInvariant())
            }
        }
        $candidate
    }
}

function Get-OutputPath {
    # Output file next to the input; if it exists, _1, _2 … is appended.
    param(
        [Parameter(Mandatory)][string]$InputPath,
        [string]$Suffix = '',
        [string]$Extension,
        # Another folder than the input's (OutputFolder = subfolder).
        [string]$Directory
    )
    # $folder, not $directory: PowerShell names ignore case ($Directory).
    $folder = [System.IO.Path]::GetDirectoryName($InputPath)
    if ($Directory) { $folder = $Directory }
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($InputPath)
    if (-not $Extension) { $Extension = [System.IO.Path]::GetExtension($InputPath) }

    $candidate = [System.IO.Path]::Combine($folder, $baseName + $Suffix + $Extension)
    $counter = 1
    while ((Test-Path -LiteralPath $candidate) -or ($candidate -eq $InputPath)) {
        $candidate = [System.IO.Path]::Combine($folder, ('{0}{1}_{2}{3}' -f $baseName, $Suffix, $counter, $Extension))
        $counter++
    }
    $candidate
}

function Get-OutputExtension {
    param([Parameter(Mandatory)]$Action, [Parameter(Mandatory)][string]$InputPath, [hashtable]$Options)
    if ($Action.Id -eq 'trim' -and $Options -and -not $Options.Fast) { return '.mp4' }
    if ($Action.Extension) { return $Action.Extension }
    $extension = [System.IO.Path]::GetExtension($InputPath)
    if ($Action.Inputs -eq 'Image' -and $script:ReadOnlyImageExtensions -contains $extension.ToLowerInvariant()) { return '.jpg' }
    $extension
}

function Get-OutputSuffix {
    param([Parameter(Mandatory)]$Action, [hashtable]$Options)
    if ($Action.Id -eq 'scale-custom') {
        $resolution = ConvertFrom-ResolutionText $Options.Resolution
        if ($resolution.ShortSide) { return '_{0}p' -f $resolution.ShortSide }
        return '_{0}x{1}' -f $resolution.Width, $resolution.Height
    }
    if ($Action.Id -eq 'image-custom') { return (ConvertFrom-ImageSizeText $Options.Size).Suffix }
    if ($Action.Id -eq 'compress-target') {
        $value = ([double]$Options.Value).ToString('0.##', $script:Culture)
        if ($Options.Mode -eq 'Size') { return "_${value}MB" }
        return "_${value}kbps"
    }
    $Action.Suffix
}

#endregion

#region Times and resolutions

function ConvertTo-Seconds {
    # Accepts "90", "1:30", "01:02:03.5" and a decimal comma ("12,5").
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $value = $Text.Trim().Replace(',', '.')
    if ($value -notmatch '^(?:(\d+):)?(?:(\d+):)?(\d+(?:\.\d+)?)$') {
        throw (Get-Text 'Error.InvalidTime' @($Text))
    }
    $parts = @($value.Split(':'))
    $seconds = 0.0
    foreach ($part in $parts) { $seconds = $seconds * 60 + [double]::Parse($part, $script:Culture) }
    if ($parts.Count -gt 1) {
        foreach ($part in $parts[1..($parts.Count - 1)]) {
            if ([double]::Parse($part, $script:Culture) -ge 60) { throw (Get-Text 'Error.TimeRange' @($Text)) }
        }
    }
    $seconds
}

function Format-Seconds {
    # For FFmpeg: seconds with a dot, at most three decimals.
    param([Parameter(Mandatory)][double]$Seconds)
    $Seconds.ToString('0.###', $script:Culture)
}

function Format-Timestamp {
    # For people: h:mm:ss or m:ss
    param([Parameter(Mandatory)][double]$Seconds)
    $span = [TimeSpan]::FromSeconds([Math]::Floor($Seconds))
    if ($span.TotalHours -ge 1) { return '{0}:{1:D2}:{2:D2}' -f [int][Math]::Floor($span.TotalHours), $span.Minutes, $span.Seconds }
    '{0}:{1:D2}' -f $span.Minutes, $span.Seconds
}

function ConvertFrom-ResolutionText {
    # "900" or "900p" = shorter side; "1600x900" = box the video must fit in.
    # Values are rounded down to even numbers (needed by H.264/yuv420p).
    param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string]$Text)
    $value = ([string]$Text).Trim().ToLowerInvariant()
    $numbers = $null
    if ($value -match '^(\d{1,5})\s*p?$') { $numbers = @([int]$Matches[1]) }
    elseif ($value -match '^(\d{1,5})\s*[x×*]\s*(\d{1,5})$') { $numbers = @([int]$Matches[1], [int]$Matches[2]) }
    if (-not $numbers -or @($numbers | Where-Object { $_ -lt 16 -or $_ -gt 8640 }).Count -gt 0) {
        throw (Get-Text 'Error.InvalidResolution' @($Text))
    }
    $even = @($numbers | ForEach-Object { [int]([Math]::Floor($_ / 2) * 2) })
    if ($even.Count -eq 1) { return [pscustomobject]@{ ShortSide = $even[0]; Width = $null; Height = $null } }
    [pscustomobject]@{ ShortSide = $null; Width = $even[0]; Height = $even[1] }
}

function ConvertFrom-ImageSizeText {
    # "1000" = longer side 1000 px; "1600x900" = box the picture is fitted
    # into. Result: the box (Width, Height) and the file name suffix.
    # At most 16383 pixels, the limit of WebP.
    param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string]$Text)
    $value = ([string]$Text).Trim().ToLowerInvariant()
    $size = $null
    if ($value -match '^(\d{1,5})\s*(?:px)?$') {
        $side = [int]$Matches[1]
        $size = [pscustomobject]@{ Width = $side; Height = $side; Suffix = "_${side}px" }
    }
    elseif ($value -match '^(\d{1,5})\s*[x×*]\s*(\d{1,5})$') {
        $width = [int]$Matches[1]
        $height = [int]$Matches[2]
        $size = [pscustomobject]@{ Width = $width; Height = $height; Suffix = "_${width}x${height}" }
    }
    if (-not $size -or @($size.Width, $size.Height | Where-Object { $_ -lt 16 -or $_ -gt 16383 }).Count -gt 0) {
        throw (Get-Text 'Error.InvalidImageSize' @($Text))
    }
    $size
}

function Get-QualitySetting {
    # Shared by "Compress ▸ quality" and the custom resolution dialog.
    param([Parameter(Mandatory)][ValidateSet('high', 'medium', 'low')][string]$Quality)
    switch ($Quality) {
        'high' { @{ Crf = 23; AudioBitrate = '160k' } }
        'medium' { @{ Crf = 28; AudioBitrate = '128k' } }
        'low' { @{ Crf = 32; AudioBitrate = '96k' } }
    }
}

function ConvertTo-Number {
    # Reads a number typed by a person ("25", "12,5") and checks its range.
    param([AllowEmptyString()][AllowNull()][string]$Text, [double]$Minimum, [double]$Maximum)
    $value = 0.0
    $normalized = ([string]$Text).Trim().Replace(',', '.')
    if ($normalized -notmatch '^\d+(\.\d+)?$' -or
        -not [double]::TryParse($normalized, [System.Globalization.NumberStyles]::Float, $script:Culture, [ref]$value) -or
        $value -lt $Minimum -or $value -gt $Maximum) {
        throw (Get-Text 'Error.InvalidNumber' @($Text, $Minimum, $Maximum))
    }
    $value
}

function Get-TargetLimits {
    # Allowed input range per mode of "Target size or bitrate".
    param([Parameter(Mandatory)][ValidateSet('Size', 'Bitrate')][string]$Mode)
    if ($Mode -eq 'Size') { return @{ Minimum = 0.1; Maximum = 100000 } }
    @{ Minimum = 50; Maximum = 200000 }
}

function Get-TargetBitrate {
    # Video and audio bitrate (kbit/s) for "Target size or bitrate".
    # Size: MB per file (1 MB = 1,000,000 bytes) including audio, with 4 %
    # reserve for container overhead and encoder deviation.
    # Bitrate: video bitrate; audio gets 128 kbit/s.
    param(
        [Parameter(Mandatory)][ValidateSet('Size', 'Bitrate')][string]$Mode,
        [Parameter(Mandatory)][double]$Value,
        $Duration,
        [bool]$HasAudio = $true,
        # < 1 lowers the video bitrate after an encode came out too large.
        [double]$Scale = 1.0
    )
    if ($Mode -eq 'Bitrate') {
        $audio = 0
        if ($HasAudio) { $audio = 128 }
        return [pscustomobject]@{ VideoKbps = [int][Math]::Round($Value * $Scale); AudioKbps = $audio }
    }
    if (-not $Duration -or $Duration -le 0) { throw (Get-Text 'Error.TargetNeedsDuration') }
    $totalKbps = $Value * 8000.0 / $Duration * 0.96
    $audio = 0
    if ($HasAudio) {
        $audio = 128
        if ($totalKbps -lt 600) { $audio = 64 }
        if ($totalKbps -lt 200) { $audio = 32 }
    }
    $video = [int][Math]::Floor(($totalKbps - $audio) * $Scale)
    if ($video -lt 50) {
        throw (Get-Text 'Error.TargetTooSmall' @($Value.ToString('0.##'), (Format-Timestamp $Duration)))
    }
    [pscustomobject]@{ VideoKbps = $video; AudioKbps = $audio }
}

#endregion

#region Media information

function ConvertFrom-FFprobeJson {
    # Picks what the actions need from ffprobe's JSON output.
    param([Parameter(Mandatory)][string]$Json)
    $data = $Json | ConvertFrom-Json

    $streams = @()
    if ($data.PSObject.Properties['streams']) { $streams = @($data.streams) }

    $video = $null
    $audio = $null
    foreach ($stream in $streams) {
        $attachedPicture = $stream.PSObject.Properties['disposition'] -and
            $stream.disposition.PSObject.Properties['attached_pic'] -and
            $stream.disposition.attached_pic -eq 1
        if (-not $video -and $stream.codec_type -eq 'video' -and -not $attachedPicture) {
            $frameRate = $null
            if ($stream.PSObject.Properties['r_frame_rate'] -and $stream.r_frame_rate -match '^(\d+)/(\d+)$' -and [int]$Matches[2] -ne 0) {
                $frameRate = [double]$Matches[1] / [double]$Matches[2]
            }
            $video = [pscustomobject]@{
                Codec     = $stream.codec_name
                Width     = [int]$stream.width
                Height    = [int]$stream.height
                FrameRate = $frameRate
            }
        }
        if (-not $audio -and $stream.codec_type -eq 'audio') {
            $sampleRate = $null
            if ($stream.PSObject.Properties['sample_rate']) { $sampleRate = [int]$stream.sample_rate }
            $channels = $null
            if ($stream.PSObject.Properties['channels']) { $channels = [int]$stream.channels }
            $audio = [pscustomobject]@{ Codec = $stream.codec_name; SampleRate = $sampleRate; Channels = $channels }
        }
    }

    # HEIC/AVIF photos are often split into tiles that only a stream group
    # joins into the whole picture (needs -show_stream_groups).
    $tileGrid = $false
    if ($data.PSObject.Properties['stream_groups']) {
        $grid = @($data.stream_groups) | Where-Object { $_.type -eq 'Tile Grid' } | Select-Object -First 1
        if ($grid) {
            $tileGrid = $true
            $component = @($grid.components)[0]
            $video = [pscustomobject]@{ Codec = $video.Codec; Width = [int]$component.width; Height = [int]$component.height; FrameRate = $null }
        }
    }

    $duration = $null
    if ($data.PSObject.Properties['format'] -and $data.format.PSObject.Properties['duration']) {
        $parsed = 0.0
        if ([double]::TryParse([string]$data.format.duration, [System.Globalization.NumberStyles]::Float, $script:Culture, [ref]$parsed)) {
            $duration = $parsed
        }
    }

    [pscustomobject]@{ Duration = $duration; Video = $video; Audio = $audio; TileGrid = $tileGrid }
}

function Get-MediaInfo {
    # Returns $null if ffprobe is missing or cannot read the file.
    param([string]$FFprobe, [Parameter(Mandatory)][string]$Path)
    if (-not $FFprobe) { return $null }
    # In Windows PowerShell 5.1, "Stop" turns every redirected stderr line into an error.
    $ErrorActionPreference = 'Continue'
    $show = @('-show_streams', '-show_format')
    # Only where needed: ffprobe before 7.0 does not know this option.
    if ($script:ReadOnlyImageExtensions -contains [System.IO.Path]::GetExtension($Path).ToLowerInvariant()) { $show += '-show_stream_groups' }
    $json = & $FFprobe -v error @show -of json $Path 2>$null | Out-String
    if ($LASTEXITCODE -ne 0 -or -not $json.Trim()) { return $null }
    ConvertFrom-FFprobeJson -Json $json
}

#endregion

#region FFmpeg arguments

function Get-EvenScaleFilter {
    # libx264 with yuv420p needs an even width and height.
    'scale=trunc(iw/2)*2:trunc(ih/2)*2'
}

function Get-ShortSideScaleFilter {
    # Scales the shorter side down to at most $Size pixels (portrait and
    # landscape alike), never scales up and keeps the size even.
    param([Parameter(Mandatory)][int]$Size)
    "scale='if(gt(iw,ih),-2,min($Size,trunc(iw/2)*2))':'if(gt(iw,ih),min($Size,trunc(ih/2)*2),-2)'"
}

function Get-BoxScaleFilter {
    # Fits the video into $Width x $Height without distortion and without
    # scaling up; the result stays even.
    param([Parameter(Mandatory)][int]$Width, [Parameter(Mandatory)][int]$Height)
    "scale='min($Width,iw)':'min($Height,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2"
}

function Get-H264Arguments {
    # Encodes video as H.264 and audio as AAC (fits MP4).
    param([int]$Crf, [string]$AudioBitrate, [string]$VideoFilter = (Get-EvenScaleFilter))
    @(
        '-map', '0:V:0', '-map', '0:a?',
        '-c:v', 'libx264', '-preset', 'medium', '-crf', [string]$Crf, '-pix_fmt', 'yuv420p',
        '-vf', $VideoFilter,
        '-c:a', 'aac', '-b:a', $AudioBitrate,
        '-movflags', '+faststart'
    )
}

function Get-ImageArguments {
    # Output arguments for one picture. Always goes through a filter graph:
    # tiled HEIC/AVIF photos only exist as a stream group ([0:g:0]), which a
    # simple -vf cannot take. JPEG orientation from EXIF is applied by FFmpeg.
    param(
        [Parameter(Mandatory)][string]$ActionId,
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        $Media,
        [hashtable]$Options,
        $Settings
    )
    if (-not $Settings) { $Settings = Get-Settings }
    $inputExtension = [System.IO.Path]::GetExtension($InputPath).ToLowerInvariant()
    $outputExtension = [System.IO.Path]::GetExtension($OutputPath).ToLowerInvariant()
    $jpeg = @('.jpg', '.jpeg')

    $filters = @()
    # JPEG has no transparency: put transparent pictures on white instead of
    # showing the colors hidden behind the transparent pixels.
    if ($jpeg -contains $outputExtension -and $jpeg -notcontains $inputExtension) {
        $filters += 'format=rgba,split[fg][bg];[bg]drawbox=c=white:replace=1:t=fill[white];[white][fg]overlay=format=auto'
    }
    # Fit into a box (N x N = longer side N pixels), keeping the aspect
    # ratio; smaller pictures are scaled up (Lanczos for both directions).
    $box = $null
    if ($ActionId -match '^image-(\d+)$') { $box = [pscustomobject]@{ Width = $Matches[1]; Height = $Matches[1] } }
    if ($ActionId -eq 'image-custom') {
        if (-not $Options) { throw 'image-custom needs the Size option.' }
        $box = ConvertFrom-ImageSizeText $Options.Size
    }
    if ($box) {
        $filters += "scale=$($box.Width):$($box.Height):force_original_aspect_ratio=decrease:flags=lanczos"
    }
    if ($ActionId -eq 'image-rotate-cw') { $filters += 'transpose=1' }
    if ($ActionId -eq 'image-rotate-ccw') { $filters += 'transpose=2' }
    if ($filters.Count -eq 0) { $filters = @('null') }

    $source = '0:V:0'
    if ($Media -and $Media.TileGrid) { $source = '0:g:0' }
    $encoder = @(switch ($outputExtension) {
            # JPEG: q 1 (best, needs qmin 1) to 31; WebP: 0 to 100.
            { $jpeg -contains $_ } { @{ high = @('-q:v', '1', '-qmin', '1'); standard = @('-q:v', '2'); small = @('-q:v', '5') }[$Settings.ImageQuality] }
            '.webp' { '-c:v', 'libwebp', '-quality', [string]@{ high = 97; standard = 90; small = 75 }[$Settings.ImageQuality] }
        })
    @('-filter_complex', ("[$source]" + ($filters -join ',') + '[image]'), '-map', '[image]',
        '-frames:v', '1', '-update', '1') + $encoder
}

function Get-FFmpegArguments {
    # All arguments of one FFmpeg call for one file (merge excluded).
    # $Media: result of Get-MediaInfo (may be $null).
    # $Options: trim: Start, End (seconds), Fast (no re-encoding);
    #           scale-custom: Resolution (text), Quality (high/medium/low);
    #           image-custom: Size (text).
    # $Settings: result of Get-Settings (default: the defaults).
    param(
        [Parameter(Mandatory)][string]$ActionId,
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        $Media,
        [hashtable]$Options,
        $Settings
    )
    if (-not $Settings) { $Settings = Get-Settings }
    # Quality levels of the settings: H.264 and H.265 CRF, audio bitrate.
    $h264Crf = @{ high = 18; standard = 20; small = 23 }[$Settings.VideoQuality]
    $h265Crf = @{ high = 23; standard = 26; small = 28 }[$Settings.VideoQuality]
    $audioBitrate = '{0}k' -f $Settings.AudioBitrate

    $inputOptions = @()
    $outputOptions = switch ($ActionId) {
        'convert-mp4' { Get-H264Arguments -Crf $h264Crf -AudioBitrate '192k' }
        'convert-hevc' {
            # hvc1 tag: Apple devices only play H.265 in MP4 with it.
            '-map', '0:V:0', '-map', '0:a?',
            '-c:v', 'libx265', '-preset', 'medium', '-crf', [string]$h265Crf, '-pix_fmt', 'yuv420p', '-tag:v', 'hvc1',
            '-vf', (Get-EvenScaleFilter),
            '-c:a', 'aac', '-b:a', '192k',
            '-movflags', '+faststart'
        }
        'convert-mkv' { '-map', '0', '-map', '-0:d?', '-c', 'copy' }
        'convert-mov' { Get-H264Arguments -Crf $h264Crf -AudioBitrate '192k' }
        'convert-webm' {
            '-map', '0:V:0', '-map', '0:a?',
            '-c:v', 'libvpx-vp9', '-crf', '32', '-b:v', '0', '-row-mt', '1', '-deadline', 'good', '-cpu-used', '4',
            '-c:a', 'libopus', '-b:a', '128k'
        }
        'convert-gif' {
            '-map', '0:V:0',
            '-vf', "fps=12,scale='min(480,iw)':-2:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse",
            '-loop', '0'
        }
        'audio-mp3' {
            # LAME VBR levels near the bitrate; 320 is constant (the maximum).
            $mp3 = @{ 128 = @('-q:a', '5'); 192 = @('-q:a', '2'); 256 = @('-q:a', '0'); 320 = @('-b:a', '320k') }[$Settings.AudioBitrate]
            @('-map', '0:a:0', '-c:a', 'libmp3lame') + $mp3
        }
        'audio-m4a' {
            if ($Media -and $Media.Audio -and $Media.Audio.Codec -eq 'aac') { '-map', '0:a:0', '-c:a', 'copy' }
            else { '-map', '0:a:0', '-c:a', 'aac', '-b:a', $audioBitrate }
        }
        'audio-opus' {
            if ($Media -and $Media.Audio -and $Media.Audio.Codec -eq 'opus') { '-map', '0:a:0', '-c:a', 'copy' }
            else { '-map', '0:a:0', '-c:a', 'libopus', '-b:a', '128k' }
        }
        'audio-ogg' {
            if ($Media -and $Media.Audio -and $Media.Audio.Codec -eq 'vorbis') { '-map', '0:a:0', '-c:a', 'copy' }
            else { '-map', '0:a:0', '-c:a', 'libvorbis', '-q:a', '5' }
        }
        'audio-wma' { '-map', '0:a:0', '-c:a', 'wmav2', '-b:a', $audioBitrate }
        'audio-flac' { '-map', '0:a:0', '-c:a', 'flac' }
        'audio-alac' { '-map', '0:a:0', '-c:a', 'alac' }
        'audio-wav' { '-map', '0:a:0', '-c:a', 'pcm_s16le' }
        'audio-aiff' { '-map', '0:a:0', '-c:a', 'pcm_s16be' }
        'compress-high' { $q = Get-QualitySetting 'high'; Get-H264Arguments -Crf $q.Crf -AudioBitrate $q.AudioBitrate }
        'compress-medium' { $q = Get-QualitySetting 'medium'; Get-H264Arguments -Crf $q.Crf -AudioBitrate $q.AudioBitrate }
        'compress-small' { $q = Get-QualitySetting 'low'; Get-H264Arguments -Crf $q.Crf -AudioBitrate $q.AudioBitrate }
        { $_ -match '^scale-(\d+)$' } {
            $q = Get-QualitySetting 'high'
            $size = [int]($ActionId -replace '^scale-', '')
            Get-H264Arguments -Crf $q.Crf -AudioBitrate $q.AudioBitrate -VideoFilter (Get-ShortSideScaleFilter $size)
        }
        'scale-custom' {
            if (-not $Options) { throw 'scale-custom needs Resolution and Quality options.' }
            $resolution = ConvertFrom-ResolutionText $Options.Resolution
            if ($resolution.ShortSide) { $filter = Get-ShortSideScaleFilter $resolution.ShortSide }
            else { $filter = Get-BoxScaleFilter -Width $resolution.Width -Height $resolution.Height }
            $quality = 'high'
            if ($Options.Quality) { $quality = $Options.Quality }
            $q = Get-QualitySetting $quality
            Get-H264Arguments -Crf $q.Crf -AudioBitrate $q.AudioBitrate -VideoFilter $filter
        }
        'rotate-cw' { Get-H264Arguments -Crf 18 -AudioBitrate '192k' -VideoFilter ('transpose=1,' + (Get-EvenScaleFilter)) }
        'rotate-ccw' { Get-H264Arguments -Crf 18 -AudioBitrate '192k' -VideoFilter ('transpose=2,' + (Get-EvenScaleFilter)) }
        'mute' { '-map', '0', '-map', '-0:a', '-c', 'copy' }
        'thumbnail' {
            $position = 0.0
            if ($Media -and $Media.Duration) { $position = $Media.Duration * 0.1 }
            $inputOptions = @('-ss', (Format-Seconds $position))
            '-map', '0:V:0', '-frames:v', '1', '-q:v', '2', '-update', '1'
        }
        'trim' {
            if (-not $Options) { throw 'trim needs Start and End options.' }
            $start = [double]$Options.Start
            $end = [double]$Options.End
            if ($start -lt 0 -or $end -le $start) { throw (Get-Text 'Error.EndBeforeStart') }
            $inputOptions = @('-ss', (Format-Seconds $start))
            $length = @('-t', (Format-Seconds ($end - $start)))
            if ($Options.Fast) { $length + @('-map', '0', '-c', 'copy', '-avoid_negative_ts', 'make_zero') }
            else { $length + (Get-H264Arguments -Crf 18 -AudioBitrate '192k') }
        }
        { $_ -like 'image-*' } { Get-ImageArguments -ActionId $ActionId -InputPath $InputPath -OutputPath $OutputPath -Media $Media -Options $Options -Settings $Settings }
        default { throw "No single-file arguments for action '$ActionId'." }
    }

    [string[]](@('-hide_banner', '-nostdin', '-loglevel', 'error', '-stats', '-n') + $inputOptions +
        @('-i', $InputPath) + $outputOptions + @($OutputPath))
}

function Get-FFmpegPasses {
    # The FFmpeg calls for one file, in order; each object has Arguments.
    # "Target size or bitrate" encodes in two passes (the first only writes
    # statistics to $PassLogFile), all other actions need a single call.
    param(
        [Parameter(Mandatory)][string]$ActionId,
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        $Media,
        [hashtable]$Options,
        [string]$PassLogFile,
        [double]$BitrateScale = 1.0,
        $Settings
    )
    if ($ActionId -ne 'compress-target') {
        return [pscustomobject]@{ Arguments = (Get-FFmpegArguments -ActionId $ActionId -InputPath $InputPath -OutputPath $OutputPath -Media $Media -Options $Options -Settings $Settings) }
    }
    if (-not $Options) { throw 'compress-target needs Mode and Value options.' }
    if (-not $PassLogFile) { throw 'compress-target needs a PassLogFile.' }

    $duration = $null
    $hasAudio = $true
    if ($Media) {
        $duration = $Media.Duration
        $hasAudio = $null -ne $Media.Audio
    }
    $bitrate = Get-TargetBitrate -Mode $Options.Mode -Value ([double]$Options.Value) -Duration $duration -HasAudio $hasAudio -Scale $BitrateScale

    $common = @('-hide_banner', '-nostdin', '-loglevel', 'error', '-stats')
    $video = @('-map', '0:V:0', '-c:v', 'libx264', '-preset', 'medium', '-b:v', ('{0}k' -f $bitrate.VideoKbps),
        '-pix_fmt', 'yuv420p', '-vf', (Get-EvenScaleFilter), '-passlogfile', $PassLogFile)
    $audio = @('-an')
    if ($bitrate.AudioKbps -gt 0) { $audio = @('-map', '0:a:0?', '-c:a', 'aac', '-b:a', ('{0}k' -f $bitrate.AudioKbps)) }

    [pscustomobject]@{ Arguments = [string[]]($common + @('-y', '-i', $InputPath) + $video + @('-pass', '1', '-an', '-f', 'null', '-')) }
    [pscustomobject]@{ Arguments = [string[]]($common + @('-n', '-i', $InputPath) + $video + @('-pass', '2') + $audio + @('-movflags', '+faststart', $OutputPath)) }
}

function Test-MergeCompatible {
    # Stream copy only works if all files are built the same way.
    param([Parameter(Mandatory)][string[]]$Paths, [Parameter(Mandatory)][object[]]$Media)
    $extensions = @($Paths | ForEach-Object { [System.IO.Path]::GetExtension($_).ToLowerInvariant() } | Select-Object -Unique)
    if ($extensions.Count -ne 1) { return $false }
    if (@($Media | Where-Object { $null -eq $_ }).Count -gt 0) { return $false }

    $signatures = foreach ($info in $Media) {
        $videoPart = 'none'
        if ($info.Video) { $videoPart = '{0}/{1}x{2}' -f $info.Video.Codec, $info.Video.Width, $info.Video.Height }
        $audioPart = 'none'
        if ($info.Audio) { $audioPart = '{0}/{1}/{2}' -f $info.Audio.Codec, $info.Audio.SampleRate, $info.Audio.Channels }
        "$videoPart|$audioPart"
    }
    @($signatures | Select-Object -Unique).Count -eq 1
}

function ConvertTo-ConcatListLine {
    # Line for the concat demuxer; ' is escaped as '\''.
    param([Parameter(Mandatory)][string]$Path)
    "file '" + $Path.Replace("'", "'\''") + "'"
}

function Get-MergePlan {
    # Chooses between stream copy (fast, lossless) and re-encoding and returns
    # the FFmpeg arguments. For Copy the caller writes ListLines into ListFile
    # (UTF-8 without BOM).
    param(
        [Parameter(Mandatory)][string[]]$Paths,
        [Parameter(Mandatory)][object[]]$Media,
        [Parameter(Mandatory)][string]$ListFile,
        [string]$OutputDirectory
    )
    if ($Paths.Count -lt 2) { throw (Get-Text 'Error.MergeNeedsTwo') }
    $action = Get-FFmpegAction 'merge'
    $first = $Paths[0]
    $common = @('-hide_banner', '-nostdin', '-loglevel', 'error', '-stats', '-n')

    if (Test-MergeCompatible -Paths $Paths -Media $Media) {
        $output = Get-OutputPath -InputPath $first -Suffix $action.Suffix -Directory $OutputDirectory
        return [pscustomobject]@{
            Mode      = 'Copy'
            Output    = $output
            ListLines = @($Paths | ForEach-Object { ConvertTo-ConcatListLine $_ })
            Arguments = [string[]]($common + @('-f', 'concat', '-safe', '0', '-i', $ListFile, '-map', '0', '-c', 'copy', $output))
        }
    }

    foreach ($index in 0..($Paths.Count - 1)) {
        if ($null -eq $Media[$index]) { throw (Get-Text 'Error.UnreadableFile' @($Paths[$index])) }
    }
    $reference = $Media | Where-Object { $_.Video } | Select-Object -First 1
    $hasVideo = $null -ne $reference
    $needsDuration = @($Media | Where-Object { ($hasVideo -and -not $_.Video) -or -not $_.Audio }).Count -gt 0
    if ($needsDuration -and @($Media | Where-Object { -not $_.Duration }).Count -gt 0) {
        throw (Get-Text 'Error.UnknownDuration')
    }

    $inputs = @()
    foreach ($path in $Paths) { $inputs += @('-i', $path) }

    $filters = New-Object System.Collections.Generic.List[string]
    $labels = ''
    if ($hasVideo) {
        $width = [int]([Math]::Floor($reference.Video.Width / 2) * 2)
        $height = [int]([Math]::Floor($reference.Video.Height / 2) * 2)
        $fps = 30.0
        if ($reference.Video.FrameRate) { $fps = $reference.Video.FrameRate }
        $fpsText = $fps.ToString('0.###', $script:Culture)
    }
    for ($i = 0; $i -lt $Paths.Count; $i++) {
        $info = $Media[$i]
        $durationText = ''
        if ($info.Duration) { $durationText = Format-Seconds $info.Duration }
        if ($hasVideo) {
            if ($info.Video) {
                $filters.Add("[${i}:V:0]scale=${width}:${height}:force_original_aspect_ratio=decrease,pad=${width}:${height}:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=$fpsText,format=yuv420p[v$i]")
            }
            else {
                $filters.Add("color=c=black:s=${width}x${height}:r=${fpsText}:d=$durationText,format=yuv420p[v$i]")
            }
            $labels += "[v$i]"
        }
        if ($info.Audio) {
            $filters.Add("[${i}:a:0]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a$i]")
        }
        else {
            $filters.Add("anullsrc=r=48000:cl=stereo,atrim=duration=$durationText[a$i]")
        }
        $labels += "[a$i]"
    }

    if ($hasVideo) {
        $filters.Add("${labels}concat=n=$($Paths.Count):v=1:a=1[v][a]")
        $output = Get-OutputPath -InputPath $first -Suffix $action.Suffix -Extension '.mp4' -Directory $OutputDirectory
        $codec = @('-map', '[v]', '-map', '[a]', '-c:v', 'libx264', '-preset', 'medium', '-crf', '20',
            '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart')
    }
    else {
        $filters.Add("${labels}concat=n=$($Paths.Count):v=0:a=1[a]")
        $output = Get-OutputPath -InputPath $first -Suffix $action.Suffix -Extension '.m4a' -Directory $OutputDirectory
        $codec = @('-map', '[a]', '-c:a', 'aac', '-b:a', '192k')
    }

    [pscustomobject]@{
        Mode      = 'Reencode'
        Output    = $output
        ListLines = @()
        Arguments = [string[]]($common + $inputs + @('-filter_complex', ($filters -join ';')) + $codec + @($output))
    }
}

#endregion

#region Tools and download

function Find-FFmpegTool {
    # Looks in the installation's bin folder first, then in PATH.
    param([Parameter(Mandatory)][string]$Name, [string]$InstallRoot)
    if ($InstallRoot) {
        foreach ($candidate in @((Join-Path $InstallRoot "bin\$Name.exe"), (Join-Path $InstallRoot "bin/$Name"))) {
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        }
    }
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Path }
    $null
}

$script:FFmpegReleaseUrl = 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest'

function Select-FFmpegBuild {
    # Picks the newest release build (win64, GPL, static) from BtbN's
    # checksums.sha256; falls back to the master build.
    param([Parameter(Mandatory)][string]$ChecksumText)
    $best = $null
    $bestVersion = $null
    $master = $null
    foreach ($line in $ChecksumText -split "`r?`n") {
        if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?(\S+)$') { continue }
        $hash = $Matches[1].ToLowerInvariant()
        $name = $Matches[2]
        if ($name -match '^ffmpeg-n(\d+)\.(\d+)(?:\.(\d+))?-latest-win64-gpl-[\d.]+\.zip$') {
            $patch = 0
            if ($Matches[3]) { $patch = [int]$Matches[3] }
            $version = New-Object System.Version ([int]$Matches[1]), ([int]$Matches[2]), $patch
            if (-not $bestVersion -or $version -gt $bestVersion) {
                $bestVersion = $version
                $best = @{ Name = $name; Sha256 = $hash }
            }
        }
        elseif ($name -eq 'ffmpeg-master-latest-win64-gpl.zip') {
            $master = @{ Name = $name; Sha256 = $hash }
        }
    }
    if (-not $best) { $best = $master }
    if (-not $best) { throw (Get-Text 'Install.NoBuild') }
    [pscustomobject]@{ Name = $best.Name; Sha256 = $best.Sha256; Url = "$script:FFmpegReleaseUrl/$($best.Name)" }
}

function Wait-InstallIdle {
    # Windows only: waits until no program from $InstallRoot is running (a
    # launcher collects for up to 15 s, ffmpeg.exe runs during a conversion).
    # Running programs can be neither overwritten nor deleted.
    # Returns the names of programs still running; empty = all clear.
    param([Parameter(Mandatory)][string]$InstallRoot, [int]$TimeoutSeconds = 20)
    $prefix = $InstallRoot.TrimEnd('\') + '\'
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $announced = $false
    while ($true) {
        $running = @(Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $_.Path -and $_.Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) })
        if ($running.Count -eq 0) { return @() }
        if ((Get-Date) -ge $deadline) { return @($running | ForEach-Object { $_.ProcessName + '.exe' } | Select-Object -Unique) }
        if (-not $announced) {
            Write-Host (Get-Text 'Install.Waiting')
            $announced = $true
        }
        Start-Sleep -Milliseconds 500
    }
}

function Install-FFmpegBuild {
    # Windows only: downloads the build, checks its SHA256 and puts
    # ffmpeg.exe, ffprobe.exe and the license into $Destination.
    param([Parameter(Mandatory)][string]$Destination)

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # otherwise Invoke-WebRequest is extremely slow in PS 5.1
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ("$script:ProductName-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $checksumFile = Join-Path $work 'checksums.sha256'
        Invoke-WebRequest -UseBasicParsing -Uri "$script:FFmpegReleaseUrl/checksums.sha256" -OutFile $checksumFile
        $build = Select-FFmpegBuild -ChecksumText ([System.IO.File]::ReadAllText($checksumFile))

        Write-Host (Get-Text 'Install.Downloading' @($build.Name))
        $zip = Join-Path $work $build.Name
        Invoke-WebRequest -UseBasicParsing -Uri $build.Url -OutFile $zip
        $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $build.Sha256) { throw (Get-Text 'Install.ChecksumMismatch' @($build.Sha256, $actual)) }

        $extracted = Join-Path $work 'x'
        Expand-Archive -LiteralPath $zip -DestinationPath $extracted
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
        foreach ($tool in 'ffmpeg.exe', 'ffprobe.exe') {
            $file = Get-ChildItem -LiteralPath $extracted -Recurse -Filter $tool | Select-Object -First 1
            if (-not $file) { throw (Get-Text 'Install.ToolMissing' @($tool)) }
            Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $Destination $tool) -Force
        }
        $license = Get-ChildItem -LiteralPath $extracted -Recurse -Filter 'LICENSE*' | Select-Object -First 1
        if ($license) { Copy-Item -LiteralPath $license.FullName -Destination (Join-Path $Destination 'FFMPEG-LICENSE.txt') -Force }
        $build
    }
    finally {
        $ProgressPreference = $previousProgress
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

#endregion

#region Icons (Windows only)

# The official FFmpeg logo as an icon (16 to 48 px). The logo has no
# published license, so it is fetched at install time instead of shipping in
# the repository.
$script:FFmpegLogoUrl = 'https://ffmpeg.org/favicon.ico'

function Test-IconFile {
    # $true when $Bytes look like an .ico file: header, 1 to 32 images that
    # all lie inside the file, at most 1 MB.
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)
    if ($Bytes.Length -lt 22 -or $Bytes.Length -gt 1MB) { return $false }
    if ([BitConverter]::ToUInt16($Bytes, 0) -ne 0 -or [BitConverter]::ToUInt16($Bytes, 2) -ne 1) { return $false }
    $count = [BitConverter]::ToUInt16($Bytes, 4)
    if ($count -lt 1 -or $count -gt 32 -or $Bytes.Length -lt 6 + 16 * $count) { return $false }
    for ($i = 0; $i -lt $count; $i++) {
        $size = [BitConverter]::ToUInt32($Bytes, 6 + 16 * $i + 8)
        $offset = [BitConverter]::ToUInt32($Bytes, 6 + 16 * $i + 12)
        if ($size -eq 0 -or [long]$offset + $size -gt $Bytes.Length) { return $false }
    }
    $true
}

function Install-FFmpegLogo {
    # Saves the official logo as ffmpeg-logo.ico in $Folder; the "FFmpeg"
    # entries then use it instead of the drawn ffmpeg.ico. A file name of its
    # own, because Explorer caches icons by path. Returns $false when it
    # cannot be loaded.
    param([Parameter(Mandatory)][string]$Folder, [string]$Url = $script:FFmpegLogoUrl)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $response = Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 10
        $bytes = $response.RawContentStream.ToArray()
    }
    catch { return $false }
    finally { $ProgressPreference = $previousProgress }
    if (-not (Test-IconFile $bytes)) { return $false }
    [System.IO.File]::WriteAllBytes((Join-Path $Folder 'ffmpeg-logo.ico'), $bytes)
    $true
}

function New-MenuIcons {
    # Draws every menu icon as <name>.ico (16 to 64 px) into $Folder.
    # Returns $false when Windows lacks the symbol font; the menu then has no icons.
    param([Parameter(Mandatory)][string]$Folder)
    Add-Type -AssemblyName System.Drawing
    $installed = @((New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object { $_.Name })
    $fontName = @('Segoe Fluent Icons', 'Segoe MDL2 Assets') | Where-Object { $installed -contains $_ } | Select-Object -First 1
    if (-not $fontName) { return $false }

    $family = New-Object System.Drawing.FontFamily $fontName
    # A medium blue that stays readable on light and dark menus.
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(0x2E, 0x8B, 0xD8))
    New-Item -ItemType Directory -Path $Folder -Force | Out-Null
    try {
        foreach ($name in $script:MenuIcons.Keys) {
            $icon = $script:MenuIcons[$name]
            $images = foreach ($size in 16, 20, 24, 32, 48, 64) {
                $bitmap = New-Object System.Drawing.Bitmap $size, $size
                $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
                $path = New-Object System.Drawing.Drawing2D.GraphicsPath
                try {
                    $graphics.SmoothingMode = 'AntiAlias'
                    if ($icon['Mirror']) { $graphics.ScaleTransform(-1, 1); $graphics.TranslateTransform(-$size, 0) }
                    # The glyphs fill the em square, so an em size of $size at
                    # (0,0) puts them on the pixel grid they were drawn for.
                    $path.AddString([string][char]$icon.Glyph, $family, 0, [single]$size,
                        (New-Object System.Drawing.PointF 0, 0), [System.Drawing.StringFormat]::GenericTypographic)
                    $graphics.FillPath($brush, $path)
                    $png = New-Object System.IO.MemoryStream
                    $bitmap.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
                    [pscustomobject]@{ Size = $size; Data = $png.ToArray() }
                }
                finally { $path.Dispose(); $graphics.Dispose(); $bitmap.Dispose() }
            }
            # ICO file: header, one directory entry per size, then the PNG images.
            $file = New-Object System.IO.MemoryStream
            $writer = New-Object System.IO.BinaryWriter $file
            $writer.Write([uint16]0); $writer.Write([uint16]1); $writer.Write([uint16]$images.Count)
            $offset = 6 + 16 * $images.Count
            foreach ($image in $images) {
                $writer.Write([byte]$image.Size); $writer.Write([byte]$image.Size)
                $writer.Write([byte]0); $writer.Write([byte]0)
                $writer.Write([uint16]1); $writer.Write([uint16]32)
                $writer.Write([uint32]$image.Data.Length); $writer.Write([uint32]$offset)
                $offset += $image.Data.Length
            }
            foreach ($image in $images) { $writer.Write($image.Data) }
            $writer.Flush()
            [System.IO.File]::WriteAllBytes((Join-Path $Folder "$name.ico"), $file.ToArray())
        }
    }
    finally { $brush.Dispose(); $family.Dispose() }
    $true
}

#endregion

#region Dialogs (Windows only)

function Initialize-NativeMethods {
    # Compiled once per process: Windows API calls and the dark theme, which
    # WinForms on .NET Framework does not have.
    if ('FFmpegContextMenu.DarkTheme' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace FFmpegContextMenu {
    public static class NativeMethods {
        [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] public struct COMBOBOXINFO {
            public int cbSize; public RECT rcItem; public RECT rcButton; public int stateButton;
            public IntPtr hwndCombo, hwndItem, hwndList;
        }
        [DllImport("user32.dll")] public static extern bool GetComboBoxInfo(IntPtr hwnd, ref COMBOBOXINFO info);
        [DllImport("shell32.dll")] static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
        // SHCNE_ASSOCCHANGED: Explorer drops its cached icons.
        public static void NotifyAssociationsChanged() { SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero); }
    }

    // Dark colors as in Windows 11: title bar via DWM, everything else painted here.
    public static class DarkTheme {
        static readonly Color Back = Color.FromArgb(32, 32, 32);
        static readonly Color Field = Color.FromArgb(45, 45, 45);
        static readonly Color Line = Color.FromArgb(160, 160, 160);
        static readonly Color Accent = Color.FromArgb(0x2E, 0x8B, 0xD8);
        static readonly List<ComboButtonPainter> painters = new List<ComboButtonPainter>();

        public static void Apply(Form form) {
            int on = 1;
            // 20 = DWMWA_USE_IMMERSIVE_DARK_MODE (Windows 10 2004+), 19 before that.
            if (NativeMethods.DwmSetWindowAttribute(form.Handle, 20, ref on, 4) != 0) {
                NativeMethods.DwmSetWindowAttribute(form.Handle, 19, ref on, 4);
            }
            form.BackColor = Back;
            form.ForeColor = Color.White;
            foreach (Control control in form.Controls) {
                if (control is Label) {
                    if (control.ForeColor == SystemColors.GrayText) control.ForeColor = Line;
                }
                else if (control is TextBox) {
                    var box = (TextBox)control;
                    box.BorderStyle = BorderStyle.FixedSingle;
                    box.ForeColor = Color.White;
                    box.BackColor = box.Enabled ? Field : Back;
                    box.EnabledChanged += delegate { box.BackColor = box.Enabled ? Field : Back; };
                }
                else if (control is ComboBox) {
                    var combo = (ComboBox)control;
                    combo.FlatStyle = FlatStyle.Flat;
                    combo.BackColor = Field;
                    combo.ForeColor = Color.White;
                    painters.Add(new ComboButtonPainter(combo));
                }
                else if (control is CheckBox || control is RadioButton) {
                    // Flat: no theme animations painting outside the Paint event.
                    ((ButtonBase)control).FlatStyle = FlatStyle.Flat;
                    control.Paint += PaintToggle;
                }
                else if (control is Button) {
                    var button = (Button)control;
                    button.FlatStyle = FlatStyle.Flat;
                    button.BackColor = Field;
                    button.FlatAppearance.BorderColor = button == form.AcceptButton ? Accent : Color.FromArgb(80, 80, 80);
                    button.FlatAppearance.MouseOverBackColor = Color.FromArgb(60, 60, 60);
                    button.FlatAppearance.MouseDownBackColor = Color.FromArgb(70, 70, 70);
                }
            }
        }

        // Check box and radio button: dark field with a light frame, blue
        // with a white tick or dot when selected.
        static void PaintToggle(object sender, PaintEventArgs e) {
            var control = (ButtonBase)sender;
            bool radio = control is RadioButton;
            bool on = radio ? ((RadioButton)control).Checked : ((CheckBox)control).Checked;
            var g = e.Graphics;
            g.Clear(control.Parent.BackColor);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            int size = (int)(control.Font.Height * 0.8);
            float stroke = Math.Max(1f, size / 16f);
            var box = new RectangleF(stroke, (control.Height - size) / 2f, size - 2 * stroke, size - 2 * stroke);
            using (var shape = new GraphicsPath()) {
                if (radio) shape.AddEllipse(box);
                else {
                    float d = size / 4f;
                    shape.AddArc(box.Left, box.Top, d, d, 180, 90);
                    shape.AddArc(box.Right - d, box.Top, d, d, 270, 90);
                    shape.AddArc(box.Right - d, box.Bottom - d, d, d, 0, 90);
                    shape.AddArc(box.Left, box.Bottom - d, d, d, 90, 90);
                    shape.CloseFigure();
                }
                using (var fill = new SolidBrush(on ? Accent : Field)) g.FillPath(fill, shape);
                using (var frame = new Pen(on ? Accent : Line, stroke)) g.DrawPath(frame, shape);
            }
            if (on && radio) {
                float dot = box.Width * 0.4f;
                g.FillEllipse(Brushes.White, box.Left + (box.Width - dot) / 2, box.Top + (box.Height - dot) / 2, dot, dot);
            }
            else if (on) {
                using (var tick = new Pen(Color.White, stroke * 1.5f)) {
                    g.DrawLines(tick, new[] {
                        new PointF(box.Left + box.Width * 0.22f, box.Top + box.Height * 0.52f),
                        new PointF(box.Left + box.Width * 0.42f, box.Top + box.Height * 0.72f),
                        new PointF(box.Left + box.Width * 0.78f, box.Top + box.Height * 0.30f) });
                }
            }
            var textArea = new Rectangle(size + size / 3, 0, control.Width - size - size / 3, control.Height);
            TextRenderer.DrawText(g, control.Text, control.Font, textArea, control.Enabled ? Color.White : Line,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
            if (control.Focused) {
                var text = TextRenderer.MeasureText(g, control.Text, control.Font);
                var focus = new Rectangle(textArea.Left - 2, (control.Height - text.Height) / 2, Math.Min(text.Width + 4, textArea.Width + 2), text.Height);
                ControlPaint.DrawFocusRectangle(g, focus, Color.White, control.Parent.BackColor);
            }
        }

        // WinForms draws the drop-down button of a flat combo box in light
        // colors; this paints a dark one over it after every WM_PAINT.
        class ComboButtonPainter : NativeWindow {
            readonly ComboBox combo;
            public ComboButtonPainter(ComboBox combo) {
                this.combo = combo;
                AssignHandle(combo.Handle);
                combo.HandleDestroyed += delegate { ReleaseHandle(); painters.Remove(this); };
            }
            protected override void WndProc(ref Message m) {
                base.WndProc(ref m);
                if (m.Msg != 0x000F) return; // WM_PAINT
                var info = new NativeMethods.COMBOBOXINFO();
                info.cbSize = Marshal.SizeOf(info);
                if (!NativeMethods.GetComboBoxInfo(Handle, ref info)) return;
                var b = info.rcButton;
                var button = Rectangle.FromLTRB(b.Left, b.Top, b.Right, b.Bottom);
                using (var g = Graphics.FromHwnd(Handle)) {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    using (var fill = new SolidBrush(Field)) g.FillRectangle(fill, button);
                    float w = button.Width * 0.3f, h = w / 2, x = button.Left + (button.Width - w) / 2, y = button.Top + (button.Height - h) / 2;
                    using (var chevron = new Pen(Color.White, Math.Max(1f, button.Height / 20f)))
                        g.DrawLines(chevron, new[] { new PointF(x, y), new PointF(x + w / 2, y + h), new PointF(x + w, y) });
                    using (var frame = new Pen(Line)) g.DrawRectangle(frame, 0, 0, combo.Width - 1, combo.Height - 1);
                }
            }
        }
    }
}
'@
}

function Enable-DialogDpiAwareness {
    # powershell.exe is not DPI aware: on a scaled screen Windows would stretch
    # the dialogs into a blurry bitmap. Windows that this thread creates from
    # now on are drawn at the system DPI instead (Windows 10 1607 and newer;
    # older versions: the whole process).
    # If compiling fails, the dialogs still work, only blurry and light.
    try { Initialize-NativeMethods } catch { return }
    # -2 = DPI_AWARENESS_CONTEXT_SYSTEM_AWARE
    try { [void][FFmpegContextMenu.NativeMethods]::SetThreadDpiAwarenessContext([IntPtr]-2) }
    catch { [void][FFmpegContextMenu.NativeMethods]::SetProcessDPIAware() }
}

function Test-DarkMode {
    # Windows app mode "Dark" (Settings ▸ Personalization ▸ Colors); high
    # contrast keeps the system colors.
    if ([System.Windows.Forms.SystemInformation]::HighContrast) { return $false }
    $setting = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'AppsUseLightTheme' -ErrorAction SilentlyContinue
    [bool]($setting -and $setting.AppsUseLightTheme -eq 0)
}

function New-DialogForm {
    # The layout is given in pixels at 96 dpi; Show-DialogForm scales it.
    param([string]$Title, [int]$Height, [int]$Width = 400)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Enable-DialogDpiAwareness
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $form = New-Object System.Windows.Forms.Form
    $form.Text = $Title
    $form.FormBorderStyle = 'FixedDialog'
    $form.StartPosition = 'CenterScreen'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true
    # Show-DialogForm scales once; WinForms' own scaling would not see the DPI.
    $form.AutoScaleMode = 'None'
    $form.ClientSize = New-Object System.Drawing.Size $Width, $Height
    $form.Font = New-Object System.Drawing.Font 'Segoe UI', 9
    $form
}

function New-DialogControl {
    param([string]$Type, [string]$Text, [int]$X, [int]$Y, [int]$Width, [int]$Height)
    $control = New-Object "System.Windows.Forms.$Type"
    if ($Text) { $control.Text = $Text }
    $control.SetBounds($X, $Y, $Width, $Height)
    $control
}

function Show-DialogForm {
    # Scales the 96-dpi layout to the screen, follows the Windows dark mode,
    # shows the dialog and frees it.
    # The font (in points) already follows the DPI.
    param([Parameter(Mandatory)]$Form)
    $graphics = [System.Drawing.Graphics]::FromHwnd($Form.Handle)
    $factor = $graphics.DpiX / 96
    $graphics.Dispose()
    if ($factor -ne 1) { $Form.Scale((New-Object System.Drawing.SizeF $factor, $factor)) }
    if ((Test-DarkMode) -and ('FFmpegContextMenu.DarkTheme' -as [type])) { [FFmpegContextMenu.DarkTheme]::Apply($Form) }
    $null = $Form.ShowDialog()
    $Form.Dispose()
}

function Show-TrimDialog {
    # Windows only: asks for start and end. Returns @{ Start; End; Fast } in
    # seconds, or $null when cancelled.
    param([Parameter(Mandatory)][string]$FileName, $Duration)

    $form = New-DialogForm -Title (Get-Text 'Trim.Title') -Height 210
    $lengthText = Get-Text 'Dialog.Unknown'
    if ($Duration) { $lengthText = Format-Timestamp $Duration }
    $info = New-DialogControl Label ("$FileName`n" + (Get-Text 'Dialog.Length' @($lengthText))) 12 10 376 36
    $info.AutoEllipsis = $true
    $startBox = New-DialogControl TextBox '0:00' 100 55 120 23
    $endBox = New-DialogControl TextBox '' 100 87 120 23
    if ($Duration) { $endBox.Text = Format-Timestamp $Duration }
    $hint = New-DialogControl Label (Get-Text 'Trim.Hint') 228 58 165 40
    $hint.ForeColor = [System.Drawing.SystemColors]::GrayText
    $fast = New-DialogControl CheckBox (Get-Text 'Trim.Fast') 12 122 376 24
    $ok = New-DialogControl Button (Get-Text 'Trim.Ok') 206 168 90 28
    $cancel = New-DialogControl Button (Get-Text 'Dialog.Cancel') 302 168 90 28
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    $form.Controls.AddRange(@(
            $info,
            (New-DialogControl Label (Get-Text 'Trim.Start') 12 58 85 20), $startBox,
            (New-DialogControl Label (Get-Text 'Trim.End') 12 90 85 20), $endBox,
            $hint, $fast, $ok, $cancel))

    $script:DialogResult = $null
    $ok.Add_Click({
            try {
                $start = ConvertTo-Seconds $startBox.Text
                $end = ConvertTo-Seconds $endBox.Text
                if ($end -le $start) { throw (Get-Text 'Error.EndBeforeStart') }
                if ($Duration -and $start -ge $Duration) { throw (Get-Text 'Error.StartAfterEnd') }
                $script:DialogResult = @{ Start = $start; End = $end; Fast = $fast.Checked }
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $form.Close()
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, $form.Text, 'OK', 'Warning') | Out-Null
            }
        })

    Show-DialogForm $form
    $script:DialogResult
}

function Show-ScaleDialog {
    # Windows only: asks for the custom resolution and quality once per run.
    # Returns @{ Resolution; Quality } or $null when cancelled.
    param([int]$FileCount = 1)

    $form = New-DialogForm -Title (Get-Text 'Scale.Title') -Height 230
    $count = New-DialogControl Label (Get-Text 'Dialog.Files' @($FileCount)) 12 10 376 20
    $resolutionBox = New-DialogControl TextBox '1280x720' 100 39 120 23
    $hint = New-DialogControl Label ((Get-Text 'Scale.HintShortSide') + "`n" + (Get-Text 'Scale.HintBox') + "`n" + (Get-Text 'Scale.NoUpscale')) 100 68 290 52
    $hint.ForeColor = [System.Drawing.SystemColors]::GrayText
    $qualityBox = New-DialogControl ComboBox '' 100 128 200 23
    $qualityBox.DropDownStyle = 'DropDownList'
    $qualities = @('high', 'medium', 'low')
    foreach ($quality in $qualities) { [void]$qualityBox.Items.Add((Get-Text "Quality.$quality")) }
    $qualityBox.SelectedIndex = 0
    $ok = New-DialogControl Button (Get-Text 'Scale.Ok') 206 188 90 28
    $cancel = New-DialogControl Button (Get-Text 'Dialog.Cancel') 302 188 90 28
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    $form.Controls.AddRange(@(
            $count,
            (New-DialogControl Label (Get-Text 'Scale.Resolution') 12 42 85 20), $resolutionBox, $hint,
            (New-DialogControl Label (Get-Text 'Scale.Quality') 12 131 85 20), $qualityBox,
            $ok, $cancel))

    $script:DialogResult = $null
    $ok.Add_Click({
            try {
                $null = ConvertFrom-ResolutionText $resolutionBox.Text
                $script:DialogResult = @{ Resolution = $resolutionBox.Text.Trim(); Quality = $qualities[$qualityBox.SelectedIndex] }
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $form.Close()
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, $form.Text, 'OK', 'Warning') | Out-Null
            }
        })

    Show-DialogForm $form
    $script:DialogResult
}

function Show-ImageSizeDialog {
    # Windows only: asks for the custom picture size once per run.
    # Returns @{ Size } or $null when cancelled.
    param([int]$FileCount = 1)

    $form = New-DialogForm -Title (Get-Text 'ImageSize.Title') -Height 170
    $count = New-DialogControl Label (Get-Text 'Dialog.Files' @($FileCount)) 12 10 376 20
    $sizeBox = New-DialogControl TextBox '1000' 100 39 120 23
    $hint = New-DialogControl Label ((Get-Text 'ImageSize.HintLongSide') + "`n" + (Get-Text 'Scale.HintBox') + "`n" + (Get-Text 'ImageSize.Upscale')) 100 68 290 52
    $hint.ForeColor = [System.Drawing.SystemColors]::GrayText
    $ok = New-DialogControl Button (Get-Text 'ImageSize.Ok') 206 128 90 28
    $cancel = New-DialogControl Button (Get-Text 'Dialog.Cancel') 302 128 90 28
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    $form.Controls.AddRange(@(
            $count,
            (New-DialogControl Label (Get-Text 'ImageSize.Size') 12 42 85 20), $sizeBox, $hint,
            $ok, $cancel))

    $script:DialogResult = $null
    $ok.Add_Click({
            try {
                $null = ConvertFrom-ImageSizeText $sizeBox.Text
                $script:DialogResult = @{ Size = $sizeBox.Text.Trim() }
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $form.Close()
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, $form.Text, 'OK', 'Warning') | Out-Null
            }
        })

    Show-DialogForm $form
    $script:DialogResult
}

function Show-SettingsDialog {
    # Windows only: the settings window. Returns @{ Settings; Language } or
    # $null when cancelled.
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Language)

    $form = New-DialogForm -Title (Get-Text 'Settings.Title') -Height 262 -Width 460
    # One row per choice: label left, list right; $Values are stored, $Texts shown.
    $addChoice = {
        param([int]$Top, [string]$Label, [object[]]$Values, [string[]]$Texts, $Current)
        $box = New-DialogControl ComboBox '' 220 $Top 228 23
        $box.DropDownStyle = 'DropDownList'
        foreach ($text in $Texts) { [void]$box.Items.Add($text) }
        $box.SelectedIndex = [Math]::Max(0, [array]::IndexOf($Values, $Current))
        $form.Controls.Add((New-DialogControl Label $Label 12 ($Top + 3) 204 20))
        $form.Controls.Add($box)
        [pscustomobject]@{ Box = $box; Values = $Values }
    }
    $languages = @(Get-SupportedLanguage)
    $languageNames = @{ en = 'English'; de = 'Deutsch' }
    $languageRow = & $addChoice 14 (Get-Text 'Settings.Language') $languages @($languages | ForEach-Object { $languageNames[$_] }) $Language
    $outputs = @('next', 'subfolder')
    $outputRow = & $addChoice 46 (Get-Text 'Settings.Output') $outputs @($outputs | ForEach-Object { Get-Text "Settings.Output.$_" }) $Settings.OutputFolder
    $levels = @('high', 'standard', 'small')
    $levelTexts = @($levels | ForEach-Object { Get-Text "Settings.Quality.$_" })
    $videoRow = & $addChoice 78 (Get-Text 'Settings.VideoQuality') $levels $levelTexts $Settings.VideoQuality
    $imageRow = & $addChoice 110 (Get-Text 'Settings.ImageQuality') $levels $levelTexts $Settings.ImageQuality
    $bitrates = @(128, 192, 256, 320)
    $audioRow = & $addChoice 142 (Get-Text 'Settings.AudioBitrate') $bitrates @($bitrates | ForEach-Object { Get-Text 'Settings.Bitrate' @($_) }) $Settings.AudioBitrate
    $keepOpen = New-DialogControl CheckBox (Get-Text 'Settings.KeepWindowOpen') 12 180 436 24
    $keepOpen.Checked = [bool]$Settings.KeepWindowOpen
    $ok = New-DialogControl Button (Get-Text 'Settings.Ok') 262 222 90 28
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-DialogControl Button (Get-Text 'Dialog.Cancel') 358 222 90 28
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    $form.Controls.AddRange(@($keepOpen, $ok, $cancel))

    $script:DialogResult = $null
    $ok.Add_Click({
            $script:DialogResult = @{
                Language = $languageRow.Values[$languageRow.Box.SelectedIndex]
                Settings = [pscustomobject][ordered]@{
                    KeepWindowOpen = $keepOpen.Checked
                    OutputFolder   = $outputRow.Values[$outputRow.Box.SelectedIndex]
                    VideoQuality   = $videoRow.Values[$videoRow.Box.SelectedIndex]
                    ImageQuality   = $imageRow.Values[$imageRow.Box.SelectedIndex]
                    AudioBitrate   = [int]$audioRow.Values[$audioRow.Box.SelectedIndex]
                }
            }
        })

    Show-DialogForm $form
    $script:DialogResult
}

function Show-TargetDialog {
    # Windows only: asks for a target file size or a video bitrate once per
    # run. Returns @{ Mode = 'Size'|'Bitrate'; Value } or $null when cancelled.
    param([int]$FileCount = 1)

    $form = New-DialogForm -Title (Get-Text 'Target.Title') -Height 220
    $count = New-DialogControl Label (Get-Text 'Dialog.Files' @($FileCount)) 12 10 376 20
    $sizeOption = New-DialogControl RadioButton (Get-Text 'Target.Size') 12 40 230 24
    $sizeOption.Checked = $true
    $sizeBox = New-DialogControl TextBox '25' 250 40 90 23
    $bitrateOption = New-DialogControl RadioButton (Get-Text 'Target.Bitrate') 12 72 230 24
    $bitrateBox = New-DialogControl TextBox '2500' 250 72 90 23
    $bitrateBox.Enabled = $false
    $sizeOption.Add_CheckedChanged({ $sizeBox.Enabled = $sizeOption.Checked; $bitrateBox.Enabled = -not $sizeOption.Checked })
    $hint = New-DialogControl Label ((Get-Text 'Target.HintSize') + "`n" + (Get-Text 'Target.HintPasses')) 12 108 376 60
    $hint.ForeColor = [System.Drawing.SystemColors]::GrayText
    $ok = New-DialogControl Button (Get-Text 'Target.Ok') 206 178 90 28
    $cancel = New-DialogControl Button (Get-Text 'Dialog.Cancel') 302 178 90 28
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    $form.Controls.AddRange(@($count, $sizeOption, $sizeBox, $bitrateOption, $bitrateBox, $hint, $ok, $cancel))

    $script:DialogResult = $null
    $ok.Add_Click({
            try {
                $mode = 'Bitrate'
                $box = $bitrateBox
                if ($sizeOption.Checked) { $mode = 'Size'; $box = $sizeBox }
                $limits = Get-TargetLimits -Mode $mode
                $value = ConvertTo-Number $box.Text -Minimum $limits.Minimum -Maximum $limits.Maximum
                $script:DialogResult = @{ Mode = $mode; Value = $value }
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $form.Close()
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, $form.Text, 'OK', 'Warning') | Out-Null
            }
        })

    Show-DialogForm $form
    $script:DialogResult
}

#endregion

Export-ModuleMember -Function *-*
