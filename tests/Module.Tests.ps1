BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\FFmpegContextMenu.psm1') -Force
    Set-Language en

    function New-Media($Video, $Audio, $Duration = 10.0) {
        [pscustomobject]@{ Duration = $Duration; Video = $Video; Audio = $Audio }
    }
    function New-VideoInfo($Codec = 'h264', $Width = 1920, $Height = 1080, $FrameRate = 30.0) {
        [pscustomobject]@{ Codec = $Codec; Width = $Width; Height = $Height; FrameRate = $FrameRate }
    }
    function New-AudioInfo($Codec = 'aac', $SampleRate = 48000, $Channels = 2) {
        [pscustomobject]@{ Codec = $Codec; SampleRate = $SampleRate; Channels = $Channels }
    }
}

AfterAll { Set-Language en }

Describe 'Translations' {
    It 'every language file has exactly the keys of en.psd1 and the same placeholders' {
        $english = Import-PowerShellDataFile (Join-Path $PSScriptRoot '..\src\i18n\en.psd1')
        foreach ($language in Get-SupportedLanguage) {
            $strings = Import-PowerShellDataFile (Join-Path $PSScriptRoot "..\src\i18n\$language.psd1")
            @($english.Keys | Where-Object { -not $strings.ContainsKey($_) }) | Should -BeNullOrEmpty -Because "$language is missing keys"
            @($strings.Keys | Where-Object { -not $english.ContainsKey($_) }) | Should -BeNullOrEmpty -Because "$language has extra keys"
            foreach ($key in $english.Keys) {
                $expected = @([regex]::Matches($english[$key], '\{\d+[^}]*\}') | ForEach-Object Value | Sort-Object)
                $actual = @([regex]::Matches($strings[$key], '\{\d+[^}]*\}') | ForEach-Object Value | Sort-Object)
                $actual | Should -Be $expected -Because "$language $key"
            }
        }
    }

    It 'every action, menu and localized suffix has a text' {
        foreach ($language in Get-SupportedLanguage) {
            Set-Language $language
            foreach ($action in Get-FFmpegAction) { $action.Label | Should -Not -BeNullOrEmpty }
            foreach ($kind in 'Video', 'Audio', 'Image', 'Folder') { Get-MenuTree -Kind $kind | ForEach-Object { $_.Label | Should -Not -BeNullOrEmpty } }
        }
        Set-Language en
    }

    It 'switches labels and suffixes with the language' {
        Set-Language de
        (Get-FFmpegAction 'trim').Label | Should -Be 'Schneiden…'
        (Get-FFmpegAction 'trim').Suffix | Should -Be '_schnitt'
        (Get-MenuTree -Kind Audio).Label | Should -Be 'Umwandeln'
        Set-Language en
        (Get-FFmpegAction 'trim').Label | Should -Be 'Trim…'
        (Get-FFmpegAction 'trim').Suffix | Should -Be '_trimmed'
    }

    It 'resolves the language: explicit, then language.txt, then English as fallback' {
        Resolve-Language -Language de | Should -Be 'de'
        { Resolve-Language -Language fr } | Should -Throw
        Set-Content -LiteralPath (Join-Path $TestDrive 'language.txt') -Value 'de'
        Resolve-Language -InstallRoot $TestDrive | Should -Be 'de'
        Set-Content -LiteralPath (Join-Path $TestDrive 'language.txt') -Value 'xx'
        Resolve-Language -InstallRoot $TestDrive | Should -BeIn (Get-SupportedLanguage)
    }

    It 'knows the "Send to" shortcut names of all languages' {
        Get-SendToShortcutNames | Should -Be @('FFmpeg – Merge.lnk', 'FFmpeg – Zusammenfügen.lnk')
    }
}

Describe 'Actions and menus' {
    It 'every action in a menu is defined' {
        foreach ($kind in 'Video', 'Audio', 'Image', 'Folder') {
            foreach ($menu in Get-MenuTree -Kind $kind) {
                foreach ($id in $menu.Actions) { { Get-FFmpegAction $id } | Should -Not -Throw }
            }
        }
    }

    It 'the folder menu offers no trim, but custom resolution' {
        $ids = Get-MenuTree -Kind Folder | ForEach-Object { $_.Actions }
        $ids | Should -Not -Contain 'trim'
        $ids | Should -Contain 'scale-custom'
        Get-MenuTree -Kind Video | ForEach-Object { $_.Actions } | Should -Contain 'trim'
    }

    It 'Compress offers qualities, a target size, 4K, WQHD, 1080p, 720p, 480p and a custom resolution' {
        (Get-MenuTree -Kind Video | Where-Object Id -eq 'compress').Actions |
            Should -Be @('compress-high', 'compress-medium', 'compress-small', 'compress-target', 'scale-2160', 'scale-1440', 'scale-1080', 'scale-720', 'scale-480', 'scale-custom')
    }

    It 'video files convert to video formats; audio formats are under Extract audio only' {
        foreach ($kind in 'Video', 'Folder') {
            $menus = @(Get-MenuTree -Kind $kind)
            ($menus | Where-Object Id -eq 'convert').Actions | Should -Be @('convert-mp4', 'convert-hevc', 'convert-mkv', 'convert-webm', 'convert-mov', 'convert-gif')
            ($menus | Where-Object Id -eq 'extract').Actions | Should -Be @('audio-mp3', 'audio-m4a', 'audio-opus', 'audio-ogg', 'audio-wma', 'audio-flac', 'audio-alac', 'audio-wav', 'audio-aiff')
        }
    }

    It 'the audio menu contains audio actions only' {
        foreach ($id in Get-MenuTree -Kind Audio | ForEach-Object { $_.Actions }) {
            (Get-FFmpegAction $id).Inputs | Should -Be 'Any'
        }
    }

    It 'the image menu converts, resizes and rotates pictures only' {
        $menus = @(Get-MenuTree -Kind Image)
        $menus.Id | Should -Be @('convert', 'resize', 'rotate')
        foreach ($id in $menus | ForEach-Object { $_.Actions }) {
            (Get-FFmpegAction $id).Inputs | Should -Be 'Image'
        }
    }

    It 'the folder menu converts and resizes pictures, but does not rotate them' {
        $folder = @(Get-MenuTree -Kind Folder)
        ($folder | Where-Object Id -eq 'image-convert').Actions | Should -Be @('image-jpg', 'image-png', 'image-webp')
        ($folder | Where-Object Id -eq 'image-resize').Actions | Should -Be @('image-3840', 'image-2560', 'image-1920', 'image-1280', 'image-640', 'image-custom')
        $folder | ForEach-Object { $_.Actions } | Should -Not -Contain 'image-rotate-cw'
    }

    It 'Convert does not offer the format a <Extension> file already has' -TestCases @(
        @{ Extension = '.jpg'; Kind = 'Image'; Expected = @('image-png', 'image-webp') }
        @{ Extension = '.JPEG'; Kind = 'Image'; Expected = @('image-png', 'image-webp') }
        @{ Extension = '.png'; Kind = 'Image'; Expected = @('image-jpg', 'image-webp') }
        @{ Extension = '.heic'; Kind = 'Image'; Expected = @('image-jpg', 'image-png', 'image-webp') }
        @{ Extension = '.mp4'; Kind = 'Video'; Expected = @('convert-hevc', 'convert-mkv', 'convert-webm', 'convert-mov', 'convert-gif') }
        @{ Extension = '.mp3'; Kind = 'Audio'; Expected = @('audio-m4a', 'audio-opus', 'audio-ogg', 'audio-wma', 'audio-flac', 'audio-alac', 'audio-wav', 'audio-aiff') }
        @{ Extension = '.aif'; Kind = 'Audio'; Expected = @('audio-mp3', 'audio-m4a', 'audio-opus', 'audio-ogg', 'audio-wma', 'audio-flac', 'audio-alac', 'audio-wav') }
    ) {
        (Get-MenuTree -Kind $Kind -Extension $Extension | Where-Object Id -eq 'convert').Actions | Should -Be $Expected
    }

    It 'rejects unknown actions' {
        { Get-FFmpegAction 'does-not-exist' } | Should -Throw
    }
}

