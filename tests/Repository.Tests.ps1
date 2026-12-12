# Checks things that would only show up on Windows: encoding, line endings
# and syntax that Windows PowerShell 5.1 does not understand.

BeforeDiscovery {
    $root = Join-Path $PSScriptRoot '..'
    $script:SourceFiles = @(Get-ChildItem -LiteralPath $root -Recurse -File -Include *.ps1, *.psm1, *.psd1, *.cs |
            Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' } |
            ForEach-Object { @{ Name = $_.FullName.Substring((Resolve-Path $root).Path.Length + 1); Path = $_.FullName } })
    $script:ScriptFiles = @($script:SourceFiles | Where-Object { $_.Path -match '\.psm?1$' -and $_.Path -match '[\\/]src[\\/]' })
    $script:CmdFiles = @(Get-ChildItem -LiteralPath $root -File -Filter *.cmd | ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
}

Describe 'Encoding' {
    It '<Name> starts with a UTF-8 BOM (otherwise Windows PowerShell 5.1 misreads non-ASCII text)' -TestCases $SourceFiles {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $bytes[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)
    }

    It '<Name> is plain ASCII with CRLF' -TestCases $CmdFiles {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        $text = [System.Text.Encoding]::ASCII.GetString($bytes)
        ($text -replace "`r`n", '') | Should -Not -Match "`n"
    }
}

Describe 'Windows PowerShell 5.1 compatibility' {
    It '<Name> uses no syntax introduced in PowerShell 7' -TestCases $ScriptFiles {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $modern = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.TernaryExpressionAst] -or
                $node -is [System.Management.Automation.Language.PipelineChainAst] -or
                ($node -is [System.Management.Automation.Language.BinaryExpressionAst] -and
                    $node.Operator -in 'QuestionQuestion') -or
                ($node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $node.Operator -eq 'QuestionQuestionEquals') -or
                ($node -is [System.Management.Automation.Language.MemberExpressionAst] -and $node.NullConditional)
            }, $true)
        @($modern | ForEach-Object { "Line $($_.Extent.StartLineNumber): $($_.Extent.Text)" }) | Should -BeNullOrEmpty
    }

    It '<Name> calls Join-Path with two parts only' -TestCases $ScriptFiles {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $calls = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -eq 'Join-Path' -and
                @($node.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] }).Count -gt 2
            }, $true)
        @($calls | ForEach-Object { "Line $($_.Extent.StartLineNumber): $($_.Extent.Text)" }) | Should -BeNullOrEmpty
    }
}
