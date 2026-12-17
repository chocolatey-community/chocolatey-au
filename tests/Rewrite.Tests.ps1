BeforeDiscovery {
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1') -Force
}

BeforeAll {
    $previousModulePath = $env:PSModulePath
    $env:PSModulePath = (Join-Path $PSScriptRoot '..\src') + [IO.Path]::PathSeparator + $env:PSModulePath
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1')
}

AfterAll {
    $env:PSModulePath = $previousModulePath
}

Describe 'Rewrite module contract' {
    It 'has a valid manifest and exports only the documented API' {
        $manifest = Test-ModuleManifest (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1')
        $manifest.ExportedFunctions.Count | Should -Be 15
        $manifest.ExportedVariables.Count | Should -Be 0
        $manifest.PowerShellVersion | Should -Be '5.1'
        $manifest.CompatiblePSEditions | Should -Contain 'Desktop'
        $manifest.CompatiblePSEditions | Should -Contain 'Core'
    }

    It 'exports the singular batch command and compatibility aliases' {
        (Get-Command Invoke-AUPackageBatch -Module Chocolatey-AU).CommandType | Should -Be 'Function'
        (Get-Command Update-AUPackages -Module Chocolatey-AU).Definition | Should -Be 'Invoke-AUPackageBatch'
        (Get-Command updateall -Module Chocolatey-AU).Definition | Should -Be 'Invoke-AUPackageBatch'
    }

    It 'provides complete comment-based help for each exported function' {
        foreach ($command in Get-Command -Module Chocolatey-AU -CommandType Function) {
            $help = Get-Help $command.Name -Full
            $help.Synopsis | Should -Not -BeNullOrEmpty -Because $command.Name
            $help.Description.Text | Should -Not -BeNullOrEmpty -Because $command.Name
            $examples = @($help.Examples.Example | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace($_.Code) })
            $examples.Count | Should -BeGreaterThan 0 -Because $command.Name
            foreach ($example in $examples) {
                $parseErrors = $null
                [Management.Automation.Language.Parser]::ParseInput($example.Code, [ref] $null, [ref] $parseErrors) | Out-Null
                @($parseErrors).Count | Should -Be 0 -Because "$($command.Name) example must parse"
            }
            $sourceExamples = [regex]::Matches($command.ScriptBlock.ToString(), '(?m)^[ \t]*\.EXAMPLE[ \t]*\r?\n(?<code>(?:[^\r\n]+\r?\n)+)')
            $sourceExamples.Count | Should -Be $examples.Count -Because $command.Name
            foreach ($example in $sourceExamples) {
                $parseErrors = $null
                [Management.Automation.Language.Parser]::ParseInput($example.Groups['code'].Value, [ref] $null, [ref] $parseErrors) | Out-Null
                @($parseErrors).Count | Should -Be 0 -Because "$($command.Name) complete example must parse"
            }
            $command.ScriptBlock.ToString() | Should -Match '(?m)^\s*\.INPUTS\s*$' -Because $command.Name
            $command.ScriptBlock.ToString() | Should -Match '(?m)^\s*\.OUTPUTS\s*$' -Because $command.Name
            foreach ($parameter in $command.ScriptBlock.Ast.ParamBlock.Parameters) {
                $parameterName = $parameter.Name.VariablePath.UserPath
                $parameterHelp = @($help.Parameters.Parameter | Where-Object Name -EQ $parameterName)
                $parameterHelp.Count | Should -Be 1 -Because "$($command.Name) parameter $parameterName"
                $parameterHelp[0].Description.Text | Should -Not -BeNullOrEmpty -Because "$($command.Name) parameter $parameterName"
            }
        }
    }

    It 'parses all new scripts without escape characters or global-scope operations' {
        $files = Get-ChildItem (Join-Path $PSScriptRoot '..\src') -Recurse -File
        foreach ($file in $files) {
            $content = [IO.File]::ReadAllText($file.FullName)
            $content.Contains([string] [char] 96) | Should -BeFalse -Because $file.Name
            $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref] $null, [ref] $errors)
            @($errors).Count | Should -Be 0 -Because $file.Name
            $scoped = @($ast.FindAll({
                        param($node)
                        ($node -is [Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.IsGlobal) -or
                        ($node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -like ('global' + ':*'))
                    }, $true))
            $scoped.Count | Should -Be 0 -Because $file.Name
        }
    }

    It 'extracts versions and respects delimiters' {
        Get-Version 'Last version: 1.2.3 beta 3.' | Should -Be '1.2.3-beta3'
        Get-Version 'https://example.test/kodi-17.6-Krypton-x86.exe' -Delimiter '-' | Should -Be '17.6'
        { Get-Version 'not-a-version' } | Should -Throw '*Invalid version*'
    }

    It 'propagates actual native process failures with their exit codes' {
        $executable = (Get-Process -Id $PID).Path
        {
            & (Get-Module Chocolatey-AU) {
                param($Executable)
                Invoke-AUNative -Command $Executable -ArgumentList @('-NoProfile', '-NonInteractive', '-Command', 'exit 7')
            } $executable
        } | Should -Throw '*exit code 7*'
    }
}