Describe 'Get-RegistryEntries' {
    BeforeAll {
        $launcher = 'C:\Users\Test User\AppData\Local\FFmpegContextMenu\FFmpegContextMenu.exe'
        $entries = @(Get-RegistryEntries -LauncherPath $launcher)
        $commands = @($entries | Where-Object { $_.Key -like '*\command' })
    }

    It 'adds the FFmpeg menu to folders, the folder background and drives' {
        foreach ($key in 'Directory', 'Directory\Background', 'Drive') {
            $top = $entries | Where-Object { $_.Key -eq "Software\Classes\$key\shell\FFmpegContextMenu" }
            $top.Values.MUIVerb | Should -Be 'FFmpeg'
            $top.Values.ExtendedSubCommandsKey | Should -Be 'FFmpegContextMenu\Menus\Folder'
        }
    }

    It 'registers the menu per extension (<Extension> -> <Tree>), independent of PerceivedType' -TestCases @(
        @{ Extension = '.mp4'; Tree = 'Video-mp4' }
        @{ Extension = '.mkv'; Tree = 'Video-mkv' }
        @{ Extension = '.ts'; Tree = 'Video' }
        @{ Extension = '.flv'; Tree = 'Video' }
        @{ Extension = '.mp3'; Tree = 'Audio-mp3' }
        @{ Extension = '.opus'; Tree = 'Audio-opus' }
        @{ Extension = '.ape'; Tree = 'Audio' }
        @{ Extension = '.jpg'; Tree = 'Image-jpg' }
        @{ Extension = '.jpeg'; Tree = 'Image-jpg' }
        @{ Extension = '.png'; Tree = 'Image-png' }
        @{ Extension = '.heic'; Tree = 'Image' }
        @{ Extension = '.webp'; Tree = 'Image-webp' }
    ) {
        $top = $entries | Where-Object { $_.Key -eq "Software\Classes\SystemFileAssociations\$Extension\shell\FFmpegContextMenu" }
        $top.Values.MUIVerb | Should -Be 'FFmpeg'
        $top.Values.ExtendedSubCommandsKey | Should -Be "FFmpegContextMenu\Menus\$Tree"
        @($entries | Where-Object { $_.Key -like 'Software\Classes\SystemFileAssociations\video\*' -or $_.Key -like 'Software\Classes\SystemFileAssociations\audio\*' }).Count | Should -Be 0
    }

    It 'every submenu reference points to existing verbs' {
        foreach ($entry in $entries | Where-Object { $_.Values.Contains('ExtendedSubCommandsKey') }) {
            $target = 'Software\Classes\' + $entry.Values.ExtendedSubCommandsKey + '\shell\'
            @($entries | Where-Object { $_.Key.StartsWith($target) }).Count | Should -BeGreaterThan 0 -Because $entry.Key
        }
    }

    It 'all menu levels lift the 15-file limit; only trim and the settings are limited to one file' {
        foreach ($entry in $entries | Where-Object { $_.Values.Contains('MultiSelectModel') }) {
            if ($entry.Key -like '*-trim' -or $entry.Key -like '*-settings') { $entry.Values.MultiSelectModel | Should -Be 'Single' }
            else { $entry.Values.MultiSelectModel | Should -Be 'Player' -Because $entry.Key }
        }
    }

    It 'every FFmpeg menu ends with Settings… below a separator' {
        foreach ($tree in Get-MenuLocations | ForEach-Object { $_.Tree } | Select-Object -Unique) {
            $verbs = @($entries | Where-Object { $_.Key -like "*\Menus\$tree\shell\*" -and $_.Key -notlike '*\command' })
            $last = $verbs[-1]
            $last.Key | Should -BeLike '*\99-settings' -Because $tree
            $last.Values.CommandFlags | Should -Be 0x20
            $last.Values.CommandFlags | Should -BeOfType [int]
            ($entries | Where-Object Key -eq "$($last.Key)\command").Values[''] | Should -Be ('"' + $launcher + '" -Settings')
        }
    }

    It 'file verbs pass %1, folder verbs -Folder %V' {
        foreach ($command in $commands | Where-Object { $_.Key -notlike '*-settings\command' }) {
            $line = $command.Values['']
            $line | Should -BeLike ('"' + $launcher + '" -Action *')
            if ($command.Key -like '*\Menus\Folder.*') { $line | Should -BeLike '* -Folder "%V"' }
            else { $line | Should -BeLike '* "%1"' }
        }
    }

    It 'commands use known actions only' {
        foreach ($command in $commands | Where-Object { $_.Key -notlike '*-settings\command' }) {
            $command.Values[''] -match '-Action ([a-z0-9-]+)' | Should -BeTrue
            { Get-FFmpegAction $Matches[1] } | Should -Not -Throw
        }
    }

    It 'verbs are numbered so Explorer shows them in menu order' {
        $verbs = $entries | Where-Object { $_.Key -like '*\Menus\Video.convert\shell\*' -and $_.Key -notlike '*\command' }
        ($verbs.Key | ForEach-Object { Split-Path $_ -Leaf }) | Should -Be @(
            '01-convert-mp4', '02-convert-hevc', '03-convert-mkv', '04-convert-webm', '05-convert-mov', '06-convert-gif')
        $jpg = $entries | Where-Object { $_.Key -like '*\Menus\Image-jpg.convert\shell\*' -and $_.Key -notlike '*\command' }
        ($jpg.Key | ForEach-Object { Split-Path $_ -Leaf }) | Should -Be @('01-image-png', '02-image-webp')
    }

    It 'all keys lie below the roots that uninstalling removes' {
        $roots = Get-RegistryRootKeys
        foreach ($entry in $entries) {
            @($roots | Where-Object { $entry.Key -eq $_ -or $entry.Key.StartsWith($_ + '\') }).Count | Should -Be 1 -Because $entry.Key
        }
    }

    It 'has no icons unless they were drawn' {
        @($entries | Where-Object { $_.Values.Contains('Icon') }).Count | Should -Be 0
    }

    It 'gives every entry an icon that New-MenuIcons draws' {
        $folder = Join-Path $TestDrive 'icons'
        New-MenuIcons -Folder $folder | Should -BeTrue
        $withIcons = @(Get-RegistryEntries -LauncherPath $launcher -IconFolder $folder)
        foreach ($entry in $withIcons | Where-Object { $_.Values.Contains('MUIVerb') }) {
            $entry.Values.Icon | Should -BeLike "$folder\*.ico" -Because $entry.Key
            Test-Path -LiteralPath $entry.Values.Icon | Should -BeTrue -Because $entry.Key
        }
        (Get-FFmpegAction 'merge').Icon | Should -Be 'ffmpeg'
        Test-Path -LiteralPath (Join-Path $folder 'ffmpeg.ico') | Should -BeTrue
        # ICO header: reserved 0, type 1 (icon), six sizes
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $folder 'rotate-ccw.ico'))
        [BitConverter]::ToUInt16($bytes, 2) | Should -Be 1
        [BitConverter]::ToUInt16($bytes, 4) | Should -Be 6
    }

    It 'accepts only plausible .ico files as the FFmpeg logo and keeps the drawn icon offline' {
        $folder = Join-Path $TestDrive 'logo'
        New-MenuIcons -Folder $folder | Should -BeTrue
        $drawn = [System.IO.File]::ReadAllBytes((Join-Path $folder 'ffmpeg.ico'))
        Test-IconFile $drawn | Should -BeTrue
        Test-IconFile ([System.Text.Encoding]::ASCII.GetBytes('<html>not found</html>')) | Should -BeFalse
        Test-IconFile ($drawn[0..40]) | Should -BeFalse
        Test-IconFile @() | Should -BeFalse
        Install-FFmpegLogo -Folder $folder -Url 'http://127.0.0.1:9/favicon.ico' | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $folder 'ffmpeg-logo.ico') | Should -BeFalse
    }

    It 'the FFmpeg entries use the official logo once it is there, all others keep their icons' {
        $folder = Join-Path $TestDrive 'with-logo'
        New-MenuIcons -Folder $folder | Should -BeTrue
        Copy-Item -LiteralPath (Join-Path $folder 'ffmpeg.ico') -Destination (Join-Path $folder 'ffmpeg-logo.ico')
        $withLogo = @(Get-RegistryEntries -LauncherPath $launcher -IconFolder $folder)
        $top = $withLogo | Where-Object { $_.Key -eq 'Software\Classes\SystemFileAssociations\.jpg\shell\FFmpegContextMenu' }
        $top.Values.Icon | Should -Be (Join-Path $folder 'ffmpeg-logo.ico')
        @($withLogo | Where-Object { $_.Values.Icon -like '*\ffmpeg.ico' }).Count | Should -Be 0
        ($withLogo | Where-Object { $_.Key -like '*\Menus\Video\shell\01-convert' }).Values.Icon | Should -Be (Join-Path $folder 'convert.ico')
    }

    It 'uses the labels of the current language' {
        Set-Language de
        $german = @(Get-RegistryEntries -LauncherPath $launcher)
        Set-Language en
        ($german | Where-Object { $_.Key -like '*\Menus\Video\shell\01-convert' }).Values.MUIVerb | Should -Be 'Umwandeln'
        ($entries | Where-Object { $_.Key -like '*\Menus\Video\shell\01-convert' }).Values.MUIVerb | Should -Be 'Convert'
    }
}

