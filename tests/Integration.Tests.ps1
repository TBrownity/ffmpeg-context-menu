# Runs Start-FFmpegJob.ps1 with real ffmpeg on small generated test videos.
# Skipped when ffmpeg/ffprobe are not in PATH.

BeforeDiscovery {
    $script:HasFFmpeg = [bool](Get-Command ffmpeg -ErrorAction SilentlyContinue) -and
        [bool](Get-Command ffprobe -ErrorAction SilentlyContinue)
}

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\FFmpegContextMenu.psm1') -Force
    $script:Worker = Join-Path $PSScriptRoot '..\src\Start-FFmpegJob.ps1'
    $script:FFprobe = (Get-Command ffprobe).Source

    function New-TestMedia([string]$Path, [string[]]$Arguments) {
        & ffmpeg -hide_banner -loglevel error -y @Arguments $Path
        if ($LASTEXITCODE -ne 0) { throw "Could not create test media $Path." }
        $Path
    }
    function New-TestVideo([string]$Path, [int]$Width = 320, [int]$Height = 240, [double]$Seconds = 2, [switch]$NoAudio) {
        $arguments = @('-f', 'lavfi', '-i', "testsrc=size=${Width}x${Height}:rate=25:duration=$Seconds")
        if (-not $NoAudio) { $arguments += @('-f', 'lavfi', '-i', "sine=frequency=440:duration=$Seconds", '-c:a', 'aac') }
        $arguments += @('-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-shortest')
        New-TestMedia $Path $arguments
    }
    function Invoke-Worker([string]$Action, [string[]]$Path, [switch]$Folder, [hashtable]$Options, [string]$Language = 'en') {
        $parameters = @{ Action = $Action; Path = $Path; NoPause = $true; Language = $Language }
        if ($Folder) { $parameters.Folder = $true }
        if ($Options) { $parameters.Options = $Options }
        & $script:Worker @parameters *> $null
        $LASTEXITCODE
    }
    function Get-Info([string]$Path) { Get-MediaInfo -FFprobe $script:FFprobe -Path $Path }

    $script:Dir = Join-Path $TestDrive 'media'
    New-Item -ItemType Directory -Path $script:Dir | Out-Null
    $script:Clip = New-TestVideo (Join-Path $script:Dir 'Holiday Ä 1.mov')
    $script:Clip2 = New-TestVideo (Join-Path $script:Dir 'Holiday Ä 2.mov')
    $script:Wide = New-TestVideo (Join-Path $script:Dir 'wide.mp4') -Width 1280 -Height 720 -Seconds 1
    $script:Tall = New-TestVideo (Join-Path $script:Dir 'tall.mp4') -Width 720 -Height 1280 -Seconds 1
    $script:Uhd = New-TestVideo (Join-Path $script:Dir 'uhd.mp4') -Width 3840 -Height 2160 -Seconds 0.4
    $script:Silent = New-TestVideo (Join-Path $script:Dir 'silent.mkv') -NoAudio -Seconds 1
    # Noise is hard to compress, so the encoder really has to hit the target.
    $script:Noisy = New-TestMedia (Join-Path $script:Dir 'noisy.mov') @(
        '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=25:duration=3', '-f', 'lavfi', '-i', 'sine=duration=3',
        '-vf', 'noise=alls=60:allf=t', '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '18', '-c:a', 'aac', '-shortest')
    $script:Plain = New-TestMedia (Join-Path $script:Dir 'plain.mov') @(
        '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=25:duration=3', '-f', 'lavfi', '-i', 'sine=duration=3',
        '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '10', '-c:a', 'aac', '-shortest')
    $script:Song = New-TestMedia (Join-Path $script:Dir 'song.mp3') @('-f', 'lavfi', '-i', 'sine=frequency=330:duration=2', '-c:a', 'libmp3lame')
}

Describe 'Single-file actions with real ffmpeg' -Skip:(-not $HasFFmpeg) {
    It 'MOV and ALAC: from other formats; files already in the format are skipped' {
        $source = New-TestMedia (Join-Path $script:Dir 'formats.mp4') @(
            '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=25:duration=1', '-f', 'lavfi', '-i', 'sine=duration=1',
            '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac', '-shortest')
        Invoke-Worker -Action 'convert-mov' -Path $source | Should -Be 0
        $mov = Get-Info (Join-Path $script:Dir 'formats.mov')
        $mov.Video.Codec | Should -Be 'h264'
        $mov.Audio.Codec | Should -Be 'aac'
        Invoke-Worker -Action 'convert-mov' -Path (Join-Path $script:Dir 'formats.mov') | Should -Be 1
        Invoke-Worker -Action 'audio-alac' -Path $source | Should -Be 0
        (Get-Info (Join-Path $script:Dir 'formats.m4a')).Audio.Codec | Should -Be 'alac'
    }

    It '<Action> creates <Expected> with video codec <VideoCodec> and audio codec <AudioCodec>' -TestCases @(
        @{ Action = 'convert-mp4'; Expected = 'Holiday Ä 1.mp4'; VideoCodec = 'h264'; AudioCodec = 'aac' }
        @{ Action = 'convert-mkv'; Expected = 'Holiday Ä 1.mkv'; VideoCodec = 'h264'; AudioCodec = 'aac' }
        @{ Action = 'convert-webm'; Expected = 'Holiday Ä 1.webm'; VideoCodec = 'vp9'; AudioCodec = 'opus' }
        @{ Action = 'convert-gif'; Expected = 'Holiday Ä 1.gif'; VideoCodec = 'gif'; AudioCodec = $null }
        @{ Action = 'audio-mp3'; Expected = 'Holiday Ä 1.mp3'; VideoCodec = $null; AudioCodec = 'mp3' }
        @{ Action = 'audio-m4a'; Expected = 'Holiday Ä 1.m4a'; VideoCodec = $null; AudioCodec = 'aac' }
        @{ Action = 'audio-flac'; Expected = 'Holiday Ä 1.flac'; VideoCodec = $null; AudioCodec = 'flac' }
        @{ Action = 'audio-wav'; Expected = 'Holiday Ä 1.wav'; VideoCodec = $null; AudioCodec = 'pcm_s16le' }
        @{ Action = 'audio-opus'; Expected = 'Holiday Ä 1.opus'; VideoCodec = $null; AudioCodec = 'opus' }
        @{ Action = 'audio-ogg'; Expected = 'Holiday Ä 1.ogg'; VideoCodec = $null; AudioCodec = 'vorbis' }
        @{ Action = 'audio-wma'; Expected = 'Holiday Ä 1.wma'; VideoCodec = $null; AudioCodec = 'wmav2' }
        @{ Action = 'audio-aiff'; Expected = 'Holiday Ä 1.aiff'; VideoCodec = $null; AudioCodec = 'pcm_s16be' }
        @{ Action = 'convert-hevc'; Expected = 'Holiday Ä 1_hevc.mp4'; VideoCodec = 'hevc'; AudioCodec = 'aac' }
        @{ Action = 'compress-high'; Expected = 'Holiday Ä 1_high.mp4'; VideoCodec = 'h264'; AudioCodec = 'aac' }
        @{ Action = 'compress-medium'; Expected = 'Holiday Ä 1_medium.mp4'; VideoCodec = 'h264'; AudioCodec = 'aac' }
        @{ Action = 'compress-small'; Expected = 'Holiday Ä 1_small.mp4'; VideoCodec = 'h264'; AudioCodec = 'aac' }
        @{ Action = 'mute'; Expected = 'Holiday Ä 1_muted.mov'; VideoCodec = 'h264'; AudioCodec = $null }
        @{ Action = 'thumbnail'; Expected = 'Holiday Ä 1_thumbnail.jpg'; VideoCodec = 'mjpeg'; AudioCodec = $null }
    ) {
        Invoke-Worker -Action $Action -Path $script:Clip | Should -Be 0
        $output = Join-Path $script:Dir $Expected
        Test-Path -LiteralPath $output | Should -BeTrue
        $info = Get-Info $output
        if ($VideoCodec) { $info.Video.Codec | Should -Be $VideoCodec } else { $info.Video | Should -BeNullOrEmpty }
        if ($AudioCodec) { $info.Audio.Codec | Should -Be $AudioCodec } else { $info.Audio | Should -BeNullOrEmpty }
    }

    It '<Action> turns <Source> into <ExpectedWidth>x<ExpectedHeight> (<Output>)' -TestCases @(
        @{ Action = 'scale-480'; Source = 'wide.mp4'; Options = $null; Output = 'wide_480p.mp4'; ExpectedWidth = 854; ExpectedHeight = 480 }
        @{ Action = 'scale-480'; Source = 'tall.mp4'; Options = $null; Output = 'tall_480p.mp4'; ExpectedWidth = 480; ExpectedHeight = 854 }
        @{ Action = 'scale-1440'; Source = 'uhd.mp4'; Options = $null; Output = 'uhd_1440p.mp4'; ExpectedWidth = 2560; ExpectedHeight = 1440 }
        @{ Action = 'scale-2160'; Source = 'wide.mp4'; Options = $null; Output = 'wide_2160p.mp4'; ExpectedWidth = 1280; ExpectedHeight = 720 }
        @{ Action = 'scale-custom'; Source = 'tall.mp4'; Options = @{ Resolution = '600'; Quality = 'medium' }; Output = 'tall_600p.mp4'; ExpectedWidth = 600; ExpectedHeight = 1066 }
        @{ Action = 'scale-custom'; Source = 'wide.mp4'; Options = @{ Resolution = '1000x1000'; Quality = 'low' }; Output = 'wide_1000x1000.mp4'; ExpectedWidth = 1000; ExpectedHeight = 562 }
        @{ Action = 'scale-custom'; Source = 'tall.mp4'; Options = @{ Resolution = '1600x900'; Quality = 'high' }; Output = 'tall_1600x900.mp4'; ExpectedWidth = 506; ExpectedHeight = 900 }
        @{ Action = 'scale-custom'; Source = 'wide.mp4'; Options = @{ Resolution = '1920x1080'; Quality = 'high' }; Output = 'wide_1920x1080.mp4'; ExpectedWidth = 1280; ExpectedHeight = 720 }
    ) {
        Invoke-Worker -Action $Action -Path (Join-Path $script:Dir $Source) -Options $Options | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir $Output)
        $info.Video.Width | Should -Be $ExpectedWidth
        $info.Video.Height | Should -Be $ExpectedHeight
    }

    It 'custom resolution applies one setting to several files' {
        Invoke-Worker -Action 'scale-custom' -Path $script:Clip, $script:Clip2 -Options @{ Resolution = '120'; Quality = 'low' } | Should -Be 0
        foreach ($name in 'Holiday Ä 1_120p.mp4', 'Holiday Ä 2_120p.mp4') {
            (Get-Info (Join-Path $script:Dir $name)).Video.Height | Should -Be 120
        }
    }

    It 'rotating clockwise swaps width and height' {
        Invoke-Worker -Action 'rotate-cw' -Path $script:Clip | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir 'Holiday Ä 1_rotated.mp4')
        $info.Video.Width | Should -Be 240
        $info.Video.Height | Should -Be 320
    }

    It 'precise trim from 0.5 to 1.5 s gives 1 s' {
        Invoke-Worker -Action 'trim' -Path $script:Clip -Options @{ Start = 0.5; End = 1.5; Fast = $false } | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir 'Holiday Ä 1_trimmed.mp4')
        $info.Duration | Should -BeGreaterThan 0.9
        $info.Duration | Should -BeLessThan 1.15
    }

    It 'fast trim keeps the format' {
        Invoke-Worker -Action 'trim' -Path $script:Clip2 -Options @{ Start = 0; End = 1; Fast = $true } | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:Dir 'Holiday Ä 2_trimmed.mov') | Should -BeTrue
    }

    It 'with German as language, file names get the German suffixes' {
        Invoke-Worker -Action 'mute' -Path $script:Clip2 -Language de | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:Dir 'Holiday Ä 2_ohne-ton.mov') | Should -BeTrue
    }

    It 'a second run overwrites nothing but appends _1' {
        Invoke-Worker -Action 'audio-wav' -Path $script:Clip2 | Should -Be 0
        Invoke-Worker -Action 'audio-wav' -Path $script:Clip2 | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:Dir 'Holiday Ä 2.wav') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Dir 'Holiday Ä 2_1.wav') | Should -BeTrue
    }

    It 'an audio action skips a video without sound, without an error' {
        Invoke-Worker -Action 'audio-mp3' -Path $script:Silent | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:Dir 'silent.mp3') | Should -BeFalse
    }

    It 'a broken file reports an error and leaves no half-written output' {
        $broken = Join-Path $script:Dir 'broken.mov'
        [System.IO.File]::WriteAllBytes($broken, [byte[]](1..200))
        Invoke-Worker -Action 'convert-mp4' -Path $broken | Should -Be 1
        Test-Path -LiteralPath (Join-Path $script:Dir 'broken.mp4') | Should -BeFalse
    }

    It 'ends with an error code when no file fits' {
        Invoke-Worker -Action 'convert-mp4' -Path $script:Song | Should -Be 1
    }
}