Describe 'Explicit context package updates' {
    InModuleScope Chocolatey-AU {
        BeforeAll {
            function New-TestPackage {
                param([string] $Root, [string] $Name = 'example')
                $directory = Join-Path $Root $Name
                New-Item -Path (Join-Path $directory 'tools') -ItemType Directory -Force | Out-Null
                $nuspec = '<package xmlns="http://schemas.microsoft.com/packaging/2015/06/nuspec.xsd"><metadata><id>' + $Name + '</id><version>1.0.0</version><description>Original description</description></metadata></package>'
                [IO.File]::WriteAllText((Join-Path $directory ($Name + '.nuspec')), $nuspec)
                [IO.File]::WriteAllText((Join-Path $directory 'tools\chocolateyInstall.ps1'), '$url32 = ''old.exe''' + [Environment]::NewLine + '$checksum32 = ''old''')
                New-AUContext -Path $directory -Options @{
                    NoCheckUrl          = $true
                    NoCheckChocoVersion = $true
                    ChecksumFor         = 'none'
                    NoHostOutput        = $true
                }
            }
        }

        BeforeEach {
            $context = New-TestPackage -Root (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
            Mock Invoke-AUNative { 'packed' }
        }

        It 'updates nuspec, applies callbacks in order and returns invocation-owned state' {
            $context.Latest.Events = [Collections.Generic.List[string]]::new()
            $result = Update-Package -Context $context -GetLatest {
                param($Context)
                $Context.Latest.Events.Add('latest')
                @{ Version = '1.1.0'; URL32 = 'https://example.test/new.exe' }
            } -BeforeUpdate {
                param($Context)
                $Context.Latest.Events.Add('before')
            } -SearchReplace {
                param($Context)
                $Context.Latest.Events.Add('replace')
                @{ 'tools\chocolateyInstall.ps1' = @{ 'old.exe' = $Context.Latest.URL32 } }
            } -AfterUpdate {
                param($Context)
                $Context.Latest.Events.Add('after')
            }
            $result.Updated | Should -BeTrue
            $result.Latest.Version | Should -Be '1.1.0'
            ([xml] [IO.File]::ReadAllText($result.NuspecPath)).package.metadata.version | Should -Be '1.1.0'
            [IO.File]::ReadAllText((Join-Path $context.Path 'tools\chocolateyInstall.ps1')) | Should -Match 'https://example.test/new.exe'
            ($context.Latest.Events -join ',') | Should -Be 'latest,before,replace,after'
            Should -Invoke Invoke-AUNative -Times 1 -Exactly -ParameterFilter { $Command -eq 'choco' -and $ArgumentList[0] -eq 'pack' }
        }

        It 'records initial progress without displaying it when host output is disabled' {
            $output = @(Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} } 6>&1)
            @($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] }).Count | Should -Be 0
            $output[-1].Result[0] | Should -Be 'Checking latest version'
        }

        It 'sets named installer variables without treating values as code or regex replacements' {
            $value = 'https://example.test/O''Brien/$1/$env:USERNAME/$(throw ''executed'')/file.exe?x=\path'
            $context.Latest.TargetUrl = $value
            $path = Join-Path $context.Path 'tools\chocolateyInstall.ps1'
            $original = '  $URL32  = "old.exe"  # keep this comment' + [Environment]::NewLine + '$checksum32 = ''old'''
            [IO.File]::WriteAllText($path, $original)
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                param($Context)
                @{ 'tools\chocolateyInstall.ps1' = @{
                        url32      = $Context.Latest.TargetUrl
                        checksum32 = ''
                    }
                }
            }
            $result.Updated | Should -BeTrue
            $actual = [IO.File]::ReadAllText($path)
            $expected = '  $URL32  = ' + (ConvertTo-AUSingleQuotedString -Value $value) + '  # keep this comment' + [Environment]::NewLine + '$checksum32 = '''''
            $actual | Should -BeExactly $expected
            $parsed = [Management.Automation.Language.Parser]::ParseInput($actual, [ref] $null, [ref] $null)
            $parsed.EndBlock.Statements[0].Right.Expression.Value | Should -BeExactly $value
        }

        It 'rejects unsafe or ambiguous assignment syntax and restores package files' -ForEach @(
            @{ Text = '$other = ''old'''; Message = '*found 0*' }
            @{ Text = '$url32 = ''a''; $url32 = ''b'''; Message = '*found 2*' }
            @{ Text = '$url32 = Get-Date'; Message = '*standalone*' }
            @{ Text = '$url32 += ''old'''; Message = '*standalone*' }
            @{ Text = '$url32 = ''old''; Write-Output ''extra'''; Message = '*standalone*' }
            @{ Text = 'Write-Output ''extra''; $url32 = ''old'''; Message = '*standalone*' }
            @{ Text = '$url32 = ''old'' > output.txt'; Message = '*standalone*' }
            @{ Text = '$url32 = (''old'')'; Message = '*standalone*' }
            @{ Text = '$url32 = ''unterminated'; Message = '*syntax errors*' }
            @{ Text = '$script:url32 = ''old'''; Message = '*found 0*' }
        ) {
            $path = Join-Path $context.Path 'tools\chocolateyInstall.ps1'
            [IO.File]::WriteAllText($path, $Text)
            $nuspecBefore = [IO.File]::ReadAllText((Join-Path $context.Path 'example.nuspec'))
            { Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                    @{ 'tools\chocolateyInstall.ps1' = @{ url32 = 'new' } }
                } } | Should -Throw $Message
            [IO.File]::ReadAllText($path) | Should -BeExactly $Text
            [IO.File]::ReadAllText((Join-Path $context.Path 'example.nuspec')) | Should -BeExactly $nuspecBefore
            Should -Invoke Invoke-AUNative -Times 0 -Exactly
        }

        It 'rejects non-string, multiline, and null-containing assignment values' -ForEach @(
            @{ Value = $null }
            @{ Value = 123 }
            @{ Value = @('a', 'b') }
            @{ Value = ('first' + [char] 10 + 'second') }
            @{ Value = ('first' + [char] 13 + 'second') }
            @{ Value = ('first' + [char] 0 + 'second') }
        ) {
            $context.Latest.Replacement = $Value
            { Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                    param($Context)
                    @{ 'tools\chocolateyInstall.ps1' = @{ url32 = $Context.Latest.Replacement } }
                } } | Should -Throw '*string*'
        }

        It 'supports explicit regex keys alongside variable assignments' {
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                @{ 'tools\chocolateyInstall.ps1' = [ordered] @{
                        url32       = 'https://example.test/new.exe'
                        'regex:old' = 'new-hash'
                    }
                }
            }
            $result.Updated | Should -BeTrue
            $actual = [IO.File]::ReadAllText((Join-Path $context.Path 'tools\chocolateyInstall.ps1'))
            $actual | Should -Match 'https://example.test/new.exe'
            $actual | Should -Match 'new-hash'
        }

        It 'preserves plain-word regex patterns when compatibility mode is enabled' {
            $context.Options.RegexSearchReplace = $true
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                @{ 'tools\chocolateyInstall.ps1' = @{ old = 'replaced' } }
            }
            $result.Updated | Should -BeTrue
            [IO.File]::ReadAllText((Join-Path $context.Path 'tools\chocolateyInstall.ps1')) | Should -Match 'replaced.exe'
        }

        It 'requires explicit regex mode for plain-word replacements in non-script files' {
            $path = Join-Path $context.Path 'notes.txt'
            [IO.File]::WriteAllText($path, 'old')
            { Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                    @{ 'notes.txt' = @{ old = 'new' } }
                } } | Should -Throw '*require a .ps1*'
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace {
                @{ 'notes.txt' = @{ 'regex:old' = 'new' } }
            }
            $result.Updated | Should -BeTrue
            [IO.File]::ReadAllText($path) | Should -BeExactly 'new'
        }

        It 'does not update equal versions or create global Latest or hook functions' {
            $before = @(Get-Variable -Scope Global | ForEach-Object Name)
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} }
            $result.Updated | Should -BeFalse
            $after = @(Get-Variable -Scope Global | ForEach-Object Name)
            @($after | Where-Object { $_ -notin $before }).Count | Should -Be 0
            Should -Invoke Invoke-AUNative -Times 0 -Exactly
        }

        It 'does not run callbacks or mutate files during WhatIf' {
            $before = [IO.File]::ReadAllText((Join-Path $context.Path 'example.nuspec'))
            $result = Update-Package -Context $context -GetLatest { throw 'must not run' } -SearchReplace { throw 'must not run' } -WhatIf
            $result.Updated | Should -BeFalse
            [IO.File]::ReadAllText($result.NuspecPath) | Should -BeExactly $before
            Should -Invoke Invoke-AUNative -Times 0 -Exactly
        }

        It 'uses forced date notation and explicit overrides' {
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} } -Force
            $result.RemoteVersion | Should -Be ('1.0.0.' + (Get-Date -Format 'yyyyMMdd'))
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} } -Force -Version '0.9'
            $result.RemoteVersion | Should -Be '0.9'
        }

        It 'compares prereleases below stable versions and ignores build metadata' {
            $result = Update-Package -Context $context -GetLatest { @{ Version = '1.0.0-beta' } } -SearchReplace { @{} }
            $result.Updated | Should -BeFalse
            Compare-AUVersion -Left '1.0.0+build2' -Right '1.0.0+build1' | Should -Be 0
            { Update-Package -Context $context -GetLatest { @{ Version = '1.1.0-beta.1' } } -SearchReplace { @{} } } | Should -Throw '*Invalid version*'
        }

        It 'verifies and calculates checksums without executing the installer' {
            $installer = Join-Path $TestDrive 'installer.exe'
            [IO.File]::WriteAllText($installer, 'test binary')
            $context.Latest.URL32 = $installer
            $context.Latest.Checksum32 = (Get-FileHash $installer -Algorithm SHA256).Hash
            $result = Update-Package -Context $context -ChecksumFor 32 -GetLatest { @{ Version = '1.1.0' } } -SearchReplace { @{} }
            $result.Latest.Checksum32 | Should -Be ((Get-FileHash $installer).Hash.ToLowerInvariant())
            $result.Latest.ChecksumType32 | Should -Be 'sha256'
            $context.Latest.Checksum32 = 'bad'
            { Update-Package -Context $context -ChecksumFor 32 -GetLatest { @{ Version = '1.2.0' } } -SearchReplace { @{} } } | Should -Throw '*mismatch*'
        }

        It 'rolls back files and newly created artifacts if packing fails' {
            $nuspec = Join-Path $context.Path 'example.nuspec'
            $before = [IO.File]::ReadAllText($nuspec)
            Mock Invoke-AUNative { throw 'pack failed' }
            {
                Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace { @{} } -BeforeUpdate {
                    param($Context)
                    [IO.File]::WriteAllText((Join-Path $Context.Path 'new-file.txt'), 'new')
                }
            } | Should -Throw '*pack failed*'
            [IO.File]::ReadAllText($nuspec) | Should -BeExactly $before
            Test-Path (Join-Path $context.Path 'new-file.txt') | Should -BeFalse
        }

        It 'rejects replacement paths outside the package and missing patterns' {
            { Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace { @{ '..\outside.txt' = @{ x = 'y' } } } } | Should -Throw '*inside the package*'
            { Update-Package -Context $context -GetLatest { @{ Version = '1.1.0' } } -SearchReplace { @{ 'tools\chocolateyInstall.ps1' = @{ 'not-found' = 'y' } } } } | Should -Throw '*Search pattern not found*'
            ([xml] [IO.File]::ReadAllText((Join-Path $context.Path 'example.nuspec'))).package.metadata.version | Should -Be '1.0.0'
        }

        It 'updates stream files oldest first without cross-stream state leakage' {
            $result = Update-Package -Context $context -GetLatest {
                @{ Shared = 'common'; Streams = [ordered] @{ newer = @{ Version = '3.0'; OnlyNew = 'yes' }; older = @{ Version = '2.0' } } }
            } -SearchReplace {
                param($Context)
                if ($Context.Latest.Stream -eq 'older' -and $Context.Latest.ContainsKey('OnlyNew')) {
                    throw 'stream state leaked'
                }
                @{}
            }
            $result.Updated | Should -BeTrue
            @($result.Streams.Keys)[0] | Should -Be 'older'
            $versions = Get-Content -LiteralPath $result.StreamsPath -Raw | ConvertFrom-Json
            $versions.older | Should -Be '2.0'
            $versions.newer | Should -Be '3.0'
            $result.RemoteVersion | Should -Be '3.0'
        }

        It 'reports the last updated stream rather than a newer unchanged stream' {
            [IO.File]::WriteAllText((Join-Path $context.Path 'example.json'), '{"older":"1.0","newer":"3.0"}')
            $result = Update-Package -Context $context -GetLatest {
                @{ Streams = [ordered] @{ newer = @{ Version = '3.0' }; older = @{ Version = '2.0' } } }
            } -SearchReplace { @{} }
            $result.Updated | Should -BeTrue
            $result.RemoteVersion | Should -Be '2.0'
            $result.NuspecVersion | Should -Be '1.0'
        }

        It 'owns nested dictionaries instead of sharing the callers state' {
            $latest = @{ Options = @{ Headers = @{ Accept = 'original' } } }
            $first = New-AUContext -Path $context.Path -Latest $latest
            $second = New-AUContext -Path $context.Path -Latest $latest
            $first.Latest.Options.Headers.Accept = 'changed'
            $second.Latest.Options.Headers.Accept | Should -Be 'original'
            $latest.Options.Headers.Accept | Should -Be 'original'
        }

        It 'preserves ignored streams, selects streams and validates force selection' {
            [IO.File]::WriteAllText((Join-Path $context.Path 'example.json'), '{"older":"ignore","newer":"2.0"}')
            $getLatest = { @{ Streams = [ordered] @{ newer = @{ Version = '3.0' }; older = @{ Version = '2.0' } } } }
            $result = Update-Package -Context $context -GetLatest $getLatest -SearchReplace { @{} } -Force
            $result.Streams.Count | Should -Be 1
            (Get-Content -LiteralPath $result.StreamsPath -Raw | ConvertFrom-Json).older | Should -Be 'ignore'
            { Update-Package -Context $context -GetLatest $getLatest -SearchReplace { @{} } -Force -IncludeStream older, newer } | Should -Throw '*single stream*'
            { Update-Package -Context $context -GetLatest $getLatest -SearchReplace { @{} } -IncludeStream missing } | Should -Throw '*Unknown stream*'
        }

        It 'trims readme lines exactly and safely encodes XML characters' {
            [IO.File]::WriteAllLines((Join-Path $context.Path 'README.md'), @('skip', 'skip', 'A & B < C', 'skip'))
            $package = Get-AUPackageResult -Path $context.Path
            Set-DescriptionFromReadme -Package $package -SkipFirst 2 -SkipLast 1
            ([xml] [IO.File]::ReadAllText($package.NuspecPath)).package.metadata.description | Should -Be 'A & B < C'
        }

        It 'can ignore packages and enforces callback output contracts' {
            (Update-Package -Context $context -GetLatest { 'ignore' } -SearchReplace { @{} }).Ignored | Should -BeTrue
            { Update-Package -Context $context -GetLatest { 'unexpected'; @{ Version = '2.0' } } -SearchReplace { @{} } } | Should -Throw '*exactly one hashtable*'
        }

        It 'distinguishes gallery absence from network failures' {
            Mock Test-AUGalleryVersion { $true }
            $result = Update-Package -Context $context -NoCheckChocoVersion:$false -GetLatest { @{ Version = '2.0' } } -SearchReplace { @{} }
            $result.Updated | Should -BeFalse
            Mock Test-AUGalleryVersion { throw 'network unavailable' }
            { Update-Package -Context $context -NoCheckChocoVersion:$false -GetLatest { @{ Version = '2.0' } } -SearchReplace { @{} } } | Should -Throw '*network unavailable*'
        }

        It 'honors explicit parameters over defaults and rejects invalid defaults' {
            $context.Options.Force = $true
            $result = Update-Package -Context $context -Force:$false -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} }
            $result.Updated | Should -BeFalse
            $context.Options.Timeout = 0
            { Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} } } | Should -Throw '*Timeout*'
        }

        It 'embeds both architectures with suffixes, headers and checksums' {
            $source = Join-Path $TestDrive 'source.exe'
            [IO.File]::WriteAllText($source, 'installer')
            $context.Latest.URL32 = $source
            $context.Latest.URL64 = $source
            Get-RemoteFiles -Context $context -Purge
            Test-Path (Join-Path $context.Path 'tools\source_x32.exe') | Should -BeTrue
            Test-Path (Join-Path $context.Path 'tools\source_x64.exe') | Should -BeTrue
            $context.Latest.FileName32 | Should -Be 'source_x32.exe'
            $context.Latest.Checksum64 | Should -Be ((Get-FileHash $source).Hash.ToLowerInvariant())
        }

        It 'hashes local files and propagates native command failures' {
            $file = Join-Path $TestDrive 'hash.txt'
            [IO.File]::WriteAllText($file, 'abc')
            Get-RemoteChecksum -Url $file | Should -Be ((Get-FileHash $file).Hash.ToLowerInvariant())
            { Get-RemoteChecksum -Url 'not a URL' } | Should -Throw
        }

        It 'pushes only the latest archive unless All is requested' {
            [IO.File]::WriteAllText((Join-Path $context.Path 'example.1.0.nupkg'), 'old')
            [IO.File]::WriteAllText((Join-Path $context.Path 'example.2.0.nupkg'), 'new')
            Push-Package -Path $context.Path -All | Out-Null
            Should -Invoke Invoke-AUNative -Times 2 -Exactly -ParameterFilter { $ArgumentList[0] -eq 'push' }
        }
    }
}

