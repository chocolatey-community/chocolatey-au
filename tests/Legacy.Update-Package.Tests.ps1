BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1') -Force
    . (Join-Path $PSScriptRoot 'Legacy.Fixtures.ps1')
}

Describe 'Legacy Update-Package scenarios' -Tag LegacyParity {
    BeforeEach {
        $fixture = New-LegacyFixture -Root $TestDrive
        $update = $fixture.Parameters
        Mock -ModuleName Chocolatey-AU Invoke-AUNative { 'packed fixture' }
    }

    Context 'Updating' {
        It 'can set description from README.md' {
            [IO.File]::WriteAllLines((Join-Path $fixture.Path 'README.md'), @('', '', 'dummy readme & test'))
            $result = Update-Package @update
            $result.Updated | Should -BeTrue
            (Get-LegacyNuspec $fixture).package.metadata.description | Should -BeExactly 'dummy readme & test'
        }

        It 'does not set description from README.md with NoReadme parameter' {
            [IO.File]::WriteAllLines((Join-Path $fixture.Path 'README.md'), @('', '', 'replacement'))
            Update-Package @update -NoReadme | Out-Null
            (Get-LegacyNuspec $fixture).package.metadata.description | Should -Be 'This is a test package for Pester'
        }

        It 'previews without changes using WhatIf instead of packing then restoring' {
            $path = Join-Path $fixture.Path ($fixture.Name + '.nuspec')
            $original = [IO.File]::ReadAllBytes($path)
            $update.GetLatest = { throw 'preview must not run hooks' }
            $result = Update-Package @update -Force -Version '1.0' -WhatIf
            $result.Updated | Should -BeFalse
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -Be ([Convert]::ToBase64String($original))
            Should -Invoke -ModuleName Chocolatey-AU Invoke-AUNative -Times 0
        }

        It 'can let the user override the forced version' {
            $fixture.Data.Version = '1.2.3'
            $result = Update-Package @update -Force -Version '1.0'
            $result.Updated | Should -BeTrue
            $result.RemoteVersion | Should -Be '1.0'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.0'
        }

        It 'automatically <Mode> the installer checksum' -ForEach @(
            @{ Mode = 'verifies' }
            @{ Mode = 'calculates' }
        ) {
            $installer = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.exe')
            [IO.File]::WriteAllText($installer, 'fixture installer')
            $hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
            $fixture.Data.URL32 = $installer
            if ($Mode -eq 'verifies') {
                $fixture.Data.Checksum32 = $hash
            }
            $result = Update-Package @update -ChecksumFor 32
            $result.Latest.Checksum32 | Should -Be $hash
            $result.Latest.ChecksumType32 | Should -Be 'sha256'
            $result.Latest.ContainsKey('Checksum64') | Should -BeFalse
            $result.Latest.ContainsKey('ChecksumType64') | Should -BeFalse
        }

        It 'updates package when the remote version is higher' {
            $result = Update-Package @update
            $result.Updated | Should -BeTrue
            $result.RemoteVersion | Should -Be '1.3'
            $result.NuspecVersion | Should -Be '1.2.3'
            $result.Result[-1] | Should -Be 'Package updated'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.3'
        }

        It 'does not update the package when the remote version is not higher' {
            $fixture.Data.Version = '1.2.3'
            $result = Update-Package @update
            $result.Updated | Should -BeFalse
            $result.RemoteVersion | Should -Be '1.2.3'
            $result.Result[-1] | Should -Be 'No new version found'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.2.3'
        }

        It 'updates the package when forced using Chocolatey fix notation' {
            $fixture.Data.Version = '1.2.3'
            $result = Update-Package @update -Force
            $expected = '1.2.3.' + (Get-Date -Format yyyyMMdd)
            $result.Updated | Should -BeTrue
            $result.RemoteVersion | Should -Be $expected
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be $expected
        }

        It 'does not use Chocolatey fix notation if the remote version is higher' {
            (Update-Package @update -Force).RemoteVersion | Should -Be '1.3'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.3'
        }

        It 'searches and replaces given file lines when updating and sets package identity' {
            $fixture.Data.PackageName = 'test'
            $update.SearchReplace = {
                param($Context, $Package)
                @{ 'test_package.nuspec' = @{ '(<releaseNotes>)(.*)(</releaseNotes>)' = '$1test$3' } }
            }
            $result = Update-Package @update
            $metadata = (Get-LegacyNuspec $fixture).package.metadata
            $metadata.releaseNotes | Should -Be 'test'
            $metadata.id | Should -Be 'test'
            $metadata.version | Should -Be '1.3'
            $result.Name | Should -Be 'test'
        }
    }

    Context 'Checks and parameter defaults' {
        It 'verifies semantic version <Remote>' -ForEach @(
            @{ Remote = '1.0.1-alpha'; Updated = $false }
            @{ Remote = '1.2.3-alpha'; Updated = $false }
            @{ Remote = '1.3-alpha'; Updated = $true }
        ) {
            $fixture.Data.Version = $Remote
            (Update-Package @update).Updated | Should -Be $Updated
        }

        It 'rejects invalid remote version <Remote>' -ForEach @(
            @{ Remote = '1.3-alpha.1' }
            @{ Remote = '1.3a' }
        ) {
            $fixture.Data.Version = $Remote
            { Update-Package @update } | Should -Throw '*Invalid version*'
        }

        It 'throws if the latest URL syntax is invalid' {
            $fixture.Data.URL32 = 'test'
            { Update-Package @update -NoCheckUrl:$false } | Should -Throw '*URL syntax is invalid*'
        }

        It 'throws if the latest URL returns text/html' {
            $fixture.Data.URL32 = 'https://example.test/installer.exe'
            Mock -ModuleName Chocolatey-AU Invoke-WebRequest { @{ Headers = @{ 'Content-Type' = 'text/html' } } }
            { Update-Package @update -NoCheckUrl:$false } | Should -Throw '*Bad content type*'
            Should -Invoke -ModuleName Chocolatey-AU Invoke-WebRequest -Times 1 -Exactly
        }

        It 'quits if the updated version already exists in the Chocolatey community feed' {
            Mock -ModuleName Chocolatey-AU Test-AUGalleryVersion { $true }
            $result = Update-Package @update -NoCheckChocoVersion:$false
            $result.Updated | Should -BeFalse
            $result.Result -join ' ' | Should -Match 'already exists'
            Should -Invoke -ModuleName Chocolatey-AU Invoke-AUNative -Times 0
        }

        It 'throws if a search pattern is not found' {
            $update.SearchReplace = { @{ 'test_package.nuspec' = @{ 'missing-pattern' = 'test' } } }
            { Update-Package @update } | Should -Throw '*Search pattern not found*'
            (Get-LegacyNuspec $fixture).package.metadata.version | Should -Be '1.2.3'
        }

        It 'sets Force from context defaults if it is not bound' {
            $fixture.Data.Version = '1.2.3'
            $update.Context.Options.Force = $true
            (Update-Package @update).Updated | Should -BeTrue
        }

        It 'does not set Force from context defaults when explicitly bound' {
            $fixture.Data.Version = '1.2.3'
            $update.Context.Options.Force = $true
            (Update-Package @update -Force:$false).Updated | Should -BeFalse
        }

        It 'uses the default timeout for URL requests unless explicitly overridden' {
            $fixture.Data.URL32 = 'https://example.test/installer.exe'
            $update.Context.Options.Timeout = 50
            Mock -ModuleName Chocolatey-AU Test-AUDownloadUrl { }
            Update-Package @update -NoCheckUrl:$false | Out-Null
            Should -Invoke -ModuleName Chocolatey-AU Test-AUDownloadUrl -Times 1 -Exactly -ParameterFilter { $Timeout -eq 50 }
            Update-Package @update -NoCheckUrl:$false -Timeout 25 | Out-Null
            Should -Invoke -ModuleName Chocolatey-AU Test-AUDownloadUrl -Times 1 -Exactly -ParameterFilter { $Timeout -eq 25 }
        }
    }

    Context 'Nuspec file' {
        It 'loads a nuspec file from the package directory' {
            $result = Update-Package @update
            $result.Latest.NuspecVersion | Should -Be '1.2.3'
            $result.NuspecPath | Should -Be (Join-Path $fixture.Path 'test_package.nuspec')
        }

        It 'throws if it cannot find a nuspec file' {
            Remove-Item -LiteralPath (Join-Path $fixture.Path 'test_package.nuspec')
            { Update-Package @update } | Should -Throw '*exactly one nuspec*'
        }

        It 'uses version 0.0 on invalid nuspec versions and emits a warning' {
            Set-LegacyStoredVersion -Fixture $fixture -Version '{{PackageVersion}}'
            $warnings = @()
            $result = Update-Package @update -WarningVariable warnings -WarningAction SilentlyContinue
            $result.Latest.NuspecVersion | Should -Be '0.0'
            $warnings -join ' ' | Should -Match 'Invalid.*version'
            $result.Updated | Should -BeTrue
        }
    }

    Context 'GetLatest callback' {
        It 'rejects missing GetLatest without prompting for an obsolete hook' {
            (Get-Command Update-Package).Parameters.GetLatest.Attributes.Mandatory | Should -Contain $true
            $update.GetLatest = $null
            { Update-Package @update } | Should -Throw
        }

        It 'throws if GetLatest returns <Kind>' -ForEach @(
            @{ Kind = 'an integer'; Callback = { 1 } }
            @{ Kind = 'nothing'; Callback = { } }
        ) {
            $update.GetLatest = $Callback
            { Update-Package @update } | Should -Throw '*exactly one hashtable*'
        }

        It 'rethrows if GetLatest throws and restores the working directory' {
            $original = (Get-Location).Path
            $update.GetLatest = { throw 'test exception' }
            { Update-Package @update } | Should -Throw '*test exception*'
            (Get-Location).Path | Should -Be $original
        }

        It 'initializes Latest with PackageName before entering GetLatest' {
            $update.GetLatest = {
                param($Context, $Package)
                $Context.Latest.Count | Should -Be 1
                $Context.Latest.PackageName | Should -Be 'test_package'
                @{ Version = '1.2' }
            }
            Update-Package @update | Out-Null
        }

        It 'supports returning ignore using an explicit package result' {
            $fixture.Data = 'ignore'
            $result = Update-Package @update
            $result.Ignored | Should -BeTrue
            $result.IgnoreMessage | Should -Be 'GetLatest returned ignore'
            Should -Invoke -ModuleName Chocolatey-AU Invoke-AUNative -Times 0
        }

        It 'supports returning custom values' {
            $fixture.Data.NewValue = 1
            (Update-Package @update).Latest.NewValue | Should -Be 1
        }

        It 'supports adding values to context Latest with dictionary <Style>' -ForEach @(
            @{ Style = 'merge' }
            @{ Style = 'property' }
        ) {
            $update.Context.Latest.Style = $Style
            $update.GetLatest = {
                param($Context, $Package)
                if ($Context.Latest.Style -eq 'merge') {
                    $Context.Latest += @{ NewValue = 1 }
                }
                else {
                    $Context.Latest.NewValue = 1
                }
                @{ Version = '1.2' }
            }
            (Update-Package @update).Latest.NewValue | Should -Be 1
        }

        It 'supports <Kind> Version input with Force=<Forced> and normalizes callback values to strings' -ForEach @(
            @{ Kind = 'string'; Value = '1.2'; Forced = $false }
            @{ Kind = 'Get-Version result'; Value = '1.2'; Forced = $false }
            @{ Kind = 'System.Version'; Value = [version] '1.2'; Forced = $false }
            @{ Kind = 'regex group'; Value = [regex]::Match('1.2', '^(.+)$').Groups[1]; Forced = $false }
            @{ Kind = 'string'; Value = '1.2'; Forced = $true }
            @{ Kind = 'Get-Version result'; Value = '1.2'; Forced = $true }
            @{ Kind = 'System.Version'; Value = [version] '1.2'; Forced = $true }
            @{ Kind = 'regex group'; Value = [regex]::Match('1.2', '^(.+)$').Groups[1]; Forced = $true }
        ) {
            if ($Kind -eq 'Get-Version result') {
                $Value = Get-Version $Value
            }
            $fixture.Data.Version = $Value
            $update.BeforeUpdate = {
                param($Context, $Package)
                $Context.Latest.Version | Should -BeOfType ([string])
                $Context.Latest.Version | Should -Be $Package.RemoteVersion
            }
            $result = Update-Package @update -Force:$Forced
            $result.Latest.Version | Should -BeOfType ([string])
        }
    }

    Context 'Before and after update' {
        It 'calls <Hook> when updated' -ForEach @(
            @{ Hook = 'BeforeUpdate' }
            @{ Hook = 'AfterUpdate' }
        ) {
            $update[$Hook] = { param($Context, $Package) $Context.Latest.test = 1 }
            (Update-Package @update).Latest.test | Should -Be 1
        }

        It 'does not call update hooks when no package update is needed' {
            $fixture.Data.Version = '1.2.3'
            $update.BeforeUpdate = { throw 'must not run before' }
            $update.AfterUpdate = { throw 'must not run after' }
            (Update-Package @update).Updated | Should -BeFalse
        }
    }
}
