BeforeAll {
    # Compiled as C# 5, the language version of the csc.exe that ships with
    # Windows and builds the launcher at install time.
    $script:Dll = Join-Path $TestDrive 'Launcher.dll'
    $source = Get-Content -Raw (Join-Path $PSScriptRoot '..\src\launcher\Launcher.cs')
    Add-Type -TypeDefinition $source -CompilerOptions '-langversion:5' -OutputAssembly $script:Dll -OutputType Library
    Add-Type -Path $script:Dll

    function New-Request([string]$Action, [string[]]$Paths, [switch]$Folder) {
        $request = New-Object FFmpegContextMenu.Request
        $request.Action = $Action
        $request.Folder = [bool]$Folder
        foreach ($path in $Paths) { $request.Paths.Add($path) }
        $request
    }

    function Get-CollectedLines([string]$Root) {
        foreach ($job in Get-ChildItem -LiteralPath (Join-Path $Root 'jobs') -Filter *.job) {
            Get-Content -LiteralPath $job.FullName -Encoding utf8 | Select-Object -Skip 1
        }
    }
}

Describe 'ParseArguments' {
    It 'reads the action, the folder switch and paths' {
        $request = [FFmpegContextMenu.Launcher]::ParseArguments([string[]]@('-Action', 'scale-720', '-Folder', 'C:\Videos'))
        $request.Action | Should -Be 'scale-720'
        $request.Folder | Should -BeTrue
        @($request.Paths) | Should -Be @('C:\Videos')
    }

    It 'repairs the drive root "D:\" that arrives as D:"' {
        $request = [FFmpegContextMenu.Launcher]::ParseArguments([string[]]@('-Action', 'mute', '-Folder', 'D:"'))
        @($request.Paths) | Should -Be @('D:\')
    }

    It 'opens the settings without an action or paths' {
        $request = [FFmpegContextMenu.Launcher]::ParseArguments([string[]]@('-Settings'))
        $request.Settings | Should -BeTrue
        @($request.Paths).Count | Should -Be 0
    }

    It 'rejects missing or invalid actions' {
        { [FFmpegContextMenu.Launcher]::ParseArguments([string[]]@('C:\a.mp4')) } | Should -Throw
        { [FFmpegContextMenu.Launcher]::ParseArguments([string[]]@('-Action', '..\..\x', 'C:\a.mp4')) } | Should -Throw
        { [FFmpegContextMenu.Launcher]::ParseArguments([string[]]@('-Action')) } | Should -Throw
    }
}

Describe 'Quote' {
    It 'quotes <In> as <Out>' -TestCases @(
        @{ In = 'C:\no\spaces.ps1'; Out = 'C:\no\spaces.ps1' }
        @{ In = 'C:\with space\s.ps1'; Out = '"C:\with space\s.ps1"' }
        @{ In = 'C:\Folder with space\'; Out = '"C:\Folder with space\\"' }
        @{ In = 'a"b'; Out = '"a\"b"' }
        @{ In = ''; Out = '""' }
    ) {
        [FFmpegContextMenu.Launcher]::Quote($In) | Should -Be $Out
    }
}

Describe 'EnqueueAndCollect' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [FFmpegContextMenu.Launcher]::QuietMilliseconds = 200
    }

    It 'a single call gives one job with action and files' {
        $action = 'test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $jobs = [FFmpegContextMenu.Launcher]::EnqueueAndCollect((New-Request $action @('C:\Ä b\1.mov', 'C:\2.mov')), $root)
        $jobs.Count | Should -Be 1
        $lines = Get-Content -LiteralPath $jobs[0] -Encoding utf8
        $lines | Should -Be @($action, 'F|C:\Ä b\1.mov', 'F|C:\2.mov')
        @(Get-ChildItem -LiteralPath (Join-Path $root "queue\$action")).Count | Should -Be 0
    }

    It 'folders are marked as D|' {
        $action = 'test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $jobs = [FFmpegContextMenu.Launcher]::EnqueueAndCollect((New-Request $action @('D:\') -Folder), $root)
        (Get-Content -LiteralPath $jobs[0] -Encoding utf8)[1] | Should -Be 'D|D:\'
    }

    It '16 processes started at the same time end up in exactly one job' {
        $action = 'test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $pwsh = (Get-Process -Id $PID).Path
        $processes = foreach ($i in 1..16) {
            # Starting pwsh takes much longer than starting the real launcher,
            # hence a more generous quiet time.
            $command = "Add-Type -Path '$script:Dll'; [FFmpegContextMenu.Launcher]::QuietMilliseconds = 4000; " +
                "`$r = New-Object FFmpegContextMenu.Request; `$r.Action = '$action'; `$r.Paths.Add('C:\Videos\clip$i.mov'); " +
                "[void][FFmpegContextMenu.Launcher]::EnqueueAndCollect(`$r, '$root')"
            Start-Process -FilePath $pwsh -ArgumentList '-NoProfile', '-NonInteractive', '-Command', $command -PassThru -NoNewWindow
        }
        $processes | Wait-Process -Timeout 120

        @(Get-ChildItem -LiteralPath (Join-Path $root 'jobs') -Filter *.job).Count | Should -Be 1
        $lines = @(Get-CollectedLines $root)
        $lines.Count | Should -Be 16
        ($lines | Sort-Object -Unique).Count | Should -Be 16
    }

    It 'a latecomer after collecting is not lost but gets its own job' {
        $action = 'test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $first = [FFmpegContextMenu.Launcher]::EnqueueAndCollect((New-Request $action @('C:\a.mov')), $root)
        $second = [FFmpegContextMenu.Launcher]::EnqueueAndCollect((New-Request $action @('C:\b.mov')), $root)
        $first.Count + $second.Count | Should -Be 2
        @(Get-CollectedLines $root) | Sort-Object | Should -Be @('F|C:\a.mov', 'F|C:\b.mov')
    }

    It 'whoever does not get the mutex exits at once and leaves the entry to the holder' {
        $action = 'test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        # A mutex is re-entrant for its own thread, so another process holds it.
        $marker = Join-Path $TestDrive "$action.held"
        $command = "`$m = New-Object System.Threading.Mutex(`$false, 'Local\FFmpegContextMenu-$action'); [void]`$m.WaitOne(); " +
            "Set-Content -LiteralPath '$marker' -Value 1; Start-Sleep -Seconds 30"
        $holder = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList '-NoProfile', '-NonInteractive', '-Command', $command -PassThru -NoNewWindow
        try {
            $deadline = (Get-Date).AddSeconds(30)
            while (-not (Test-Path -LiteralPath $marker) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
            Test-Path -LiteralPath $marker | Should -BeTrue

            $jobs = [FFmpegContextMenu.Launcher]::EnqueueAndCollect((New-Request $action @('C:\x.mov')), $root)
            $jobs.Count | Should -Be 0
            @(Get-ChildItem -LiteralPath (Join-Path $root "queue\$action") -Filter *.entry).Count | Should -Be 1
        }
        finally {
            Stop-Process -Id $holder.Id -Force -ErrorAction SilentlyContinue
        }
    }
}