Describe 'Data-based package updates' {
    InModuleScope Chocolatey-AU {
        BeforeEach {
            $packagePath = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -Path (Join-Path $packagePath 'tools') -ItemType Directory -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $packagePath 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
            $installer = Join-Path $packagePath 'tools\chocolateyInstall.ps1'
            [IO.File]::WriteAllText($installer, '$url64 = ''old.exe''' + [Environment]::NewLine + '$checksum64 = ''old''')
            $latest = @{ Version = '1.1.0'; URL64 = 'https://example.test/new.exe'; Checksum64 = 'abc123' }
            $replacements = @{ 'tools\chocolateyInstall.ps1' = @{ url64 = $latest.URL64; checksum64 = $latest.Checksum64 } }
            Mock Invoke-AUNative { 'packed' }
        }

        It 'updates and packs from release data without user callbacks' {
            $parameters = @{ Path = $packagePath; Latest = $latest; Replacements = $replacements; NoCheckUrl = $true; NoCheckChocoVersion = $true; ChecksumFor = 'none' }
            $result = Update-AUPackage @parameters
            $result.Updated | Should -BeTrue
            [IO.File]::ReadAllText($installer) | Should -Match 'https://example.test/new.exe'
            [IO.File]::ReadAllText($installer) | Should -Match 'abc123'
            ([xml] [IO.File]::ReadAllText($result.NuspecPath)).package.metadata.version | Should -Be '1.1.0'
            Should -Invoke Invoke-AUNative -Times 1 -Exactly
        }

        It 'uses a real checksum from Get-LatestVersion in the updated script' {
            $download = Join-Path $TestDrive 'installer.exe'
            [IO.File]::WriteAllText($download, 'fixture installer')
            $latest = Get-LatestVersion -Version '1.1.0' -Url64 $download -NoHostOutput
            $replacements = @{ 'tools\chocolateyInstall.ps1' = @{ url64 = $latest.URL64; checksum64 = $latest.Checksum64 } }
            $parameters = @{ Path = $packagePath; Latest = $latest; Replacements = $replacements; NoCheckUrl = $true; NoCheckChocoVersion = $true; ChecksumFor = 'none' }
            $result = Update-AUPackage @parameters
            $result.Updated | Should -BeTrue
            [IO.File]::ReadAllText($installer) | Should -Match ([regex]::Escape((Get-FileHash $download).Hash.ToLowerInvariant()))
        }

        It 'previews without changing files or packing' {
            $parameters = @{ Path = $packagePath; Latest = $latest; Replacements = $replacements; WhatIf = $true }
            $result = Update-AUPackage @parameters
            $result.Updated | Should -BeFalse
            [IO.File]::ReadAllText($installer) | Should -Match 'old.exe'
            Should -Invoke Invoke-AUNative -Times 0 -Exactly
        }

        It 'restores files if packing fails' {
            Mock Invoke-AUNative { throw 'packing failed' }
            $parameters = @{ Path = $packagePath; Latest = $latest; Replacements = $replacements; NoCheckUrl = $true; NoCheckChocoVersion = $true; ChecksumFor = 'none' }
            { Update-AUPackage @parameters } | Should -Throw '*packing failed*'
            [IO.File]::ReadAllText($installer) | Should -Match 'old.exe'
            ([xml] [IO.File]::ReadAllText((Join-Path $packagePath 'example.nuspec'))).package.metadata.version | Should -Be '1.0.0'
        }

        It 'rejects a checksum mismatch before changing files' {
            Mock Get-RemoteChecksum { 'different' }
            $parameters = @{ Path = $packagePath; Latest = $latest; Replacements = $replacements; NoCheckUrl = $true; NoCheckChocoVersion = $true }
            { Update-AUPackage @parameters } | Should -Throw '*Hash for 64 bit version mismatch*'
            [IO.File]::ReadAllText($installer) | Should -Match 'old.exe'
            Should -Invoke Invoke-AUNative -Times 0 -Exactly
        }

        It 'rejects stream data instead of applying one stream values to another' {
            $parameters = @{ Path = $packagePath; Latest = @{ Streams = @{ stable = $latest } }; Replacements = $replacements }
            { Update-AUPackage @parameters } | Should -Throw '*Multiple streams*'
        }

        It 'runs callbacks with stream selection through the unified command' {
            $context = New-AUContext -Path $packagePath -Options @{ NoCheckUrl = $true; NoCheckChocoVersion = $true; ChecksumFor = 'none' }
            $parameters = @{
                Context = $context
                GetLatest = { @{ Streams = [ordered] @{ stable = @{ Version = '1.1.0' }; beta = @{ Version = '1.2.0' } } } }
                SearchReplace = { @{} }
                IncludeStream = @('stable')
            }
            $result = Update-AUPackage @parameters
            $result.Updated | Should -BeTrue
            $result.Streams.Count | Should -Be 1
            $result.Streams.Contains('stable') | Should -BeTrue
            Should -Invoke Invoke-AUNative -Times 1 -Exactly
        }

        It 'previews callbacks without running them' {
            $context = New-AUContext -Path $packagePath
            $parameters = @{ Context = $context; GetLatest = { throw 'callback ran' }; SearchReplace = { throw 'callback ran' }; WhatIf = $true }
            $result = Update-AUPackage @parameters
            $result.Updated | Should -BeFalse
            Should -Invoke Invoke-AUNative -Times 0 -Exactly
        }

        It 'forwards both update hooks to the callback engine' {
            $context = New-AUContext -Path $packagePath -Options @{ NoCheckUrl = $true; NoCheckChocoVersion = $true; ChecksumFor = 'none' }
            $parameters = @{
                Context = $context
                GetLatest = { @{ Version = '1.1.0' } }
                SearchReplace = { @{} }
                BeforeUpdate = { 'before hook' }
                AfterUpdate = { 'after hook' }
            }
            $result = Update-AUPackage @parameters
            $result.Result | Should -Contain 'before hook'
            $result.Result | Should -Contain 'after hook'
        }

        It 'rejects mixing release data and callback parameters' {
            $parameters = @{ Context = (New-AUContext -Path $packagePath); GetLatest = { $latest }; SearchReplace = { @{} }; Latest = $latest }
            { Update-AUPackage @parameters } | Should -Throw '*parameter set*'
        }
    }
}

