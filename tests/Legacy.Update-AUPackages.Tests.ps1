BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1')
    . (Join-Path $PSScriptRoot 'Legacy.Fixtures.ps1')
}

Describe 'Legacy Update-AUPackages <Kind> scenarios' -Tag LegacyParity -ForEach @(
    @{ Kind = 'single-version'; WithStreams = $false; PackageCount = 3; StreamCount = 1 }
    @{ Kind = 'using streams'; WithStreams = $true; PackageCount = 2; StreamCount = 3 }
) {
    BeforeEach {
        $batch = New-LegacyBatchFixture -Root $TestDrive -Streams:$WithStreams
        $options = $batch.Options
    }

    It 'ignores the package whose GetLatest returns ignore' {
        $first = $batch.Fixtures[0]
        $first.Data = 'ignore'
        Write-LegacyBatchScript -Batch $batch -Fixture $first
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo
        @($info.result.all).Count | Should -Be $PackageCount
        $info.error_count.total | Should -Be 0
        $info.ignored | Should -Be 1
        $info.result.all[0].Ignored | Should -BeTrue
        $info.result.all[0].IgnoreMessage | Should -Be 'GetLatest returned ignore'
    }

    It 'repeats and then ignores on a specific error, retaining the attempt count' {
        $first = $batch.Fixtures[0]
        Write-LegacyBatchScript -Batch $batch -Fixture $first -BeforeUpdate @'
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'attempts.txt') -Value 'attempt'
throw 'test ignore'
'@
        $options.RepeatOn = @('test ignore')
        $options.RepeatCount = 2
        $options.IgnoreOn = @('test ignore')
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo -WarningAction SilentlyContinue
        $info.result.all[0].Ignored | Should -BeTrue
        $info.result.all[0].IgnoreMessage | Should -Match 'test ignore'
        $info.error_count.total | Should -Be 0
        @(Get-Content -LiteralPath (Join-Path $first.Path 'attempts.txt')).Count | Should -Be 3
    }

    It 'executes <ReportType> Report with preserved package statuses, versions and logs' -ForEach @(
        @{ ReportType = 'text' }
        @{ ReportType = 'markdown' }
    ) {
        $first = $batch.Fixtures[0]
        if ($WithStreams) {
            $first.Data.Streams['1.2'].Version = '1.2.4'
            $first.Data.Streams['1.3'].Version = '1.3.2'
            $expectedRemote = '1.3.2'
            $expectedPrevious = '1.3.1'
        }
        else {
            $first.Data.Version = '1.3'
            $expectedRemote = '1.3'
            $expectedPrevious = '1.2.3'
        }
        Write-LegacyBatchScript -Batch $batch -Fixture $first
        $reportPath = Join-Path $batch.Path ('report.' + $ReportType)
        $options.Report = @{
            Type   = $ReportType
            Path   = $reportPath
            Params = @{ Github_UserRepo = 'majkinetor/chocolatey' }
        }
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo
        $info.error_count.total | Should -Be 0
        $info.plugin_errors.Count | Should -Be 0
        $info.updated | Should -Be 1
        $info.result.all[0].NuspecVersion | Should -Be $expectedPrevious
        $info.result.all[0].RemoteVersion | Should -Be $expectedRemote
        $report = [IO.File]::ReadAllText($reportPath)
        $report | Should -Match "Finished $PackageCount packages"
        $report | Should -Match '1 updated'
        $report | Should -Match '0 errors'
        foreach ($package in $info.result.all) {
            $report | Should -Match ([regex]::Escape($package.Name))
            $report | Should -Match ([regex]::Escape($package.NuspecVersion))
            $report | Should -Match ([regex]::Escape($package.RemoteVersion))
            foreach ($message in $package.Result) {
                $expected = if ($ReportType -eq 'markdown') {
                    [Net.WebUtility]::HtmlEncode([string] $message)
                }
                else {
                    [string] $message
                }
                $report | Should -Match ([regex]::Escape($expected))
            }
            if ($WithStreams) {
                foreach ($stream in @('1.2', '1.3', '1.4')) {
                    $details = $package.Streams[$stream]
                    $package.Result | Should -Contain ('Stream: ' + $stream)
                    $package.Result | Should -Contain ('nuspec version: ' + $details.NuspecVersion)
                    $package.Result | Should -Contain ('remote version: ' + $details.RemoteVersion)
                }
            }
            else {
                $package.Result | Should -Contain ('nuspec version: ' + $package.NuspecVersion)
                $package.Result | Should -Contain ('remote version: ' + $package.RemoteVersion)
            }
            if ($package.Updated) {
                $package.Result | Should -Contain 'New version is available'
                $package.Result[-1] | Should -Be 'Package updated'
            }
            else {
                $package.Result[-1] | Should -Be 'No new version found'
            }
        }
        if ($ReportType -eq 'markdown') {
            $report | Should -Match ('\| \[' + $first.Name + '\].*\| ' + [regex]::Escape($expectedPrevious) + ' \| ' + [regex]::Escape($expectedRemote) + ' \| True \| False \|')
        }
        else {
            $report | Should -Match ($first.Name + ': ' + [regex]::Escape($expectedPrevious) + ' -> ' + [regex]::Escape($expectedRemote) + ', updated=True, pushed=False')
        }
        if ($WithStreams) {
            foreach ($stream in @('1.2', '1.3', '1.4')) {
                $report | Should -Match ('Stream: ' + [regex]::Escape($stream))
            }
        }
    }

    It 'executes RunInfo and redacts configured secrets without changing caller options' {
        $options.RunInfo = @{ Path = (Join-Path $batch.Path 'update_info.xml'); Exclude = @('password') }
        $pluginPath = Join-Path $batch.Path 'custom-plugins'
        New-Item -Path $pluginPath -ItemType Directory | Out-Null
        [IO.File]::WriteAllText((Join-Path $pluginPath 'Test.ps1'), 'param($Info, $MyPassword, $Parameter2) $Parameter2')
        $options.PluginPath = $pluginPath
        $options.Test = @{ MyPassword = 'sensitive-fixture'; Parameter2 = 'p2' }
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo
        $info.plugin_errors.Count | Should -Be 0
        $saved = Import-Clixml -LiteralPath $options.RunInfo.Path
        $saved.Options.Test.MyPassword | Should -Be '*****'
        $saved.Options.Test.Parameter2 | Should -Be 'p2'
        $saved.result.all.Count | Should -Be $PackageCount
        $options.Test.MyPassword | Should -Be 'sensitive-fixture'
        $info.plugin_results.Test | Should -Contain 'p2'
    }

    It 'does not execute GitReleases API requests when there are no updates' {
        Mock -ModuleName Chocolatey-AU Invoke-RestMethod { throw 'must not contact publishing service' }
        Mock -ModuleName Chocolatey-AU Invoke-AUNative { throw 'must not call Git' }
        $options.GitReleases = @{ ApiToken = 'test-token'; ReleaseType = 'package'; Force = $true }
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo
        $info.plugin_errors.Count | Should -Be 0
        Should -Invoke -ModuleName Chocolatey-AU Invoke-RestMethod -Times 0
        Should -Invoke -ModuleName Chocolatey-AU Invoke-AUNative -Times 0
    }

    It 'executes GitReleases per <ReleaseType> when there are updates (formerly skipped)' -ForEach @(
        @{ ReleaseType = 'package' }
        @{ ReleaseType = 'date' }
    ) {
        $first = $batch.Fixtures[0]
        $versions = @('1.3')
        if ($WithStreams) {
            $first.Data.Streams['1.2'].Version = '1.2.4'
            $first.Data.Streams['1.3'].Version = '1.3.2'
            $versions = @('1.2.4', '1.3.2')
        }
        else {
            $first.Data.Version = '1.3'
        }
        Write-LegacyBatchScript -Batch $batch -Fixture $first
        foreach ($version in $versions) {
            [IO.File]::WriteAllText((Join-Path $first.Path ($first.Name + '.' + $version + '.nupkg')), 'archive fixture')
        }
        Mock -ModuleName Chocolatey-AU Invoke-AUNative { 'https://github.com/example/packages.git' }
        Mock -ModuleName Chocolatey-AU Invoke-RestMethod {
            if ($Method -eq 'Post') {
                return @{ html_url = 'https://example.test/asset' }
            }
            $tag = [uri]::UnescapeDataString(($Uri -split '/tags/')[1])
            $assets = @()
            if ($tag -match '^(test_package.+)-(\d.+)$') {
                $filename = $Matches[1] + '.' + $Matches[2] + '.nupkg'
                $assets = @(@{ name = $filename; url = 'https://example.test/assets/' + $filename })
            }
            @{
                tag_name   = $tag
                assets     = $assets
                upload_url = 'https://example.test/upload{?name}'
                html_url   = 'https://example.test/release'
            }
        }
        $options.GitReleases = @{ ApiToken = 'test-token'; ReleaseType = $ReleaseType; Force = $true }
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo
        $info.updated | Should -Be 1
        $info.plugin_errors.Count | Should -Be 0
        Should -Invoke -ModuleName Chocolatey-AU Invoke-RestMethod -Times $versions.Count -Exactly -ParameterFilter {
            $Method -eq 'Post' -and $ContentType -eq 'application/zip'
        }
        foreach ($version in $versions) {
            $expectedFile = $first.Name + '.' + $version + '.nupkg'
            Should -Invoke -ModuleName Chocolatey-AU Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Post' -and $Uri -eq ('https://example.test/upload?name=' + $expectedFile)
            }
            if ($ReleaseType -eq 'package') {
                Should -Invoke -ModuleName Chocolatey-AU Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Method -eq 'Delete' -and $Uri -eq ('https://example.test/assets/' + $expectedFile)
                }
            }
        }
        if ($ReleaseType -eq 'date') {
            $expectedTag = Get-Date -Format yyyy-MM-dd
            Should -Invoke -ModuleName Chocolatey-AU Invoke-RestMethod -Times $versions.Count -Exactly -ParameterFilter {
                $Uri -eq ('https://api.github.com/repos/example/packages/releases/tags/' + $expectedTag)
            }
        }
    }

    It 'updates packages with checksum verification mode' {
        $first = $batch.Fixtures[0]
        $installer = Join-Path $batch.Path 'installer.exe'
        [IO.File]::WriteAllText($installer, 'fixture installer')
        $hash = (Get-FileHash -LiteralPath $installer).Hash.ToLowerInvariant()
        $latest = if ($WithStreams) {
            $first.Data.Streams['1.3']
        }
        else {
            $first.Data
        }
        $latest.Version = if ($WithStreams) {
            '1.3.2'
        }
        else {
            '1.3'
        }
        $latest.URL32 = $installer
        $latest.ChecksumType32 = 'sha256'
        $latest.Checksum32 = $hash
        Write-LegacyBatchScript -Batch $batch -Fixture $first
        $options.ChecksumFor = '32'
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo -NoPlugins
        $info.result.all.Count | Should -Be $PackageCount
        $info.error_count.total | Should -Be 0
        $info.result.all[0].Updated | Should -BeTrue
        $result = $info.result.all[0]
        if ($WithStreams) {
            $result.Streams['1.3'].RemoteVersion | Should -Be '1.3.2'
        }
        else {
            $result.Latest.Checksum32 | Should -Be $hash
        }
    }

    It 'limits update time for each job and records an explicit error' {
        Write-LegacyBatchScript -Batch $batch -Fixture $batch.Fixtures[0] -BeforeUpdate 'Start-Sleep -Seconds 30'
        $options.UpdateTimeout = 2
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo -NoPlugins -WarningAction SilentlyContinue
        $info.result.all.Count | Should -Be $PackageCount
        $info.result.all[0].Error | Should -Match 'UpdateTimeout'
        $info.result.all[0].Updated | Should -BeFalse
    }

    It 'updates all packages when forced and selects only the newest stream by default' {
        $options.Force = $true
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo -NoPlugins
        @(Get-AUPackages -Path $batch.Path).Count | Should -Be $PackageCount
        $info.result.all.Count | Should -Be $PackageCount
        $info.error_count.total | Should -Be 0
        $info.updated | Should -Be $PackageCount
        foreach ($package in $info.result.all) {
            ($package.Result -join ' ') | Should -Match 'update is forced'
            $expected = if ($WithStreams) {
                '1.4.0.' + (Get-Date -Format yyyyMMdd) + '-beta1'
            }
            else {
                '1.2.3.' + (Get-Date -Format yyyyMMdd)
            }
            $package.RemoteVersion | Should -Be $expected
            if ($WithStreams) {
                $package.Streams.Count | Should -Be 1
                $package.Streams['1.4'].Updated | Should -BeTrue
                $fixture = $batch.Fixtures | Where-Object Name -EQ $package.Name
                (Get-LegacyStreams $fixture).'1.2' | Should -Be '1.2.3'
                (Get-LegacyStreams $fixture).'1.3' | Should -Be '1.3.1'
            }
        }
    }

    It 'updates no packages when no versions are newer and retains per-stream logs' {
        $info = Update-AUPackages -Path $batch.Path -Options $options -PassThruInfo -NoPlugins
        @(Get-AUPackages -Path $batch.Path).Count | Should -Be $PackageCount
        $info.result.all.Count | Should -Be $PackageCount
        $info.error_count.total | Should -Be 0
        $info.updated | Should -Be 0
        @($info.result.all | ForEach-Object Result | Where-Object { $_ -eq 'No new version found' }).Count | Should -Be ($PackageCount * $StreamCount)
    }
}