Describe 'Target size or bitrate with real ffmpeg' -Skip:(-not $HasFFmpeg) {
    It 'a target size of 0.5 MB is met and mostly used' {
        (Get-Item -LiteralPath $script:Noisy).Length | Should -BeGreaterThan 1000000
        Invoke-Worker -Action 'compress-target' -Path $script:Noisy -Options @{ Mode = 'Size'; Value = 0.5 } | Should -Be 0
        $size = (Get-Item -LiteralPath (Join-Path $script:Dir 'noisy_0.5MB.mp4')).Length
        $size | Should -BeLessOrEqual 500000
        $size | Should -BeGreaterThan 350000
    }

    It 'a clean video of 0.15 MB lands just below the target' {
        Invoke-Worker -Action 'compress-target' -Path $script:Plain -Options @{ Mode = 'Size'; Value = 0.15 } | Should -Be 0
        $size = (Get-Item -LiteralPath (Join-Path $script:Dir 'plain_0.15MB.mp4')).Length
        $size | Should -BeLessOrEqual 150000
        $size | Should -BeGreaterThan 120000
    }

    It 'a video bitrate of 400 kbit/s gives a matching file size' {
        Invoke-Worker -Action 'compress-target' -Path $script:Plain -Options @{ Mode = 'Bitrate'; Value = 400 } | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir 'plain_400kbps.mp4')
        $info.Video.Codec | Should -Be 'h264'
        $expected = (400 + 128) * 1000 / 8 * 3   # bytes for 3 s
        $size = (Get-Item -LiteralPath (Join-Path $script:Dir 'plain_400kbps.mp4')).Length
        $size | Should -BeGreaterThan ($expected * 0.7)
        $size | Should -BeLessThan ($expected * 1.3)
    }

    It 'leaves no two-pass statistics behind' {
        @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Filter 'FFmpegContextMenu-pass-*').Count | Should -Be 0
    }

    It 'a target that is too small for the length fails without output' {
        Invoke-Worker -Action 'compress-target' -Path $script:Noisy -Options @{ Mode = 'Size'; Value = 0.01 } | Should -Be 1
        Test-Path -LiteralPath (Join-Path $script:Dir 'noisy_0.01MB.mp4') | Should -BeFalse
    }
}