Describe 'Settings' {
    It 'uses the defaults without a settings file' {
        (Get-Settings -InstallRoot (Join-Path $TestDrive 'nothing')).KeepWindowOpen | Should -BeFalse
        (Get-Settings).KeepWindowOpen | Should -BeFalse
    }

    It 'writes the defaults once and keeps changes on reinstall' {
        $root = Join-Path $TestDrive 'install'
        New-Item -ItemType Directory -Path $root | Out-Null
        Initialize-SettingsFile -InstallRoot $root
        (Get-Settings -InstallRoot $root).KeepWindowOpen | Should -BeFalse
        Set-Content -LiteralPath (Join-Path $root 'settings.json') -Value '{ "KeepWindowOpen": true }'
        Initialize-SettingsFile -InstallRoot $root
        (Get-Settings -InstallRoot $root).KeepWindowOpen | Should -BeTrue
    }

    It 'ignores values of the wrong type and broken files' {
        $root = Join-Path $TestDrive 'odd'
        New-Item -ItemType Directory -Path $root | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'settings.json') -Value '{ "KeepWindowOpen": "false" }'
        (Get-Settings -InstallRoot $root).KeepWindowOpen | Should -BeFalse
        Set-Content -LiteralPath (Join-Path $root 'settings.json') -Value '{ KeepWindowOpen: '
        (Get-Settings -InstallRoot $root -WarningAction SilentlyContinue).KeepWindowOpen | Should -BeFalse
    }

    It 'accepts only the allowed values, in their own spelling' {
        $root = Join-Path $TestDrive 'values'
        New-Item -ItemType Directory -Path $root | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'settings.json') -Value '{ "VideoQuality": "High", "ImageQuality": "best", "AudioBitrate": 256, "OutputFolder": "subfolder" }'
        $settings = Get-Settings -InstallRoot $root
        $settings.VideoQuality | Should -BeExactly 'high'
        $settings.ImageQuality | Should -Be 'standard'
        $settings.AudioBitrate | Should -Be 256
        $settings.AudioBitrate | Should -BeOfType [int]
        $settings.OutputFolder | Should -Be 'subfolder'
        Set-Content -LiteralPath (Join-Path $root 'settings.json') -Value '{ "AudioBitrate": 200 }'
        (Get-Settings -InstallRoot $root).AudioBitrate | Should -Be 192
    }

    It 'saves readable JSON that reads back the same' {
        $root = Join-Path $TestDrive 'save'
        New-Item -ItemType Directory -Path $root | Out-Null
        $wanted = [pscustomobject]@{ KeepWindowOpen = $true; OutputFolder = 'subfolder'; VideoQuality = 'small'; ImageQuality = 'high'; AudioBitrate = 320 }
        Save-Settings -InstallRoot $root -Settings $wanted
        $text = [System.IO.File]::ReadAllText((Join-Path $root 'settings.json'))
        $text | Should -Match '"KeepWindowOpen": true,'
        $text | Should -Match '"AudioBitrate": 320'
        $read = Get-Settings -InstallRoot $root
        foreach ($name in 'KeepWindowOpen', 'OutputFolder', 'VideoQuality', 'ImageQuality', 'AudioBitrate') { $read.$name | Should -Be $wanted.$name }
    }

    It 'puts results next to the original or into its FFmpeg subfolder' {
        $next = [pscustomobject]@{ OutputFolder = 'next' }
        $sub = [pscustomobject]@{ OutputFolder = 'subfolder' }
        Get-OutputDirectory -InputPath 'C:\Videos\a.mov' -Settings $next | Should -BeNullOrEmpty
        Get-OutputDirectory -InputPath 'C:\Videos\a.mov' -Settings $sub | Should -Be 'C:\Videos\FFmpeg'
        Get-OutputPath -InputPath (Join-Path $TestDrive 'a.mov') -Suffix '_720p' -Extension '.mp4' -Directory (Join-Path $TestDrive 'FFmpeg') |
            Should -Be (Join-Path $TestDrive 'FFmpeg\a_720p.mp4')
    }

    It 'quality levels change the encoder settings: <Setting> = <Value>' -TestCases @(
        @{ Setting = 'VideoQuality'; Value = 'high'; Action = 'convert-mp4'; Output = 'b.mp4'; Pattern = '-crf 18 ' }
        @{ Setting = 'VideoQuality'; Value = 'standard'; Action = 'convert-mp4'; Output = 'b.mp4'; Pattern = '-crf 20 ' }
        @{ Setting = 'VideoQuality'; Value = 'small'; Action = 'convert-hevc'; Output = 'b.mp4'; Pattern = '-crf 28 ' }
        @{ Setting = 'VideoQuality'; Value = 'small'; Action = 'convert-mov'; Output = 'b.mov'; Pattern = '-crf 23 ' }
        @{ Setting = 'ImageQuality'; Value = 'high'; Action = 'image-jpg'; Output = 'b.jpg'; Pattern = '-q:v 1 -qmin 1 b\.jpg$' }
        @{ Setting = 'ImageQuality'; Value = 'small'; Action = 'image-webp'; Output = 'b.webp'; Pattern = '-quality 75 b\.webp$' }
        @{ Setting = 'AudioBitrate'; Value = 128; Action = 'audio-mp3'; Output = 'b.mp3'; Pattern = '-c:a libmp3lame -q:a 5 ' }
        @{ Setting = 'AudioBitrate'; Value = 320; Action = 'audio-mp3'; Output = 'b.mp3'; Pattern = '-c:a libmp3lame -b:a 320k ' }
        @{ Setting = 'AudioBitrate'; Value = 256; Action = 'audio-m4a'; Output = 'b.m4a'; Pattern = '-c:a aac -b:a 256k ' }
        @{ Setting = 'AudioBitrate'; Value = 128; Action = 'audio-wma'; Output = 'b.wma'; Pattern = '-c:a wmav2 -b:a 128k ' }
    ) {
        $settings = Get-Settings
        $settings.$Setting = $Value
        (Get-FFmpegArguments -ActionId $Action -InputPath 'a.png' -OutputPath $Output -Settings $settings) -join ' ' | Should -Match $Pattern
    }

    It 'the defaults keep the previous encoder settings' {
        (Get-FFmpegArguments -ActionId 'audio-mp3' -InputPath 'a' -OutputPath 'b.mp3') -join ' ' | Should -Match '-q:a 2 '
        (Get-FFmpegArguments -ActionId 'image-webp' -InputPath 'a.png' -OutputPath 'b.webp') -join ' ' | Should -Match '-quality 90 '
        (Get-FFmpegArguments -ActionId 'convert-hevc' -InputPath 'a' -OutputPath 'b.mp4') -join ' ' | Should -Match '-crf 26 '
    }
}