Describe 'Release information' {
    InModuleScope Chocolatey-AU {
        It 'enriches existing release data and verifies supplied checksums' {
            Mock Get-RemoteChecksum { 'abc123' }
            $original = @{ Version = '1.2.3'; URL64 = 'https://example.test/installer.msi'; Checksum64 = 'abc123'; Custom = 'kept'; Options = @{ Headers = @{ 'X-Test' = 'value' } } }
            $parameters = @{ Latest = $original; NoHostOutput = $true }
            $result = Get-LatestVersion @parameters
            $result.Custom | Should -Be 'kept'
            $result.Checksum64 | Should -Be 'abc123'
            $result.ChecksumType64 | Should -Be 'sha256'
            $original.ContainsKey('ChecksumType64') | Should -BeFalse
            Should -Invoke Get-RemoteChecksum -Times 1 -Exactly -ParameterFilter { $Headers['X-Test'] -eq 'value' }
            $original.Checksum64 = 'wrong'
            { Get-LatestVersion @parameters } | Should -Throw '*mismatch*'
        }

        It 'returns supplied version, URL, and calculated checksum as data' {
            Mock Get-RemoteChecksum { 'abc123' }
            $latest = Get-LatestVersion -Version '1.2.3' -Url64 'https://example.test/installer.msi'
            $latest.Version | Should -Be '1.2.3'
            $latest.URL64 | Should -Be 'https://example.test/installer.msi'
            $latest.Checksum64 | Should -Be 'abc123'
            $latest.ChecksumType64 | Should -Be 'sha256'
            Should -Invoke Get-RemoteChecksum -Times 1 -Exactly
        }

        It 'selects one GitHub release asset and permits skipping checksum downloads' {
            Mock Invoke-RestMethod { [pscustomobject] @{ tag_name = 'v2.0.0'; assets = @([pscustomobject] @{ name = 'app-x64.msi'; browser_download_url = 'https://example.test/app.msi' }) } }
            Mock Get-RemoteChecksum { throw 'checksum should not run' }
            $latest = Get-LatestVersion -Repository 'owner/project' -Asset64 '*-x64.msi' -ChecksumFor none
            $latest.Version | Should -Be '2.0.0'
            $latest.URL64 | Should -Be 'https://example.test/app.msi'
            $latest.ContainsKey('Checksum64') | Should -BeFalse
            Should -Invoke Get-RemoteChecksum -Times 0 -Exactly
        }

        It 'rejects ambiguous GitHub assets' {
            Mock Invoke-RestMethod { [pscustomobject] @{ tag_name = 'v2.0.0'; assets = @([pscustomobject] @{ name = 'a.msi' }, [pscustomobject] @{ name = 'b.msi' }) } }
            { Get-LatestVersion -Repository 'owner/project' -Asset64 '*.msi' } | Should -Throw '*exactly one*'
        }

        It 'keeps API credentials separate from installer download headers' {
            Mock Invoke-RestMethod { [pscustomobject] @{ tag_name = 'v2.0.0'; assets = @([pscustomobject] @{ name = 'app.msi'; browser_download_url = 'https://example.test/app.msi' }) } }
            Mock Get-RemoteChecksum { 'hash' }
            $parameters = @{ Repository = 'owner/project'; Asset64 = '*.msi'; ApiHeaders = @{ Authorization = 'secret' }; Headers = @{ 'X-Download' = 'value' }; NoHostOutput = $true }
            $latest = Get-LatestVersion @parameters
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Headers.Authorization -eq 'secret' -and -not $Headers.ContainsKey('X-Download') }
            Should -Invoke Get-RemoteChecksum -Times 1 -Exactly -ParameterFilter { $Headers['X-Download'] -eq 'value' -and -not $Headers.ContainsKey('Authorization') }
            $latest.Options.Headers.ContainsKey('Authorization') | Should -BeFalse
        }
    }
}

