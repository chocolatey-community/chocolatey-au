BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1')
    . (Join-Path $PSScriptRoot 'Legacy.Fixtures.ps1')
}

Describe 'Legacy Update-Package using streams scenarios' -Tag LegacyParity {
    BeforeEach {
        $fixture = New-LegacyFixture -Root $TestDrive -Streams
        $update = $fixture.Parameters
        Mock -ModuleName Chocolatey-AU Invoke-AUNative { 'packed fixture' }
    }

    Context 'Updating' {
        It 'can set description from README.md' {
            [IO.File]::WriteAllLines((Join-Path $fixture.Path 'README.md'), @('', '', 'dummy readme & test'))
            $result = Update-Package @update
            $result.Updated | Should -BeTrue
            (Get-LegacyNuspec $fixture).package.metadata.description | Should -Be 'dummy readme & test'
        }

        It 'can set stream-specific descriptions from README.md' {
            $fixture.Data.Streams['1.4'].Version = '1.4.0'
            $update.BeforeUpdate = {
                param($Context, $Package)
                $Package.NuspecVersion | Should -Be $Context.Latest.NuspecVersion
                [IO.File]::WriteAllLines((Join-Path $Context.Path 'README.md'), @('', '', ('version: ' + $Package.RemoteVersion)))
            }
            $update.AfterUpdate = {
                param($Context, $Package)
                $Package.NuspecXml.package.metadata.description | Should -Be ('version: ' + $Package.RemoteVersion)
                $Context.Latest['Checked' + $Context.Latest.Stream] = $true
            }
            $result = Update-Package @update
            $result.Updated | Should -BeTrue
            (Get-LegacyNuspec $fixture).package.metadata.description | Should -Be 'version: 1.4.0'
            $result.Latest.'Checked1.4' | Should -BeTrue
        }

        It 'does not set description from README.md with NoReadme parameter' {
            [IO.File]::WriteAllLines((Join-Path $fixture.Path 'README.md'), @('', '', 'replacement'))
            Update-Package @update -NoReadme | Out-Null
            (Get-LegacyNuspec $fixture).package.metadata.description | Should -Be 'This is a test package with streams for Pester'
        }

        It 'previews without modifying nuspec or stream JSON using WhatIf' {
            $nuspec = (Get-LegacyNuspec $fixture).OuterXml
            $streams = [IO.File]::ReadAllText((Join-Path $fixture.Path ($fixture.Name + '.json')))
            $update.GetLatest = { throw 'preview must not run hooks' }
            $result = Update-Package @update -WhatIf -Force -Version '1.0'
            $result.Updated | Should -BeFalse
            (Get-LegacyNuspec $fixture).OuterXml | Should -BeExactly $nuspec
            [IO.File]::ReadAllText((Join-Path $fixture.Path ($fixture.Name + '.json'))) | Should -BeExactly $streams
        }

        It 'can override the version of the <Selection> stream' -ForEach @(
            @{ Selection = 'latest' }
            @{ Selection = 'specific' }
        ) {
            $fixture.Data.Streams['1.2'].Version = '1.2.3'
            if ($Selection -eq 'specific') {
                $update.IncludeStream = @('1.2')
            }
            $result = Update-Package @update -Force -Version '1.0'
            $result.Updated | Should -BeTrue
            $result.RemoteVersion | Should -Be '1.0'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.0'
            $saved = Get-LegacyStreams $fixture
            $saved.'1.3' | Should -Be '1.3.1'
            if ($Selection -eq 'latest') {
                $saved.'1.4' | Should -Be '1.0'
                $saved.'1.2' | Should -Be '1.2.3'
            }
            else {
                $saved.'1.2' | Should -Be '1.0'
                $saved.'1.4' | Should -Be '1.4-beta1'
            }
        }

        It 'automatically <Mode> stream checksums' -ForEach @(
            @{ Mode = 'verifies' }
            @{ Mode = 'calculates' }
        ) {
            $installer = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.exe')
            [IO.File]::WriteAllText($installer, 'fixture installer')
            $hash = (Get-FileHash -LiteralPath $installer).Hash.ToLowerInvariant()
            $fixture.Data.Streams['1.2'].URL32 = $installer
            if ($Mode -eq 'verifies') {
                $fixture.Data.Streams['1.2'].Checksum32 = $hash
            }
            $result = Update-Package @update -IncludeStream '1.2' -ChecksumFor 32
            $result.Latest.Checksum32 | Should -Be $hash
            $result.Latest.ChecksumType32 | Should -Be 'sha256'
            $result.Latest.ContainsKey('Checksum64') | Should -BeFalse
            $result.Latest.ContainsKey('ChecksumType64') | Should -BeFalse
        }

        It 'updates package when the remote version is higher' {
            $result = Update-Package @update
            $result.Updated | Should -BeTrue
            $result.NuspecVersion | Should -Be '1.2.3'
            $result.RemoteVersion | Should -Be '1.2.4'
            $result.Streams['1.2'].NuspecVersion | Should -Be '1.2.3'
            $result.Streams['1.2'].RemoteVersion | Should -Be '1.2.4'
            $result.Streams['1.3'].NuspecVersion | Should -Be '1.3.1'
            $result.Streams['1.3'].RemoteVersion | Should -Be '1.3.1'
            $result.Streams['1.4'].NuspecVersion | Should -Be '1.4-beta1'
            $result.Streams['1.4'].RemoteVersion | Should -Be '1.4-beta1'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.2.4'
            (Get-LegacyStreams $fixture).'1.2' | Should -Be '1.2.4'
        }

        It 'updates package when multiple remote versions are higher' {
            $fixture.Data.Streams['1.3'].Version = '1.3.2'
            $result = Update-Package @update
            $result.NuspecVersion | Should -Be '1.3.1'
            $result.RemoteVersion | Should -Be '1.3.2'
            $result.Streams['1.2'].Updated | Should -BeTrue
            $result.Streams['1.3'].Updated | Should -BeTrue
            $result.Streams['1.4'].Updated | Should -BeFalse
            $saved = Get-LegacyStreams $fixture
            $saved.'1.2' | Should -Be '1.2.4'
            $saved.'1.3' | Should -Be '1.3.2'
            $saved.'1.4' | Should -Be '1.4-beta1'
        }

        It 'does not update the package when no remote version is higher' {
            $fixture.Data.Streams['1.2'].Version = '1.2.3'
            $result = Update-Package @update
            $result.Updated | Should -BeFalse
            $result.Streams['1.2'].RemoteVersion | Should -Be '1.2.3'
            $result.Streams['1.3'].RemoteVersion | Should -Be '1.3.1'
            $result.Streams['1.4'].RemoteVersion | Should -Be '1.4-beta1'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.2.3'
            $saved = Get-LegacyStreams $fixture
            $saved.'1.2' | Should -Be '1.2.3'
            $saved.'1.3' | Should -Be '1.3.1'
            $saved.'1.4' | Should -Be '1.4-beta1'
            Should -Invoke -ModuleName Chocolatey-AU Invoke-AUNative -Times 0
        }

        It 'throws when forcing an update with more than one selected stream' {
            { Update-Package @update -Force -IncludeStream '1.2', '1.4' } | Should -Throw '*single stream*'
        }

        It 'updates a selected stream when forced using Chocolatey fix notation' {
            $fixture.Data.Streams['1.2'].Version = '1.2.3'
            $result = Update-Package @update -Force -IncludeStream '1.2'
            $expected = '1.2.3.' + (Get-Date -Format yyyyMMdd)
            $result.Updated | Should -BeTrue
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be $expected
            $saved = Get-LegacyStreams $fixture
            $saved.'1.2' | Should -Be $expected
            $saved.'1.3' | Should -Be '1.3.1'
            $saved.'1.4' | Should -Be '1.4-beta1'
        }

        It 'does not use Chocolatey fix notation if a selected remote version is higher' {
            $result = Update-Package @update -Force -IncludeStream '1.2'
            $result.RemoteVersion | Should -Be '1.2.4'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.2.4'
        }

        It 'searches and replaces given file lines using the updating stream version' {
            $update.SearchReplace = {
                param($Context, $Package)
                @{
                    'test_package_with_streams.nuspec' = @{
                        '(<releaseNotes>)(.*)(</releaseNotes>)' = '$1test_package_with_streams.' + $Context.Latest.Version + '$3'
                    }
                }
            }
            Update-Package @update | Out-Null
            $metadata = (Get-LegacyNuspec $fixture).package.metadata
            $metadata.releaseNotes | Should -Be 'test_package_with_streams.1.2.4'
            $metadata.id | Should -Be 'test_package_with_streams'
            $metadata.version | Should -Be '1.2.4'
        }
    }

    Context 'JSON file' {
        It 'loads a JSON file from the package directory' {
            $result = Update-Package @update
            $result.Streams.Count | Should -Be 3
            $result.Streams['1.2'].NuspecVersion | Should -Be '1.2.3'
            $result.Streams['1.3'].NuspecVersion | Should -Be '1.3.1'
            $result.Streams['1.4'].NuspecVersion | Should -Be '1.4-beta1'
        }

        It 'uses version 0.0 if no JSON file is present' {
            Remove-Item -LiteralPath (Join-Path $fixture.Path ($fixture.Name + '.json'))
            $result = Update-Package @update
            foreach ($stream in $result.Streams.Values) {
                $stream.NuspecVersion | Should -Be '0.0'
                $stream.Updated | Should -BeTrue
            }
        }

        It 'uses version 0.0 on invalid JSON stream versions and emits a warning' {
            Set-LegacyStoredVersion -Fixture $fixture -Version '{{PackageVersion}}' -Stream '1.2'
            $warnings = @()
            $result = Update-Package @update -IncludeStream '1.2' -WarningVariable warnings -WarningAction SilentlyContinue
            $result.Latest.NuspecVersion | Should -Be '0.0'
            $result.Updated | Should -BeTrue
            $warnings -join ' ' | Should -Match 'Invalid.*version'
        }

        It 'uses version 0.0 when a new stream is available' {
            $fixture.Data.Streams['1.5'] = @{ Version = '1.5.0' }
            $result = Update-Package @update -IncludeStream '1.5'
            $result.Latest.NuspecVersion | Should -Be '0.0'
            $result.Streams['1.5'].Updated | Should -BeTrue
            (Get-LegacyStreams $fixture).'1.5' | Should -Be '1.5.0'
        }

        It 'does not update a stream ignored in the JSON file' {
            Set-LegacyStoredVersion -Fixture $fixture -Version 'ignore' -Stream '1.2'
            $result = Update-Package @update
            $result.Updated | Should -BeFalse
            $result.Streams.Contains('1.2') | Should -BeFalse
            (Get-LegacyStreams $fixture).'1.2' | Should -Be 'ignore'
        }
    }

    Context 'GetLatest callback' {
        It 'rejects <Kind> stream data' -ForEach @(
            @{ Kind = 'an array'; Value = @(1) }
            @{ Kind = 'an empty array'; Value = @() }
            @{ Kind = 'an empty dictionary'; Value = @{} }
        ) {
            $fixture.Data.Streams = $Value
            { Update-Package @update } | Should -Throw '*non-empty dictionary*'
        }

        It 'supports returning ignore using an explicit package result' {
            $fixture.Data = 'ignore'
            (Update-Package @update).Ignored | Should -BeTrue
        }

        It 'supports returning ignore on specific streams' {
            $fixture.Data.Streams['1.4'].Version = '1.4.0'
            $fixture.Data.Streams['1.3'] = 'ignore'
            $result = Update-Package @update
            $result.Streams.Count | Should -Be 2
            $result.Streams.Keys | Should -Contain '1.4'
            $result.Streams.Keys | Should -Not -Contain '1.3'
            $result.Streams.Keys | Should -Contain '1.2'
            (Get-LegacyStreams $fixture).'1.3' | Should -Be '1.3.1'
        }

        It 'supports properties defined outside streams' {
            $fixture.Data.Streams['1.4'].Version = '1.4.0'
            $update.BeforeUpdate = {
                param($Context, $Package)
                $Context.Latest.Fake | Should -Be 1
            }
            Update-Package @update | Out-Null
        }

        It 'supports alphabetical streams and processes unordered keys in ascending order' {
            $fixture.Data.Streams = @{
                dev    = @{ Version = '1.4.0' }
                beta   = @{ Version = '1.3.1' }
                stable = @{ Version = '1.2.4' }
            }
            $result = Update-Package @update
            $result.Updated | Should -BeTrue
            (@($result.Streams.Keys) -join ',') | Should -Be 'beta,dev,stable'
            $saved = Get-LegacyStreams $fixture
            $saved.stable | Should -Be '1.2.4'
            $saved.beta | Should -Be '1.3.1'
            $saved.dev | Should -Be '1.4.0'
        }
    }

    Context 'Before and after update' {
        It 'calls <Hook> when a selected stream updates' -ForEach @(
            @{ Hook = 'BeforeUpdate' }
            @{ Hook = 'AfterUpdate' }
        ) {
            $update[$Hook] = { param($Context, $Package) $Context.Latest.test = 1 }
            (Update-Package @update -IncludeStream '1.2').Latest.test | Should -Be 1
        }

        It 'does not call update hooks when a selected stream has no update' {
            $fixture.Data.Streams['1.2'].Version = '1.2.3'
            $update.BeforeUpdate = { throw 'must not run before' }
            $update.AfterUpdate = { throw 'must not run after' }
            (Update-Package @update -IncludeStream '1.2').Updated | Should -BeFalse
        }

        It 'normalizes version types consistently in both before and after callbacks' {
            $fixture.Data.Streams = @{
                '1.4' = @{ Version = Get-Version '1.4-beta1' }
                '1.3' = @{ Version = [version] '1.3.2' }
                '1.2' = @{ Version = '1.2.4' }
            }
            $check = {
                param($Context, $Package)
                $Context.Latest.Version | Should -BeOfType ([string])
                $Context.Latest.Version | Should -Be $Package.RemoteVersion
            }
            $update.BeforeUpdate = $check
            $update.AfterUpdate = $check
            $result = Update-Package @update
            $result.Streams['1.2'].Updated | Should -BeTrue
            $result.Streams['1.3'].Updated | Should -BeTrue
        }
    }
}