Describe 'Read-JobFile' {
    It 'reads the action, files and folders' {
        $file = Join-Path $TestDrive 'a.job'
        [System.IO.File]::WriteAllText($file, "convert-mp4`nF|C:\Videos\Ürlaub 1.mov`nD|D:\`n", (New-Object System.Text.UTF8Encoding $false))
        $job = Read-JobFile -Path $file
        $job.Action | Should -Be 'convert-mp4'
        $job.Items.Count | Should -Be 2
        $job.Items[0].Path | Should -Be 'C:\Videos\Ürlaub 1.mov'
        $job.Items[0].Folder | Should -BeFalse
        $job.Items[1].Folder | Should -BeTrue
    }
}

Describe 'Resolve-InputFiles' {
    BeforeEach {
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        foreach ($name in 'clip10.mov', 'clip2.avi', 'clip1.mp4', 'song.mp3', 'notes.txt', 'photo.jpeg', 'logo.png') {
            Set-Content -LiteralPath (Join-Path $dir $name) -Value 'x'
        }
        New-Item -ItemType Directory -Path (Join-Path $dir 'sub') | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'sub\deep.mp4') -Value 'x'
    }

    It 'folder: only matching files directly inside, natural order, target format skipped' {
        $files = @(Resolve-InputFiles -Action (Get-FFmpegAction 'convert-mp4') -Items @([pscustomobject]@{ Path = $dir; Folder = $true }))
        ($files | ForEach-Object { Split-Path $_.Path -Leaf }) | Should -Be @('clip1.mp4', 'clip2.avi', 'clip10.mov')
        $files[0].SkipReason | Should -Be 'already MP4'
        $files[1].SkipReason | Should -BeNullOrEmpty
    }

    It 'folder: audio actions take video and audio files' {
        $files = @(Resolve-InputFiles -Action (Get-FFmpegAction 'audio-flac') -Items @([pscustomobject]@{ Path = $dir; Folder = $true }))
        ($files | ForEach-Object { Split-Path $_.Path -Leaf }) | Should -Be @('clip1.mp4', 'clip2.avi', 'clip10.mov', 'song.mp3')
        @($files | Where-Object { $_.SkipReason }).Count | Should -Be 0
    }

    It 'repairs a folder path with a trailing quote (drive root)' {
        $files = @(Resolve-InputFiles -Action (Get-FFmpegAction 'mute') -Items @([pscustomobject]@{ Path = ($dir + '"'); Folder = $true }))
        $files.Count | Should -Be 3
    }

    It 'selected files: duplicates removed, missing and unsuitable ones with a reason' {
        $items = @(
            [pscustomobject]@{ Path = (Join-Path $dir 'clip2.avi'); Folder = $false }
            [pscustomobject]@{ Path = (Join-Path $dir 'clip2.avi'); Folder = $false }
            [pscustomobject]@{ Path = (Join-Path $dir 'song.mp3'); Folder = $false }
            [pscustomobject]@{ Path = (Join-Path $dir 'gone.mov'); Folder = $false }
        )
        $files = @(Resolve-InputFiles -Action (Get-FFmpegAction 'scale-720') -Items $items)
        $files.Count | Should -Be 3
        ($files | Where-Object { $_.Path -like '*clip2.avi' }).SkipReason | Should -BeNullOrEmpty
        ($files | Where-Object { $_.Path -like '*song.mp3' }).SkipReason | Should -Be 'not a video file'
        ($files | Where-Object { $_.Path -like '*gone.mov' }).SkipReason | Should -Be 'file not found'
    }

    It 'folder: image actions take pictures only; JPEG counts as JPG' {
        $files = @(Resolve-InputFiles -Action (Get-FFmpegAction 'image-jpg') -Items @([pscustomobject]@{ Path = $dir; Folder = $true }))
        ($files | ForEach-Object { Split-Path $_.Path -Leaf }) | Should -Be @('logo.png', 'photo.jpeg')
        $files[0].SkipReason | Should -BeNullOrEmpty
        $files[1].SkipReason | Should -Be 'already JPG'
    }

    It 'selected files: pictures and videos do not mix' {
        $picture = [pscustomobject]@{ Path = (Join-Path $dir 'logo.png'); Folder = $false }
        $video = [pscustomobject]@{ Path = (Join-Path $dir 'clip1.mp4'); Folder = $false }
        (Resolve-InputFiles -Action (Get-FFmpegAction 'scale-720') -Items @($picture)).SkipReason | Should -Be 'not a video file'
        (Resolve-InputFiles -Action (Get-FFmpegAction 'audio-mp3') -Items @($picture)).SkipReason | Should -Be 'not a video or audio file'
        (Resolve-InputFiles -Action (Get-FFmpegAction 'image-1920') -Items @($video)).SkipReason | Should -Be 'not an image'
    }
}