Describe 'Maintainer script migration' {
    BeforeEach {
        $migrationRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -Path $migrationRoot -ItemType Directory | Out-Null
        $source = Join-Path $migrationRoot 'update.ps1'
        $destination = Join-Path $migrationRoot 'converted.ps1'
        $legacy = @'
Import-Module Chocolatey-AU
$au_ChecksumFor = 'none'
$au_NoCheckChocoVersion = $true
$au_NoCheckUrl = $true
function SCOPEau_GetLatest { @{ Version = '1.0.0'; URL32 = 'new.exe' } }
function SCOPEau_SearchReplace {
    @{ 'tools\chocolateyInstall.ps1' = @{ 'old.exe' = "$($Latest.URL32)" } }
}
Update-Package
'@
        $legacy = $legacy.Replace('SCOPE', ('global' + ':'))
        [IO.File]::WriteAllText($source, $legacy)
    }

    It 'converts hooks and options and preserves the original' {
        $before = [IO.File]::ReadAllText($source)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Diagnostics | Should -BeNullOrEmpty
        $result.Success | Should -BeTrue
        $result.Written | Should -BeTrue
        $result.Script | Should -Match '(?m)^\[CmdletBinding\(\)\]\r?\nparam\(\r?\n    \[Parameter\(\)\]\r?\n    \[hashtable\] \$AUOptions = @\{\}\r?\n\)'
        $result.Script | Should -Match '\$AUOptions.ChecksumFor'
        $result.Script | Should -Match 'Get-LatestVersion @AUReleaseParameters'
        $result.Script | Should -Match 'Update-AUPackage @AUUpdateParameters'
        $result.Script | Should -Not -Match 'function au_|New-AUUpdateRunner|\$\{function:'
        $result.Script | Should -Match 'RegexSearchReplace = \$true'
        [IO.File]::ReadAllText($source) | Should -BeExactly $before
        $nuspec = '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>'
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), $nuspec)
        $package = & $destination
        $package.Updated | Should -BeFalse
        $package.Latest.Version | Should -Be '1.0.0'
    }

    It 'executes migrated plain-word patterns as regex rather than variable names' {
        $text = $legacy.Replace("Version = '1.0.0'", "Version = '1.1.0'").Replace("'old.exe' =", "'old' =")
        [IO.File]::WriteAllText($source, $text)
        New-Item -Path (Join-Path $migrationRoot 'tools') -ItemType Directory | Out-Null
        $installerPath = Join-Path $migrationRoot 'tools\chocolateyInstall.ps1'
        [IO.File]::WriteAllText($installerPath, '$url32 = ''old''')
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        Mock Invoke-AUNative { 'packed' } -ModuleName Chocolatey-AU
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        $package = & $destination
        $package.Updated | Should -BeTrue
        [IO.File]::ReadAllText($installerPath) | Should -BeExactly '$url32 = ''new.exe'''
    }

    It 'supports verbose output from converted scripts' {
        $text = $legacy.Replace("@{ Version = '1.0.0'", "Write-Verbose 'Checking latest version'; @{ Version = '1.0.0'")
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        $output = @(& $destination -Verbose 4>&1)
        @($output | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] -and $_.Message -eq 'Checking latest version' }).Count | Should -Be 1
        $output[-1].PSObject.TypeNames | Should -Contain 'AUPackage'
    }

    It 'inlines release lookup assignments without defining functions' {
        $text = $legacy.Replace("@{ Version = '1.0.0'; URL32 = 'new.exe' }", '$version = ''1.0.0''; $url = ''new.exe''; @{ Version = $version; URL32 = $url }')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $migration.Script | Should -Not -Match '(?im)^\s*function\s+'
        $package = & $destination
        $package.Latest.URL32 | Should -Be 'new.exe'
    }

    It 'inlines an assigned web lookup and preserves custom release fields' {
        $lookup = '$release = Invoke-RestMethod -Uri ''https://example.test/latest''; @{ Version = $release.version; URL32 = $release.url; Custom = $release.custom }'
        $text = $legacy.Replace("@{ Version = '1.0.0'; URL32 = 'new.exe' }", $lookup)
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        Mock Invoke-RestMethod { [pscustomobject] @{ version = '1.0.0'; url = 'new.exe'; custom = 'retained' } }
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $package = & $destination
        $package.Latest.Custom | Should -Be 'retained'
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly
    }

    It 'preserves a local helper and invokes it in the package directory' {
        $helper = @'
function Get-ReleaseMetadata {
    [IO.File]::WriteAllText((Join-Path (Get-Location).Path 'helper-marker.txt'), 'called')
    [pscustomobject] @{ Version = '1.0.0' }
}
'@
        $text = $helper + [Environment]::NewLine + $legacy.Replace("@{ Version = '1.0.0'; URL32 = 'new.exe' }", '$release = Get-ReleaseMetadata; @{ Version = $release.Version; URL32 = ''new.exe'' }')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $migration.Script | Should -Match 'function Get-ReleaseMetadata'
        Push-Location -LiteralPath $TestDrive
        try {
            $package = & $destination
            (Get-Location).Path | Should -Be $TestDrive
        }
        finally {
            Pop-Location
        }
        $package.Updated | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $migrationRoot 'helper-marker.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $TestDrive 'helper-marker.txt') | Should -BeFalse
    }

    It 'preserves literal helper text containing escapes and global text' {
        $helper = @'
function Get-ReleaseMetadata {
    $description = "global:example`nnext line"
    [pscustomobject] @{ Version = '1.0.0' }
}
'@
        $text = $helper + [Environment]::NewLine + $legacy.Replace("@{ Version = '1.0.0'; URL32 = 'new.exe' }", '$release = Get-ReleaseMetadata; @{ Version = $release.Version; URL32 = ''new.exe'' }')
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $migration.Script | Should -Match ([regex]::Escape($helper.Trim()))
    }

    It 'preserves helper arguments and restores the working directory on failure' {
        $helper = @'
function Get-ReleaseMetadata {
    if ($args[0] -eq 'fail') { throw 'lookup failed' }
    [pscustomobject] @{ Version = '1.0.0' }
}
'@
        $text = $helper + [Environment]::NewLine + $legacy.Replace("@{ Version = '1.0.0'; URL32 = 'new.exe' }", '$release = Get-ReleaseMetadata fail; @{ Version = $release.Version; URL32 = ''new.exe'' }')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        Push-Location -LiteralPath $TestDrive
        try {
            $preview = & $destination -AUOptions @{ WhatIf = $true }
            $preview.Updated | Should -BeFalse
            { & $destination } | Should -Throw '*lookup failed*'
            (Get-Location).Path | Should -Be $TestDrive
        }
        finally {
            Pop-Location
        }
    }

    It 'honors explicit checksum options over supplied batch defaults' {
        $text = $legacy.Replace('$au_ChecksumFor = ''none''', '').Replace('Update-Package', 'Update-Package -ChecksumFor none')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        Mock Get-RemoteChecksum { throw 'checksum must not run' } -ModuleName Chocolatey-AU
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $package = & $destination -AUOptions @{ ChecksumFor = 'all' }
        $package.Updated | Should -BeFalse
        Should -Invoke Get-RemoteChecksum -ModuleName Chocolatey-AU -Times 0 -Exactly
    }

    It 'honors an explicit false switch over legacy option defaults' {
        $text = $legacy.Replace('Update-Package', 'Update-Package -NoCheckUrl:$false')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        Mock Test-AUDownloadUrl { } -ModuleName Chocolatey-AU
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $package = & $destination
        $package.Updated | Should -BeFalse
        Should -Invoke Test-AUDownloadUrl -ModuleName Chocolatey-AU -Times 1 -Exactly
    }

    It 'reports optional update hooks rather than changing their timing' {
        $text = $legacy.Replace("Version = '1.0.0'", "Version = '1.1.0'")
        $text = $text.Replace('Update-Package', @'
function au_BeforeUpdate { 'before hook' }
function au_AfterUpdate { 'after hook' }
Update-Package -NoReadme
'@)
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeFalse
        $migration.Diagnostics -join ' ' | Should -Match 'au_BeforeUpdate.*timing'
        Test-Path $destination | Should -BeFalse
    }

    It 'does not evaluate release data during a converted script preview' {
        $text = $legacy.Replace("Version = '1.0.0'", "Version = 'invalid-version'")
        $text = $text.Replace('Update-Package', 'Update-Package -WhatIf')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        $package = & $destination
        $package.Updated | Should -BeFalse
    }

    It 'honors ambient WhatIf preference without evaluating release data' {
        $text = $legacy.Replace("Version = '1.0.0'", "Version = 'invalid-version'")
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        $package = & { $WhatIfPreference = $true; & $destination }
        $package.Updated | Should -BeFalse
    }

    It 'honors an explicit WhatIf false under ambient WhatIf preference' {
        $text = $legacy.Replace('Update-Package', 'Update-Package -WhatIf:$false')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        $package = & { $WhatIfPreference = $true; & $destination }
        $package.Latest.Version | Should -Be '1.0.0'
    }

    It 'does not invoke hooks inherited from the calling scope' {
        function au_BeforeUpdate { throw 'caller hook must not run' }
        $text = $legacy.Replace("Version = '1.0.0'", "Version = '1.1.0'")
        [IO.File]::WriteAllText($source, $text)
        New-Item -Path (Join-Path $migrationRoot 'tools') -ItemType Directory | Out-Null
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'tools\chocolateyInstall.ps1'), '$url32 = ''old.exe''')
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        Mock Invoke-AUNative { 'packed' } -ModuleName Chocolatey-AU
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        (& $destination).Updated | Should -BeTrue
    }

    It 'reports stream data rather than applying a single-stream migration' {
        $streams = "@{ Streams = [ordered] @{ stable = @{ Version = '1.2.0'; URL32 = 'stable.exe' }; previous = @{ Version = '1.1.0'; URL32 = 'previous.exe' } } }"
        $text = $legacy.Replace("@{ Version = '1.0.0'; URL32 = 'new.exe' }", $streams)
        $text = $text.Replace("'old.exe' =", "'old.exe|previous.exe|stable.exe' =")
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeFalse
        $migration.Diagnostics -join ' ' | Should -Match 'streams require manual migration'
        Test-Path $destination | Should -BeFalse
    }

    It 'reports replacements that depend on updater-owned package state' {
        $text = $legacy.Replace('$Latest.URL32', '$Latest.NuspecVersion')
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeFalse
        $migration.Diagnostics -join ' ' | Should -Match 'Latest.NuspecVersion.*manual migration'
        Test-Path $destination | Should -BeFalse
    }

    It 'reports indexed updater-owned state in replacements' {
        $text = $legacy.Replace('$Latest.URL32', '$Latest[''NuspecVersion'']')
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeFalse
        $migration.Diagnostics -join ' ' | Should -Match 'Latest.NuspecVersion.*manual migration'
        Test-Path $destination | Should -BeFalse
    }

    It 'reports replacement-side commands that could run when no update is needed' {
        $text = $legacy.Replace('"$($Latest.URL32)"', '$(Get-Date)')
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeFalse
        $migration.Diagnostics -join ' ' | Should -Match 'SearchReplace expressions.*manual migration'
        Test-Path $destination | Should -BeFalse
    }

    It 'reports hook-local variables that would overlap script scope' {
        $text = '$release = ''outside''' + [Environment]::NewLine + $legacy.Replace("@{ Version = '1.0.0'", '$release = ''inside''; @{ Version = ''1.0.0''')
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeFalse
        $migration.Diagnostics -join ' ' | Should -Match 'release.*overlaps script scope'
        Test-Path $destination | Should -BeFalse
    }

    It 'preserves comments around inlined release and replacement data' {
        $text = $legacy.Replace("@{ Version = '1.0.0'", ('# release lookup' + [Environment]::NewLine + "    @{ Version = '1.0.0'"))
        $text = $text.Replace("    @{ 'tools\chocolateyInstall.ps1'", ('    # replacement rules' + [Environment]::NewLine + "    @{ 'tools\chocolateyInstall.ps1'"))
        [IO.File]::WriteAllText($source, $text)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Diagnostics | Should -BeNullOrEmpty
        $migration.Script | Should -Match '# release lookup'
        $migration.Script | Should -Match '# replacement rules'
    }

    It 'refuses a forced update when replacements use the effective version' {
        $text = $legacy.Replace('$Latest.URL32', '$Latest.Version')
        [IO.File]::WriteAllText($source, $text)
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $migration.Success | Should -BeTrue
        { & $destination -AUOptions @{ Force = $true } } | Should -Throw '*Forced updates with Latest.Version replacements require manual migration*'
    }

    It 'rewrites escaped regex capture strings without changing their meaning' {
        $text = [IO.File]::ReadAllText($source)
        $replacement = '"' + [char] 96 + '$1''$($Latest.URL32)''"'
        $text = $text.Replace('"$($Latest.URL32)"', $replacement)
        [IO.File]::WriteAllText($source, $text)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Diagnostics | Should -BeNullOrEmpty
        $result.Success | Should -BeTrue
        $result.Script.Contains([string] [char] 96) | Should -BeFalse
        $value = & {
            param($Script)
            $ast = [Management.Automation.Language.Parser]::ParseInput($Script, [ref] $null, [ref] $null)
            $assignment = $ast.Find({ param($node) $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$AUReplacements' }, $true)
            $AULatest = @{ URL32 = 'new.exe' }
            . ([scriptblock]::Create($assignment.Extent.Text))
            $AUReplacements
        } $result.Script
        $value['tools\chocolateyInstall.ps1']['old.exe'] | Should -BeExactly '$1''new.exe'''
    }

    It 'reports before-update downloads as requiring manual migration' {
        $text = [IO.File]::ReadAllText($source).Replace('Update-Package', 'function au_BeforeUpdate { param([AUPackage] $Package) Get-RemoteFiles -Purge }; Update-Package')
        [IO.File]::WriteAllText($source, $text)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Success | Should -BeFalse
        $result.Diagnostics -join ' ' | Should -Match 'au_BeforeUpdate.*timing'
        Test-Path $destination | Should -BeFalse
    }

    It 'reports dynamic or ambiguous constructs and writes nothing' {
        [IO.File]::AppendAllText($source, [Environment]::NewLine + 'Invoke-Expression $code')
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Success | Should -BeFalse
        $result.Diagnostics | Should -Not -BeNullOrEmpty
        Test-Path $destination | Should -BeFalse
    }

    It 'reports scope-sensitive helpers instead of guessing at variable capture' {
        [IO.File]::AppendAllText($source, [Environment]::NewLine + 'function helper { $Latest.Version }')
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Success | Should -BeFalse
        Test-Path $destination | Should -BeFalse
    }

    It 'reports free caller variables inside hooks instead of producing broken callbacks' {
        $text = $legacy.Replace("Version = '1.0.0'", 'Version = $remoteVersion')
        [IO.File]::WriteAllText($source, $text)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Success | Should -BeFalse
        $result.Diagnostics -join ' ' | Should -Match 'remoteVersion'
        Test-Path $destination | Should -BeFalse
    }

    It 'supports preview and prevents accidental overwrite' {
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination -WhatIf
        $result.Success | Should -BeTrue
        $result.Written | Should -BeFalse
        Test-Path $destination | Should -BeFalse
        { ConvertTo-AUUpdateScript -Path $source -OutputPath $source -Force } | Should -Throw '*never overwrites*'
    }

    It 'reports requirements instead of discarding them' {
        [IO.File]::WriteAllText($source, '#requires -Version 7.0' + [Environment]::NewLine + $legacy)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Success | Should -BeFalse
        $result.Diagnostics -join ' ' | Should -Match 'requirements'
        Test-Path $destination | Should -BeFalse
    }

    It 'handles empty legacy function parameter lists and escaped literal dollars' {
        $text = $legacy.Replace('au_GetLatest {', 'au_GetLatest() {').Replace('au_SearchReplace {', 'au_SearchReplace() {')
        $replacement = '"' + [char] 96 + '$Latest.URL32 $($Latest.URL32)"'
        $text = $text.Replace('"$($Latest.URL32)"', $replacement)
        [IO.File]::WriteAllText($source, $text)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Diagnostics | Should -BeNullOrEmpty
        $result.Success | Should -BeTrue
        $result.Script | Should -Match '\$Latest.URL32 '
    }

    It 'preserves source comments when converting a no-parameter advanced hook' {
        $text = '# Maintainer license notice' + [Environment]::NewLine + $legacy
        $text = $text.Replace("au_GetLatest {", 'au_GetLatest { [CmdletBinding()] param()')
        [IO.File]::WriteAllText($source, $text)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Diagnostics | Should -BeNullOrEmpty
        $result.Script | Should -Match '# Maintainer license notice'
        $result.Script | Should -Match '(?m)^\[CmdletBinding\(\)\]\r?$'
        $result.Script | Should -Not -Match '(?im)^\s*function\s+'
        [IO.File]::WriteAllText((Join-Path $migrationRoot 'example.nuspec'), '<package><metadata><id>example</id><version>1.0.0</version><description>original</description></metadata></package>')
        (& $destination).Updated | Should -BeFalse
    }

    It 'reports hook attributes whose behavior cannot be safely inlined' {
        $text = $legacy.Replace('au_GetLatest {', 'au_GetLatest { [CmdletBinding(SupportsShouldProcess)] param()')
        [IO.File]::WriteAllText($source, $text)
        $result = ConvertTo-AUUpdateScript -Path $source -OutputPath $destination
        $result.Success | Should -BeFalse
        $result.Diagnostics -join ' ' | Should -Match 'attributes requiring manual migration'
        Test-Path $destination | Should -BeFalse
    }
}

Describe 'Batch updates and bundled plugins' {
    BeforeEach {
        $batchRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $packagePath = Join-Path $batchRoot 'batch-example'
        New-Item -Path $packagePath -ItemType Directory -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $packagePath 'batch-example.nuspec'), '<package><metadata><id>batch-example</id><version>1.0.0</version><description>original</description></metadata></package>')
        $source = @'
param([hashtable] $AUOptions = @{})
$context = New-AUContext -Path $PSScriptRoot -Options $AUOptions
Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} }
'@
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), $source)
    }

    It 'discovers packages with explicit roots and filters' {
        @(Get-AUPackages -Path $batchRoot -Name 'batch*').Count | Should -Be 1
        @(Get-AUPackages -Path $batchRoot -Name 'other*').Count | Should -Be 0
    }

    It 'runs scripts with defaults, leaves unrelated jobs alone and creates a report' {
        $unrelated = Start-Job { 'unrelated' }
        try {
            $report = Join-Path $TestDrive 'report.md'
            $options = [ordered] @{
                Threads             = 2
                NoCheckUrl          = $true
                NoCheckChocoVersion = $true
                NoHostOutput        = $true
                Report              = @{ Path = $report }
            }
            $info = Invoke-AUPackageBatch -Path $batchRoot -Options $options -PassThruInfo
            $info.result.all.Count | Should -Be 1
            $info.error_count.total | Should -Be 0
            $info.plugin_errors.Count | Should -Be 0
            Test-Path $report | Should -BeTrue
            (Get-Job -Id $unrelated.Id).Id | Should -Be $unrelated.Id
        }
        finally {
            $unrelated | Wait-Job | Remove-Job -Force
        }
    }

    It 'runs a converted data-based script in a batch job' {
        $source = Join-Path $packagePath 'legacy.ps1'
        $legacy = @'
function au_GetLatest { @{ Version = '1.0.0' } }
function au_SearchReplace { @{} }
update -NoCheckUrl -NoCheckChocoVersion
'@
        [IO.File]::WriteAllText($source, $legacy)
        $migration = ConvertTo-AUUpdateScript -Path $source -OutputPath (Join-Path $packagePath 'update.ps1') -Force
        $migration.Success | Should -BeTrue
        $info = Update-AUPackages -Path $batchRoot -NoPlugins -PassThruInfo
        $info.error_count.total | Should -Be 0
        $info.result.all.Count | Should -Be 1
    }

    It 'runs a data-based update script in a batch job' {
        [IO.File]::WriteAllText((Join-Path $packagePath 'installer.exe'), 'fixture installer')
        $source = @'
[CmdletBinding()]
param([Parameter()] [hashtable] $AUOptions = @{})
$releaseParameters = @{ Version = '1.0.0'; Url64 = (Join-Path $PSScriptRoot 'installer.exe'); NoHostOutput = $true }
$latest = Get-LatestVersion @releaseParameters
$updateParameters = @{ Path = $PSScriptRoot; Latest = $latest; Replacements = @{}; Options = $AUOptions }
Update-AUPackage @updateParameters
'@
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), $source)
        $info = Update-AUPackages -Path $batchRoot -Options @{ NoHostOutput = $true } -NoPlugins -PassThruInfo
        $info.error_count.total | Should -Be 0
        $info.result.all.Count | Should -Be 1
        $info.result.all[0].RemoteVersion | Should -Be '1.0.0'
    }

    It 'returns explicit errors for legacy scripts and job timeouts' {
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), 'throw ''legacy''')
        $info = Update-AUPackages -Path $batchRoot -PassThruInfo -NoPlugins -WarningAction SilentlyContinue
        $info.error_count.total | Should -Be 1
        $info.result.errors[0].Error | Should -Match 'Migrate'
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), 'param([hashtable] $AUOptions) Start-Sleep -Seconds 30')
        $info = Update-AUPackages -Path $batchRoot -Options @{ UpdateTimeout = 1 } -PassThruInfo -NoPlugins -WarningAction SilentlyContinue
        $info.result.errors[0].Error | Should -Match 'UpdateTimeout'
    }

    It 'streams progress and verbose output before the package job finishes' {
        $scriptText = @'
[CmdletBinding()]
param([Parameter()] [hashtable] $AUOptions = @{})
$context = New-AUContext -Path $PSScriptRoot -Options $AUOptions
Update-Package -Context $context -GetLatest {
    Write-Verbose 'Fetching release'
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'verbose.txt'), [string] $VerbosePreference)
    Start-Sleep -Seconds 2
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'finished.txt'), 'done')
    @{ Version = '1.0.0' }
} -SearchReplace { @{} }
'@
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), $scriptText)
        $messages = [Collections.Generic.List[object]]::new()
        $info = Update-AUPackages -Path $batchRoot -NoPlugins -PassThruInfo -Verbose 4>&1 6>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.InformationRecord] -or $_ -is [System.Management.Automation.VerboseRecord]) {
                $messages.Add([pscustomobject] @{ Record = $_; Finished = Test-Path (Join-Path $packagePath 'finished.txt') })
            }
            else {
                $_
            }
        }
        @($messages | Where-Object { $_.Record.MessageData -eq 'Checking latest version' -and -not $_.Finished }).Count | Should -Be 1
        [IO.File]::ReadAllText((Join-Path $packagePath 'verbose.txt')) | Should -Be 'Continue'
        $info.error_count.total | Should -Be 0
        $info.result.all.Count | Should -Be 1
    }

    It 'redacts nested secrets in RunInfo without changing caller data' {
        $info = & (Get-Module Chocolatey-AU) {
            Get-AURunInfo -Result @() -StartTime (Get-Date) -Options @{ Nested = @{ ApiToken = 'sensitive'; Other = @{ Password = 'sensitive'; Value = 'keep' } } }
        }
        $path = Join-Path $TestDrive 'info.xml'
        Invoke-AUPlugin -Name RunInfo -Info $info -Parameters @{ Path = $path } | Out-Null
        [IO.File]::ReadAllText($path) | Should -Not -Match 'sensitive'
        $info.options.Nested.ApiToken | Should -Be 'sensitive'
        [IO.File]::ReadAllText($path) | Should -Match 'keep'
    }

    It 'rejects unknown plugins and path traversal' {
        { Invoke-AUPlugin -Name Missing -Info ([pscustomobject] @{}) } | Should -Throw '*Plugin not found*'
        { Invoke-AUPlugin -Name '..\Report' -Info ([pscustomobject] @{}) } | Should -Throw
    }

    It 'previews batches without starting jobs or running scripts' {
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), 'throw ''must not run''')
        $result = Invoke-AUPackageBatch -Path $batchRoot -Options @{ WhatIf = $true }
        $result | Should -BeNullOrEmpty
    }

    It 'retries matching errors and runs quiet lifecycle callbacks in the package directory' {
        $scriptText = @'
param([hashtable] $AUOptions = @{})
$marker = Join-Path $PSScriptRoot 'attempt.txt'
if (-not (Test-Path -LiteralPath $marker)) {
    [IO.File]::WriteAllText($marker, 'first attempt')
    throw 'transient failure'
}
$context = New-AUContext -Path $PSScriptRoot -Options $AUOptions
Update-Package -Context $context -GetLatest { @{ Version = '1.0.0' } } -SearchReplace { @{} }
'@
        [IO.File]::WriteAllText((Join-Path $packagePath 'update.ps1'), $scriptText)
        $options = @{
            NoCheckUrl          = $true
            NoCheckChocoVersion = $true
            NoHostOutput        = $true
            RepeatOn            = @('transient failure')
            RepeatCount         = 1
            BeforeEach          = { [IO.File]::WriteAllText((Join-Path (Get-Location).Path 'before.txt'), 'before') }
            AfterEach           = { [IO.File]::WriteAllText((Join-Path (Get-Location).Path 'after.txt'), 'after') }
            Script              = { }
        }
        $info = Update-AUPackages -Path $batchRoot -Options $options -PassThruInfo -NoPlugins -WarningAction SilentlyContinue
        $info.error_count.total | Should -Be 0
        Test-Path -LiteralPath (Join-Path $packagePath 'attempt.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packagePath 'before.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $packagePath 'after.txt') | Should -BeTrue
    }
}