Describe 'Folder mode with real ffmpeg' -Skip:(-not $HasFFmpeg) {
    It 'converts all videos in the folder, skips MP4 and ignores audio and subfolders' {
        $folder = Join-Path $TestDrive 'folder'
        New-Item -ItemType Directory -Path (Join-Path $folder 'sub') -Force | Out-Null
        New-TestVideo (Join-Path $folder 'a.mov') -Seconds 1 | Out-Null
        New-TestVideo (Join-Path $folder 'b.mkv') -Seconds 1 | Out-Null
        New-TestVideo (Join-Path $folder 'c.mp4') -Seconds 1 | Out-Null
        New-TestVideo (Join-Path $folder 'sub\d.mov') -Seconds 1 | Out-Null
        Copy-Item -LiteralPath $script:Song -Destination $folder

        Invoke-Worker -Action 'convert-mp4' -Path $folder -Folder | Should -Be 0

        (Get-ChildItem -LiteralPath $folder -File).Name | Sort-Object | Should -Be @('a.mov', 'a.mp4', 'b.mkv', 'b.mp4', 'c.mp4', 'song.mp3')
        Test-Path -LiteralPath (Join-Path $folder 'sub\d.mp4') | Should -BeFalse
    }
}

Describe 'Images with real ffmpeg' -Skip:(-not $HasFFmpeg) {
    BeforeAll {
        $script:Pictures = Join-Path $TestDrive 'pictures'
        New-Item -ItemType Directory -Path $script:Pictures | Out-Null
        function New-TestPicture([string]$Name, [int]$Width, [int]$Height) {
            New-TestMedia (Join-Path $script:Pictures $Name) @('-f', 'lavfi', '-i', "testsrc2=size=${Width}x${Height}", '-frames:v', '1', '-update', '1')
        }
        function Get-Pixel([string]$Path, [int]$X, [int]$Y) {
            $file = Join-Path $TestDrive 'pixel.rgb'
            & ffmpeg -hide_banner -loglevel error -y -i $Path -vf "crop=1:1:${X}:${Y}" -f rawvideo -pix_fmt rgb24 $file
            [System.IO.File]::ReadAllBytes($file)
        }
        $script:Photo = New-TestPicture 'photo.jpg' 2000 1000
        $script:Portrait = New-TestPicture 'tall.png' 1000 2000
        # Left half fully transparent.
        $script:Logo = New-TestMedia (Join-Path $script:Pictures 'logo.png') @(
            '-f', 'lavfi', '-i', "testsrc2=size=400x300,format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='if(lt(X,200),0,255)'", '-frames:v', '1', '-update', '1')
        # A phone photo stored sideways: EXIF orientation 6 = turn 90° clockwise to view.
        $plain = [System.IO.File]::ReadAllBytes((New-TestPicture 'sideways-source.jpg' 400 300))
        $exif = [byte[]](0xFF, 0xE1, 0x00, 0x22) + [System.Text.Encoding]::ASCII.GetBytes("Exif`0`0MM") +
            [byte[]](0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, 0x00, 0x01, 0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
        $script:Sideways = Join-Path $script:Pictures 'sideways.jpg'
        [System.IO.File]::WriteAllBytes($script:Sideways, [byte[]]($plain[0..1] + $exif + $plain[2..($plain.Length - 1)]))
    }

    It '<Action> turns <Source> into <Output> (<Codec>, <Width>x<Height>)' -TestCases @(
        @{ Action = 'image-png'; Source = 'photo.jpg'; Output = 'photo.png'; Codec = 'png'; Width = 2000; Height = 1000 }
        @{ Action = 'image-webp'; Source = 'photo.jpg'; Output = 'photo.webp'; Codec = 'webp'; Width = 2000; Height = 1000 }
        @{ Action = 'image-1280'; Source = 'photo.jpg'; Output = 'photo_1280px.jpg'; Codec = 'mjpeg'; Width = 1280; Height = 640 }
        @{ Action = 'image-640'; Source = 'tall.png'; Output = 'tall_640px.png'; Codec = 'png'; Width = 320; Height = 640 }
        @{ Action = 'image-3840'; Source = 'photo.jpg'; Output = 'photo_3840px.jpg'; Codec = 'mjpeg'; Width = 3840; Height = 1920 }
        @{ Action = 'image-rotate-cw'; Source = 'photo.jpg'; Output = 'photo_rotated.jpg'; Codec = 'mjpeg'; Width = 1000; Height = 2000 }
        @{ Action = 'image-png'; Source = 'sideways.jpg'; Output = 'sideways.png'; Codec = 'png'; Width = 300; Height = 400 }
        @{ Action = 'image-custom'; Options = @{ Size = '1000' }; Source = 'tall.png'; Output = 'tall_1000px.png'; Codec = 'png'; Width = 500; Height = 1000 }
        @{ Action = 'image-custom'; Options = @{ Size = '1600x900' }; Source = 'photo.jpg'; Output = 'photo_1600x900.jpg'; Codec = 'mjpeg'; Width = 1600; Height = 800 }
        @{ Action = 'image-custom'; Options = @{ Size = '5000x5000' }; Source = 'tall.png'; Output = 'tall_5000x5000.png'; Codec = 'png'; Width = 2500; Height = 5000 }
    ) {
        Invoke-Worker -Action $Action -Path (Join-Path $script:Pictures $Source) -Options $Options | Should -Be 0
        $info = Get-Info (Join-Path $script:Pictures $Output)
        $info.Video.Codec | Should -Be $Codec
        $info.Video.Width | Should -Be $Width
        $info.Video.Height | Should -Be $Height
    }

    It 'a transparent PNG becomes a JPG on white' {
        Invoke-Worker -Action 'image-jpg' -Path $script:Logo | Should -Be 0
        $jpg = Join-Path $script:Pictures 'logo.jpg'
        Get-Pixel $jpg 20 10 | ForEach-Object { $_ | Should -BeGreaterThan 245 }
        # The opaque half keeps its picture (magenta there).
        (Get-Pixel $jpg 300 10)[1] | Should -BeLessThan 50
    }

    It 'folder: converts the pictures only and skips those already in the format' {
        $folder = Join-Path $TestDrive 'picture-folder'
        New-Item -ItemType Directory -Path $folder | Out-Null
        Copy-Item -LiteralPath $script:Portrait -Destination $folder
        Copy-Item -LiteralPath $script:Photo -Destination (Join-Path $folder 'photo.jpeg')
        Copy-Item -LiteralPath $script:Clip -Destination $folder

        Invoke-Worker -Action 'image-jpg' -Path $folder -Folder | Should -Be 0

        (Get-ChildItem -LiteralPath $folder -File).Name | Sort-Object | Should -Be @('Holiday Ä 1.mov', 'photo.jpeg', 'tall.jpg', 'tall.png')
    }
}

Describe 'Merging with real ffmpeg' -Skip:(-not $HasFFmpeg) {
    It 'videos built the same way are joined without re-encoding' {
        Invoke-Worker -Action 'merge' -Path $script:Clip2, $script:Clip | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir 'Holiday Ä 1_merged.mov')
        $info.Duration | Should -BeGreaterThan 3.8
        $info.Duration | Should -BeLessThan 4.3
    }

    It 'different videos (size, no sound) are matched to the first one' {
        Invoke-Worker -Action 'merge' -Path $script:Wide, $script:Silent, $script:Tall | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir 'silent_merged.mp4')
        $info.Video.Width | Should -Be 320
        $info.Video.Height | Should -Be 240
        $info.Audio.Codec | Should -Be 'aac'
        $info.Duration | Should -BeGreaterThan 2.8
        $info.Duration | Should -BeLessThan 3.3
    }

    It 'audio files are merged into an M4A' {
        $wav = Join-Path $script:Dir 'Holiday Ä 2.wav'
        if (-not (Test-Path -LiteralPath $wav)) { Invoke-Worker -Action 'audio-wav' -Path $script:Clip2 | Out-Null }
        Invoke-Worker -Action 'merge' -Path $script:Song, $wav | Should -Be 0
        $info = Get-Info (Join-Path $script:Dir 'Holiday Ä 2_merged.m4a')
        $info.Audio.Codec | Should -Be 'aac'
        $info.Duration | Should -BeGreaterThan 3.8
    }
}