Describe 'Output names' {
    It 'puts the output next to the input and appends _1, _2 on conflicts' {
        $source = Join-Path $TestDrive 'holiday.mov'
        Set-Content -LiteralPath $source -Value 'x'
        Get-OutputPath -InputPath $source -Suffix '_720p' -Extension '.mp4' | Should -Be (Join-Path $TestDrive 'holiday_720p.mp4')
        Set-Content -LiteralPath (Join-Path $TestDrive 'holiday_720p.mp4') -Value 'x'
        Set-Content -LiteralPath (Join-Path $TestDrive 'holiday_720p_1.mp4') -Value 'x'
        Get-OutputPath -InputPath $source -Suffix '_720p' -Extension '.mp4' | Should -Be (Join-Path $TestDrive 'holiday_720p_2.mp4')
    }

    It 'never overwrites the input itself' {
        $source = Join-Path $TestDrive 'film.mkv'
        Set-Content -LiteralPath $source -Value 'x'
        Get-OutputPath -InputPath $source -Suffix '' | Should -Be (Join-Path $TestDrive 'film_1.mkv')
    }

    It 'trim without re-encoding keeps the extension, otherwise MP4' {
        $trim = Get-FFmpegAction 'trim'
        Get-OutputExtension -Action $trim -InputPath 'x.mkv' -Options @{ Fast = $true } | Should -Be '.mkv'
        Get-OutputExtension -Action $trim -InputPath 'x.mkv' -Options @{ Fast = $false } | Should -Be '.mp4'
    }

    It 'custom resolution names the file after the resolution' {
        $custom = Get-FFmpegAction 'scale-custom'
        Get-OutputSuffix -Action $custom -Options @{ Resolution = '900' } | Should -Be '_900p'
        Get-OutputSuffix -Action $custom -Options @{ Resolution = '1600x900' } | Should -Be '_1600x900'
        Get-OutputSuffix -Action (Get-FFmpegAction 'scale-1440') | Should -Be '_1440p'
    }

    It 'image actions keep the format, except formats FFmpeg cannot write' {
        $resize = Get-FFmpegAction 'image-1920'
        $resize.Suffix | Should -Be '_1920px'
        Get-OutputExtension -Action $resize -InputPath 'x.png' | Should -Be '.png'
        Get-OutputExtension -Action $resize -InputPath 'x.JPEG' | Should -Be '.JPEG'
        Get-OutputExtension -Action $resize -InputPath 'x.HEIC' | Should -Be '.jpg'
        Get-OutputExtension -Action (Get-FFmpegAction 'image-rotate-cw') -InputPath 'x.avif' | Should -Be '.jpg'
        Get-OutputExtension -Action (Get-FFmpegAction 'image-webp') -InputPath 'x.heic' | Should -Be '.webp'
    }

    It 'custom picture size names the file after the size' {
        $custom = Get-FFmpegAction 'image-custom'
        Get-OutputSuffix -Action $custom -Options @{ Size = '1000' } | Should -Be '_1000px'
        Get-OutputSuffix -Action $custom -Options @{ Size = '1600x900' } | Should -Be '_1600x900'
        Get-OutputExtension -Action $custom -InputPath 'x.png' | Should -Be '.png'
    }
}

Describe 'Times' {
    It 'reads <Text> as <Seconds> s' -TestCases @(
        @{ Text = '90'; Seconds = 90 }
        @{ Text = '1:30'; Seconds = 90 }
        @{ Text = '01:02:03.5'; Seconds = 3723.5 }
        @{ Text = ' 12,25 '; Seconds = 12.25 }
        @{ Text = '0:00'; Seconds = 0 }
    ) {
        ConvertTo-Seconds $Text | Should -Be $Seconds
    }

    It 'rejects <Text>' -TestCases @(@{ Text = '' }, @{ Text = 'abc' }, @{ Text = '1:75' }, @{ Text = '1:2:3:4' }, @{ Text = '-5' }) {
        { ConvertTo-Seconds $Text } | Should -Throw
    }

    It 'formats for FFmpeg and for people' {
        Format-Seconds 12.5 | Should -Be '12.5'
        Format-Seconds 3 | Should -Be '3'
        Format-Timestamp 75.9 | Should -Be '1:15'
        Format-Timestamp 3723 | Should -Be '1:02:03'
    }

    It 'error messages follow the language' {
        Set-Language de
        { ConvertTo-Seconds 'abc' } | Should -Throw '*Ungültige Zeitangabe*'
        Set-Language en
        { ConvertTo-Seconds 'abc' } | Should -Throw '*Invalid time*'
    }
}