Describe 'Publishing plugin contracts without network side effects' {
    InModuleScope Chocolatey-AU {
        BeforeEach {
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -Path $root -ItemType Directory | Out-Null
            $package = [pscustomobject] @{
                Name          = 'example'
                Path          = $root
                Updated       = $true
                Pushed        = $true
                NuspecVersion = '1.0'
                RemoteVersion = '2.0'
                Error         = ''
                Ignored       = $false
                IgnoreMessage = ''
                Result        = @('updated')
                Streams       = [ordered] @{}
            }
            $info = Get-AURunInfo -Result @($package) -StartTime (Get-Date) -Options @{}
            $file = Join-Path $root 'report.md'
            [IO.File]::WriteAllText($file, 'a "quoted" report')
            Mock Invoke-AUJsonRequest { [pscustomobject] @{ html_url = 'https://example.test/result'; number = 42 } }
            Mock Invoke-RestMethod { 'sent' }
            Mock Invoke-AUNative {
                if ($ArgumentList[0] -eq 'branch') {
                    'master'
                }
                elseif ($ArgumentList[0] -eq 'config') {
                    'https://github.com/example/packages.git'
                }
                elseif ($ArgumentList[0] -eq 'log') {
                    'AU: update example'
                }
            }
        }

        It 'sends correctly shaped gist files and bearer authentication' {
            Invoke-AUPlugin -Name Gist -Info $info -Parameters @{ Path = @($file); ApiKey = 'test-token' } |
                Should -Be 'https://example.test/result'
            Should -Invoke Invoke-AUJsonRequest -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Post' -and $Headers.Authorization -eq 'Bearer test-token' -and
                $Body.files['report.md'].content -eq 'a "quoted" report'
            }
        }

        It 'sends one correctly structured snippet and rejects multiple files' {
            Invoke-AUPlugin -Name Snippet -Info $info -Parameters @{ Path = @($file); Id = '123'; ApiToken = 'test-token' } | Out-Null
            Should -Invoke Invoke-AUJsonRequest -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Put' -and $Body.files[0].action -eq 'update' -and
                $Body.files[0].content -eq 'a "quoted" report' -and $Headers['PRIVATE-TOKEN'] -eq 'test-token'
            }
            $extra = Join-Path $root 'extra.md'
            [IO.File]::WriteAllText($extra, 'extra')
            { Invoke-AUPlugin -Name Snippet -Info $info -Parameters @{ Path = @($file, $extra); Id = '123'; ApiToken = 'test-token' } } |
                Should -Throw '*exactly one*'
        }

        It 'uses form encoding for gitter messages and includes failure level' {
            $info.error_count.total = 1
            Invoke-AUPlugin -Name Gitter -Info $info -Parameters @{ WebHookUrl = 'https://example.test/hook' } | Out-Null
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Body -is [hashtable] -and $Body.level -eq 'error' -and $Body.message -match '1 failed'
            }
        }

        It 'creates pull requests, assignees and reviewer requests' {
            Invoke-AUPlugin -Name PullRequest -Info $info -Parameters @{
                Branch = 'updates'; ApiKey = 'test-token'; Assignees = @('maintainer'); Reviewers = @('reviewer')
            } | Should -Be 'https://example.test/result'
            Should -Invoke Invoke-AUJsonRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://api.github.com/repos/example/packages/pulls' -and $Body.head -eq 'updates' }
            Should -Invoke Invoke-AUJsonRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/issues/42/assignees' }
            Should -Invoke Invoke-AUJsonRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/pulls/42/requested_reviewers' }
        }

        It 'uploads release assets without swallowing API failures' {
            [IO.File]::WriteAllText((Join-Path $root 'example.2.0.nupkg'), 'archive')
            Mock Invoke-AUJsonRequest { [pscustomobject] @{ assets = @(); upload_url = 'https://example.test/upload{?name}'; html_url = 'https://example.test/release' } }
            Invoke-AUPlugin -Name GitReleases -Info $info -Parameters @{ ApiToken = 'test-token' } | Should -Be 'https://example.test/release'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://example.test/upload?name=example.2.0.nupkg' -and $ContentType -eq 'application/zip' }
            Mock Invoke-AUJsonRequest { throw 'authentication failed' }
            { Invoke-AUPlugin -Name GitReleases -Info $info -Parameters @{ ApiToken = 'test-token' } } | Should -Throw '*authentication failed*'
        }

        It 'shares safe Git publishing between Git and GitLab without resetting branches' {
            Invoke-AUPlugin -Name Git -Info $info | Out-Null
            Invoke-AUPlugin -Name GitLab -Info $info -Parameters @{ PushURL = 'https://example.test/packages.git' } | Out-Null
            Should -Invoke Invoke-AUNative -Times 2 -Exactly -ParameterFilter { $ArgumentList[0] -eq 'pull' -and $ArgumentList[1] -eq '--ff-only' }
            Should -Invoke Invoke-AUNative -Times 2 -Exactly -ParameterFilter { $ArgumentList[0] -eq 'push' }
            Should -Invoke Invoke-AUNative -Times 0 -Exactly -ParameterFilter { $ArgumentList -contains 'checkout' -or $ArgumentList -contains '--global' -or $ArgumentList -contains 'set-url' }
        }

        It 'writes date-grouped history and text reports' {
            Mock Invoke-AUNative { '2026-01-01' + [char] 31 + 'abcdef1' + [char] 31 + 'AU: example updated' }
            $history = Join-Path $root 'history.md'
            Invoke-AUPlugin -Name History -Info $info -Parameters @{ Path = $history; Github_UserRepo = 'example/packages' } | Out-Null
            [IO.File]::ReadAllText($history) | Should -Match 'https://github.com/example/packages/commit/abcdef1'
            $report = Join-Path $root 'report.txt'
            Invoke-AUPlugin -Name Report -Info $info -Parameters @{ Type = 'text'; Path = $report; Params = @{ Title = 'Test report' } } | Out-Null
            [IO.File]::ReadAllText($report) | Should -Match 'Test report'
        }

        It 'does not send mail when there are no errors' {
            $output = Invoke-AUPlugin -Name Mail -Info $info -Parameters @{
                To = 'recipient@example.test'; From = 'sender@example.test'; Server = 'invalid.example.test'
            }
            $output | Should -BeNullOrEmpty
        }

        It 'reads package identity from the archive when testing installation' {
            Add-Type -AssemblyName System.IO.Compression
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $archivePath = Join-Path $root 'unexpected-filename.nupkg'
            $archive = [IO.Compression.ZipFile]::Open($archivePath, [IO.Compression.ZipArchiveMode]::Create)
            try {
                $entry = $archive.CreateEntry('example.nuspec')
                $writer = [IO.StreamWriter]::new($entry.Open())
                try {
                    $writer.Write('<package><metadata><id>actual-package</id><version>3.0</version></metadata></package>')
                }
                finally {
                    $writer.Dispose()
                }
            }
            finally {
                $archive.Dispose()
            }
            Test-Package -Nu $archivePath -Install -Uninstall -Confirm:$false | Out-Null
            Should -Invoke Invoke-AUNative -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq 'install' -and $ArgumentList[1] -eq 'actual-package' -and $ArgumentList[3] -eq '3.0' }
            Should -Invoke Invoke-AUNative -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq 'uninstall' -and $ArgumentList[1] -eq 'actual-package' }
        }
    }
}