Describe 'ConvertFrom-ResolutionText' {
    It 'reads <Text> as short side <ShortSide> / box <Width>x<Height>' -TestCases @(
        @{ Text = '900'; ShortSide = 900; Width = $null; Height = $null }
        @{ Text = ' 1440p '; ShortSide = 1440; Width = $null; Height = $null }
        @{ Text = '1600x900'; ShortSide = $null; Width = 1600; Height = 900 }
        @{ Text = '1601 X 901'; ShortSide = $null; Width = 1600; Height = 900 }
        @{ Text = '1280×720'; ShortSide = $null; Width = 1280; Height = 720 }
        @{ Text = '1280*720'; ShortSide = $null; Width = 1280; Height = 720 }
    ) {
        $resolution = ConvertFrom-ResolutionText $Text
        $resolution.ShortSide | Should -Be $ShortSide
        $resolution.Width | Should -Be $Width
        $resolution.Height | Should -Be $Height
    }

    It 'rejects <Text>' -TestCases @(@{ Text = '' }, @{ Text = 'hd' }, @{ Text = '8' }, @{ Text = '10000' }, @{ Text = '1600x' }, @{ Text = '1600x900x2' }) {
        { ConvertFrom-ResolutionText $Text } | Should -Throw '*Invalid resolution*'
    }
}

Describe 'ConvertFrom-ImageSizeText' {
    It 'reads <Text> as box <Width>x<Height>' -TestCases @(
        @{ Text = '1000'; Width = 1000; Height = 1000; Suffix = '_1000px' }
        @{ Text = ' 999 px '; Width = 999; Height = 999; Suffix = '_999px' }
        @{ Text = '1600x900'; Width = 1600; Height = 900; Suffix = '_1600x900' }
        @{ Text = '1601 X 901'; Width = 1601; Height = 901; Suffix = '_1601x901' }
        @{ Text = '1280×720'; Width = 1280; Height = 720; Suffix = '_1280x720' }
    ) {
        $size = ConvertFrom-ImageSizeText $Text
        $size.Width | Should -Be $Width
        $size.Height | Should -Be $Height
        $size.Suffix | Should -Be $Suffix
    }

    It 'rejects <Text>' -TestCases @(@{ Text = '' }, @{ Text = 'big' }, @{ Text = '8' }, @{ Text = '16384' }, @{ Text = '1600x' }, @{ Text = '900p' }) {
        { ConvertFrom-ImageSizeText $Text } | Should -Throw '*Invalid size*'
    }
}

Describe 'ConvertFrom-FFprobeJson' {
    It 'reads duration, video and audio track and ignores cover pictures' {
        $json = @'
{ "streams": [
    { "codec_type": "video", "codec_name": "mjpeg", "width": 600, "height": 600, "r_frame_rate": "90000/1", "disposition": { "attached_pic": 1 } },
    { "codec_type": "video", "codec_name": "h264", "width": 1280, "height": 720, "r_frame_rate": "30000/1001", "disposition": { "attached_pic": 0 } },
    { "codec_type": "audio", "codec_name": "aac", "sample_rate": "44100", "channels": 2 }
  ],
  "format": { "duration": "12.345000" } }
'@
        $info = ConvertFrom-FFprobeJson -Json $json
        $info.Duration | Should -Be 12.345
        $info.Video.Codec | Should -Be 'h264'
        $info.Video.Width | Should -Be 1280
        [Math]::Round($info.Video.FrameRate, 3) | Should -Be 29.97
        $info.Audio.SampleRate | Should -Be 44100
    }

    It 'takes the size of a tiled HEIC photo from its tile grid' {
        $json = @'
{ "stream_groups": [ { "index": 0, "type": "Tile Grid", "components": [ { "nb_tiles": 48, "width": 4032, "height": 3024 } ] } ],
  "streams": [ { "codec_type": "video", "codec_name": "hevc", "width": 512, "height": 512 } ],
  "format": {} }
'@
        $info = ConvertFrom-FFprobeJson -Json $json
        $info.TileGrid | Should -BeTrue
        $info.Video.Codec | Should -Be 'hevc'
        $info.Video.Width | Should -Be 4032
        $info.Video.Height | Should -Be 3024
        (ConvertFrom-FFprobeJson -Json '{ "streams": [], "format": {} }').TileGrid | Should -BeFalse
    }

    It 'copes with audio-only files and a missing duration' {
        $info = ConvertFrom-FFprobeJson -Json '{ "streams": [ { "codec_type": "audio", "codec_name": "mp3" } ], "format": {} }'
        $info.Video | Should -BeNullOrEmpty
        $info.Audio.Codec | Should -Be 'mp3'
        $info.Duration | Should -BeNullOrEmpty
    }
}

Describe 'Get-FFmpegArguments' {
    It 'input follows -i, output comes last, never overwrites (-n)' {
        $arguments = Get-FFmpegArguments -ActionId 'convert-mp4' -InputPath 'C:\a b\in.mov' -OutputPath 'C:\a b\in.mp4'
        $arguments[$arguments.IndexOf('-i') + 1] | Should -Be 'C:\a b\in.mov'
        $arguments[-1] | Should -Be 'C:\a b\in.mp4'
        $arguments | Should -Contain '-n'
        $arguments | Should -Not -Contain '-y'
        $arguments -join ' ' | Should -Match '-c:v libx264 .*-crf 20'
    }

    It 'every single-file action returns arguments without empty entries' {
        foreach ($action in Get-FFmpegAction | Where-Object { $_.Id -ne 'merge' }) {
            $options = $null
            if ($action.Id -eq 'trim') { $options = @{ Start = 1; End = 2; Fast = $false } }
            if ($action.Id -eq 'scale-custom') { $options = @{ Resolution = '900'; Quality = 'low' } }
            if ($action.Id -eq 'compress-target') { $options = @{ Mode = 'Size'; Value = 25 } }
            if ($action.Id -eq 'image-custom') { $options = @{ Size = '1000' } }
            $passes = @(Get-FFmpegPasses -ActionId $action.Id -InputPath 'in.mp4' -OutputPath 'out.x' -Media (New-Media (New-VideoInfo) (New-AudioInfo)) -Options $options -PassLogFile 'log')
            $passes.Count | Should -BeGreaterThan 0
            foreach ($pass in $passes) {
                @($pass.Arguments | Where-Object { $_ -eq '' -or $null -eq $_ }).Count | Should -Be 0 -Because $action.Id
            }
        }
    }

    It 'fixed resolutions scale the shorter side: <Action> -> <Size>' -TestCases @(
        @{ Action = 'scale-2160'; Size = 2160 }
        @{ Action = 'scale-1440'; Size = 1440 }
        @{ Action = 'scale-480'; Size = 480 }
    ) {
        $arguments = Get-FFmpegArguments -ActionId $Action -InputPath 'a' -OutputPath 'b'
        $arguments[$arguments.IndexOf('-vf') + 1] | Should -BeLike "*min($Size,trunc(ih/2)*2)*"
    }

    It 'custom resolution: short side or box, with the chosen quality' {
        $short = Get-FFmpegArguments -ActionId 'scale-custom' -InputPath 'a' -OutputPath 'b' -Options @{ Resolution = '900'; Quality = 'high' }
        $short[$short.IndexOf('-vf') + 1] | Should -BeLike '*min(900,trunc(ih/2)*2)*'
        $short[$short.IndexOf('-crf') + 1] | Should -Be '23'
        $box = Get-FFmpegArguments -ActionId 'scale-custom' -InputPath 'a' -OutputPath 'b' -Options @{ Resolution = '1600x900'; Quality = 'low' }
        $box[$box.IndexOf('-vf') + 1] | Should -Be "scale='min(1600,iw)':'min(900,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2"
        $box[$box.IndexOf('-crf') + 1] | Should -Be '32'
    }

    It 'MKV copies all tracks without re-encoding' {
        (Get-FFmpegArguments -ActionId 'convert-mkv' -InputPath 'a' -OutputPath 'b') -join ' ' | Should -Match '-map 0 .*-c copy'
    }

    It 'M4A copies AAC audio and re-encodes everything else' {
        (Get-FFmpegArguments -ActionId 'audio-m4a' -InputPath 'a' -OutputPath 'b' -Media (New-Media $null (New-AudioInfo 'aac'))) -join ' ' | Should -Match '-c:a copy'
        (Get-FFmpegArguments -ActionId 'audio-m4a' -InputPath 'a' -OutputPath 'b' -Media (New-Media $null (New-AudioInfo 'opus'))) -join ' ' | Should -Match '-c:a aac -b:a 192k'
    }

    It 'thumbnail seeks to 10 % of the length' {
        $arguments = Get-FFmpegArguments -ActionId 'thumbnail' -InputPath 'a' -OutputPath 'b.jpg' -Media (New-Media (New-VideoInfo) $null 50)
        $arguments[$arguments.IndexOf('-ss') + 1] | Should -Be '5'
        $arguments.IndexOf('-ss') | Should -BeLessThan $arguments.IndexOf('-i')
    }

    It 'trim: precise with re-encoding or fast as a copy' {
        $precise = Get-FFmpegArguments -ActionId 'trim' -InputPath 'a' -OutputPath 'b' -Options @{ Start = 10; End = 25.5; Fast = $false }
        $precise -join ' ' | Should -Match '-ss 10 -i a -t 15.5 .*libx264'
        $fast = Get-FFmpegArguments -ActionId 'trim' -InputPath 'a' -OutputPath 'b' -Options @{ Start = 10; End = 25.5; Fast = $true }
        $fast -join ' ' | Should -Match '-t 15.5 -map 0 -c copy'
        { Get-FFmpegArguments -ActionId 'trim' -InputPath 'a' -OutputPath 'b' -Options @{ Start = 5; End = 5 } } | Should -Throw
    }
}

Describe 'Image arguments' {
    BeforeAll {
        function Get-ImageFilter($Arguments) { $Arguments[$Arguments.IndexOf('-filter_complex') + 1] }
    }

    It 'writes exactly one picture from the filter graph' {
        $arguments = Get-FFmpegArguments -ActionId 'image-png' -InputPath 'a.jpg' -OutputPath 'a.png'
        Get-ImageFilter $arguments | Should -Be '[0:V:0]null[image]'
        $arguments -join ' ' | Should -Match '-map \[image\] -frames:v 1 -update 1 a\.png$'
    }

    It 'puts transparent pictures on white when converting to JPG, but not JPG to JPG' {
        Get-ImageFilter (Get-FFmpegArguments -ActionId 'image-jpg' -InputPath 'a.png' -OutputPath 'a.jpg') | Should -BeLike '*drawbox=c=white*overlay*'
        Get-ImageFilter (Get-FFmpegArguments -ActionId 'image-1920' -InputPath 'a.jpeg' -OutputPath 'a_1920px.jpeg') | Should -Not -BeLike '*drawbox*'
        Get-ImageFilter (Get-FFmpegArguments -ActionId 'image-1920' -InputPath 'a.png' -OutputPath 'a_1920px.png') | Should -Not -BeLike '*drawbox*'
    }

    It 'scales the longer side to the size, up or down' {
        Get-ImageFilter (Get-FFmpegArguments -ActionId 'image-1280' -InputPath 'a.png' -OutputPath 'b.png') |
            Should -Be '[0:V:0]scale=1280:1280:force_original_aspect_ratio=decrease:flags=lanczos[image]'
    }

    It 'custom size fits the picture into the box' {
        Get-ImageFilter (Get-FFmpegArguments -ActionId 'image-custom' -InputPath 'a.png' -OutputPath 'b.png' -Options @{ Size = '1600x900' }) |
            Should -Be '[0:V:0]scale=1600:900:force_original_aspect_ratio=decrease:flags=lanczos[image]'
        { Get-FFmpegArguments -ActionId 'image-custom' -InputPath 'a.png' -OutputPath 'b.png' } | Should -Throw
    }

    It 'rotates and picks the encoder by output format' {
        $arguments = Get-FFmpegArguments -ActionId 'image-rotate-ccw' -InputPath 'a.webp' -OutputPath 'a_rotated.webp'
        Get-ImageFilter $arguments | Should -Be '[0:V:0]transpose=2[image]'
        $arguments -join ' ' | Should -Match '-c:v libwebp -quality 90'
        (Get-FFmpegArguments -ActionId 'image-rotate-cw' -InputPath 'a.jpg' -OutputPath 'b.jpg') -join ' ' | Should -Match 'transpose=1\[image\] .*-q:v 2'
    }

    It 'reads tiled HEIC photos from their tile grid' {
        $media = [pscustomobject]@{ Duration = $null; Video = (New-VideoInfo 'hevc' 4032 3024); Audio = $null; TileGrid = $true }
        Get-ImageFilter (Get-FFmpegArguments -ActionId 'image-1920' -InputPath 'a.heic' -OutputPath 'a_1920px.jpg' -Media $media) | Should -BeLike '`[0:g:0`]format=rgba*scale=*'
    }
}

Describe 'Target size or bitrate' {
    It 'reads <Text> as <Value>' -TestCases @(
        @{ Text = '25'; Value = 25 }
        @{ Text = ' 12,5 '; Value = 12.5 }
        @{ Text = '0.5'; Value = 0.5 }
    ) {
        ConvertTo-Number $Text -Minimum 0.1 -Maximum 100000 | Should -Be $Value
    }

    It 'rejects <Text>' -TestCases @(@{ Text = '' }, @{ Text = 'abc' }, @{ Text = '-1' }, @{ Text = '1e5' }, @{ Text = '0.05' }, @{ Text = '200000' }) {
        { ConvertTo-Number $Text -Minimum 0.1 -Maximum 100000 } | Should -Throw '*Invalid number*'
    }

    It 'size: 25 MB for 60 s leaves 3072 kbit/s for video next to 128 kbit/s audio' {
        $bitrate = Get-TargetBitrate -Mode Size -Value 25 -Duration 60
        $bitrate.AudioKbps | Should -Be 128
        $bitrate.VideoKbps | Should -Be 3072   # 25 * 8000 / 60 * 0.96 - 128
    }

    It 'size: a tight budget lowers the audio bitrate, a silent video gets everything' {
        (Get-TargetBitrate -Mode Size -Value 1 -Duration 60).AudioKbps | Should -Be 32
        (Get-TargetBitrate -Mode Size -Value 4 -Duration 60).AudioKbps | Should -Be 64
        $silent = Get-TargetBitrate -Mode Size -Value 25 -Duration 60 -HasAudio $false
        $silent.AudioKbps | Should -Be 0
        $silent.VideoKbps | Should -Be 3200
    }

    It 'size: refuses targets that are too small and videos of unknown length' {
        { Get-TargetBitrate -Mode Size -Value 0.1 -Duration 60 } | Should -Throw '*too small for 1:00*'
        { Get-TargetBitrate -Mode Size -Value 25 -Duration $null } | Should -Throw '*unknown*'
    }

    It 'bitrate: uses the video bitrate as given, scale lowers it' {
        $bitrate = Get-TargetBitrate -Mode Bitrate -Value 2500
        $bitrate.VideoKbps | Should -Be 2500
        $bitrate.AudioKbps | Should -Be 128
        (Get-TargetBitrate -Mode Size -Value 25 -Duration 60 -Scale 0.5).VideoKbps | Should -Be 1536
    }

    It 'encodes in two passes sharing one statistics file' {
        $passes = @(Get-FFmpegPasses -ActionId 'compress-target' -InputPath 'in.mov' -OutputPath 'out.mp4' -Media (New-Media (New-VideoInfo) (New-AudioInfo) 60) -Options @{ Mode = 'Size'; Value = 25 } -PassLogFile 'C:\Temp\log')
        $passes.Count | Should -Be 2
        $first = $passes[0].Arguments -join ' '
        $first | Should -Match '-b:v 3072k .*-passlogfile C:\\Temp\\log -pass 1 -an -f null -$'
        $second = $passes[1].Arguments
        $second -join ' ' | Should -Match '-b:v 3072k .*-passlogfile C:\\Temp\\log -pass 2 -map 0:a:0\? -c:a aac -b:a 128k'
        $second[-1] | Should -Be 'out.mp4'
        $second | Should -Contain '-n'
    }

    It 'other actions need a single pass' {
        @(Get-FFmpegPasses -ActionId 'convert-mp4' -InputPath 'a' -OutputPath 'b').Count | Should -Be 1
    }

    It 'names the file after the target' {
        $target = Get-FFmpegAction 'compress-target'
        Get-OutputSuffix -Action $target -Options @{ Mode = 'Size'; Value = 25 } | Should -Be '_25MB'
        Get-OutputSuffix -Action $target -Options @{ Mode = 'Size'; Value = 0.5 } | Should -Be '_0.5MB'
        Get-OutputSuffix -Action $target -Options @{ Mode = 'Bitrate'; Value = 2500 } | Should -Be '_2500kbps'
    }
}

Describe 'Get-MergePlan' {
    BeforeAll { $list = Join-Path $TestDrive 'list.txt' }

    It 'files built the same way are joined without re-encoding' {
        $paths = [string[]]@((Join-Path $TestDrive 'a.mp4'), (Join-Path $TestDrive "b'c.mp4"))
        $media = @((New-Media (New-VideoInfo) (New-AudioInfo)), (New-Media (New-VideoInfo) (New-AudioInfo)))
        $plan = Get-MergePlan -Paths $paths -Media $media -ListFile $list
        $plan.Mode | Should -Be 'Copy'
        $plan.Output | Should -Be (Join-Path $TestDrive 'a_merged.mp4')
        $plan.ListLines[1] | Should -Be ("file '" + $TestDrive + [System.IO.Path]::DirectorySeparatorChar + "b'\''c.mp4'")
        $plan.Arguments -join ' ' | Should -Match '-f concat -safe 0'
    }

    It 'different resolutions are scaled to the first file and re-encoded' {
        $paths = [string[]]@('a.mp4', 'b.mov')
        $media = @((New-Media (New-VideoInfo -Width 1280 -Height 720) (New-AudioInfo)), (New-Media (New-VideoInfo -Width 1920 -Height 1080) $null 4))
        $plan = Get-MergePlan -Paths $paths -Media $media -ListFile $list
        $plan.Mode | Should -Be 'Reencode'
        $filter = $plan.Arguments[$plan.Arguments.IndexOf('-filter_complex') + 1]
        $filter | Should -Match 'scale=1280:720'
        $filter | Should -Match 'anullsrc=r=48000:cl=stereo,atrim=duration=4\[a1\]'
        $filter | Should -Match '\[v0\]\[a0\]\[v1\]\[a1\]concat=n=2:v=1:a=1\[v\]\[a\]'
    }

    It 'audio files are merged into an M4A' {
        $plan = Get-MergePlan -Paths ([string[]]@('a.mp3', 'b.wav')) -Media @((New-Media $null (New-AudioInfo 'mp3')), (New-Media $null (New-AudioInfo 'pcm_s16le'))) -ListFile $list
        $plan.Output | Should -BeLike '*a_merged.m4a'
        $plan.Arguments -join ' ' | Should -Match 'concat=n=2:v=0:a=1\[a\]'
    }

    It 'needs at least two files' {
        { Get-MergePlan -Paths ([string[]]@('a.mp4')) -Media @((New-Media (New-VideoInfo) $null)) -ListFile $list } | Should -Throw
    }
}

Describe 'Select-FFmpegBuild' {
    It 'takes the newest static GPL release build for win64' {
        $text = @"
$('a' * 64)  ffmpeg-master-latest-win64-gpl.zip
$('b' * 64)  ffmpeg-n7.1-latest-win64-gpl-7.1.zip
$('c' * 64)  ffmpeg-n8.0-latest-win64-gpl-8.0.zip
$('d' * 64)  ffmpeg-n8.0-latest-win64-gpl-shared-8.0.zip
$('e' * 64)  ffmpeg-n8.0-latest-linux64-gpl-8.0.tar.xz
$('f' * 64)  ffmpeg-n8.0-latest-win64-lgpl-8.0.zip
"@
        $build = Select-FFmpegBuild -ChecksumText $text
        $build.Name | Should -Be 'ffmpeg-n8.0-latest-win64-gpl-8.0.zip'
        $build.Sha256 | Should -Be ('c' * 64)
        $build.Url | Should -Be 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-n8.0-latest-win64-gpl-8.0.zip'
    }

    It 'falls back to the master build and fails without a matching entry' {
        (Select-FFmpegBuild -ChecksumText "$('a' * 64)  ffmpeg-master-latest-win64-gpl.zip").Name | Should -Be 'ffmpeg-master-latest-win64-gpl.zip'
        { Select-FFmpegBuild -ChecksumText 'nothing' } | Should -Throw
    }
}
