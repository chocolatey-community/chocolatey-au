remove-module Chocolatey-AU -ea ignore
import-module $PSScriptRoot\..\Chocolatey-AU\Chocolatey-AU.psm1 # Tests require the private functions exported

Describe 'Update-AUPackages using streams' -Tag updateallstreams {
    BeforeAll {
        $saved_pwd = $pwd
        $pkg_no = 2
        $streams_no = $pkg_no * 3
    }

    function global:nuspec_file() { [xml](Get-Content $PSScriptRoot/test_package_with_streams/test_package_with_streams.nuspec) }

    BeforeEach {
        $global:au_Root      = "TestDrive:\packages"
        $global:au_NoPlugins = $true

        Remove-Item -Recurse $global:au_root -ea ignore
        foreach ( $i in 1..$pkg_no ) {
            $name = "test_package_with_streams_$i"
            $path = "$au_root\$name"

            Copy-Item -Recurse -Force $PSScriptRoot\test_package_with_streams $path
            $nu = nuspec_file
            $nu.package.metadata.id = $name
            Remove-Item "$path\*.nuspec"
            $nu.OuterXml | Set-Content "$path\$name.nuspec"
            Move-Item "$path\test_package_with_streams.json" "$path\$name.json"

            $module_path = Resolve-Path $PSScriptRoot\..\Chocolatey-AU
            "import-module '$module_path' -Force", (Get-Content $path\update.ps1 -ea ignore) | Set-Content $path\update.ps1
        }

        $Options = [ordered]@{}
    }

    Context 'Plugins' {
        It 'should ignore the package that returns "ignore"' {
            Get-Content $global:au_Root\test_package_with_streams_1\update.ps1 | Set-Variable content
            $content -replace 'update', "Write-Host 'test ignore'; 'ignore'" | Set-Variable content
            $content | Set-Content $global:au_Root\test_package_with_streams_1\update.ps1

            $res = updateall -Options $Options -NoPlugins:$false 6>$null

            $res[0].Ignored | Should -Be $true
            $res[0].IgnoreMessage | Should -Be 'test ignore'
        }

        It 'should execute text Report plugin' {
            Get-Content $global:au_Root\test_package_with_streams_1\update.ps1 | Set-Variable content
            $content -replace '@\{.+1\.3.+\}', "@{ Version = '1.3.2' }" | Set-Variable content
            $content -replace '@\{.+1\.2.+\}', "@{ Version = '1.2.4' }" | Set-Variable content
            $content | Set-Content $global:au_Root\test_package_with_streams_1\update.ps1

            $Options.Report = @{
                Type = 'text'
                Path = "$global:au_Root\report.txt"
            }

            $res = updateall -NoPlugins:$false -Options $Options  6> $null

            $pattern  = "\bFinished $pkg_no packages\b[\S\s]*"
            $pattern += '\b1 updated\b[\S\s]*'
            $pattern += '\b0 errors\b[\S\s]*'
            $pattern += '\btest_package_with_streams_1 +True +1\.3\.2 +1\.3\.1\b[\S\s]*'
            $pattern += "\btest_package_with_streams_2 +False +1\.4-beta1 +1\.4-beta1\b[\S\s]*"
            $pattern += '\btest_package_with_streams_1\b[\S\s]*'
            $pattern += '\bStream: 1\.2\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.2\.3\b[\S\s]*'
            $pattern += '\bremote version: 1\.2\.4\b[\S\s]*'
            $pattern += '\bNew version is available\b[\S\s]*'
            $pattern += '\bStream: 1\.3\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.3\.1\b[\S\s]*'
            $pattern += '\bremote version: 1\.3\.2\b[\S\s]*'
            $pattern += '\bNew version is available\b[\S\s]*'
            $pattern += '\bStream: 1\.4\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bremote version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $pattern += '\bPackage updated\b[\S\s]*'
            $pattern += '\btest_package_with_streams_2\b[\S\s]*'
            $pattern += '\bStream: 1\.2\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.2\.3\b[\S\s]*'
            $pattern += '\bremote version: 1\.2\.3\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $pattern += '\bStream: 1\.3\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.3\.1\b[\S\s]*'
            $pattern += '\bremote version: 1\.3\.1\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $pattern += '\bStream: 1\.4\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bremote version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $Options.Report.Path | Should -Exist
            $Options.Report.Path | Should -FileContentMatchMultiline $pattern
        }

        It 'should execute markdown Report plugin' {
            Get-Content $global:au_Root\test_package_with_streams_1\update.ps1 | Set-Variable content
            $content -replace '@\{.+1\.3.+\}', "@{ Version = '1.3.2' }" | Set-Variable content
            $content -replace '@\{.+1\.2.+\}', "@{ Version = '1.2.4' }" | Set-Variable content
            $content | Set-Content $global:au_Root\test_package_with_streams_1\update.ps1

            $Options.Report = @{
                Type = 'markdown'
                Path = "$global:au_Root\report.md"
                Params = @{ Github_UserRepo = 'majkinetor/chocolatey' }
            }

            $res = updateall -NoPlugins:$false -Options $Options  6> $null

            $pattern  = "\bFinished $pkg_no packages\b[\S\s]*"
            $pattern += '\b1 updated\b[\S\s]*'
            $pattern += '\b0 errors\b[\S\s]*'
            $pattern += '\btest_package_with_streams_1\b.*\bTrue\b.*\bFalse\b.*\b1\.3\.2\b.*\b1\.3\.1\b[\S\s]*'
            $pattern += "\btest_package_with_streams_2\b.*\bFalse\b.*\bFalse\b.*\b1\.4-beta1\b.*\b1\.4-beta1\b[\S\s]*"
            $pattern += '\btest_package_with_streams_1\b[\S\s]*'
            $pattern += '\bStream: 1\.2\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.2\.3\b[\S\s]*'
            $pattern += '\bremote version: 1\.2\.4\b[\S\s]*'
            $pattern += '\bNew version is available\b[\S\s]*'
            $pattern += '\bStream: 1\.3\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.3\.1\b[\S\s]*'
            $pattern += '\bremote version: 1\.3\.2\b[\S\s]*'
            $pattern += '\bNew version is available\b[\S\s]*'
            $pattern += '\bStream: 1\.4\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bremote version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $pattern += '\bPackage updated\b[\S\s]*'
            $pattern += '\btest_package_with_streams_2\b[\S\s]*'
            $pattern += '\bStream: 1\.2\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.2\.3\b[\S\s]*'
            $pattern += '\bremote version: 1\.2\.3\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $pattern += '\bStream: 1\.3\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.3\.1\b[\S\s]*'
            $pattern += '\bremote version: 1\.3\.1\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $pattern += '\bStream: 1\.4\b[\S\s]*'
            $pattern += '\bnuspec version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bremote version: 1\.4-beta1\b[\S\s]*'
            $pattern += '\bNo new version found\b[\S\s]*'
            $Options.Report.Path | Should -Exist
            $Options.Report.Path | Should -FileContentMatchMultiline $pattern
        }

        # Skip this test. For whatever reason, it started failing on Team City.
        It 'should execute GitReleases plugin when there are updates' -Skip {
            Get-Content $global:au_Root\test_package_with_streams_1\update.ps1 | Set-Variable content
            $content -replace '@\{.+1\.3.+\}', "@{ Version = '1.3.2' }" | Set-Variable content
            $content -replace '@\{.+1\.2.+\}', "@{ Version = '1.2.4' }" | Set-Variable content
            $content | Set-Content $global:au_Root\test_package_with_streams_1\update.ps1
    
            $Options.GitReleases = @{
                ApiToken    = 'apiToken'
                ReleaseType = 'package'
                Force       = $true
            }

            Mock Invoke-RestMethod {
                return @{
                    tag_name = 'test_package_with_streams_1-1.2.4'
                    assets = @(
                        @{
                            url = 'https://api.github.com/test_package_with_streams_1.1.2.4.nupkg'
                            name = 'test_package_with_streams_1.1.2.4.nupkg'
                        }
                    )
                }
            } -ModuleName Chocolatey-AU

            updateall -NoPlugins:$false -Options $Options 6> $null

            Should -Invoke Invoke-RestMethod -Exactly 6 -ModuleName Chocolatey-AU
        }
    }

    It 'should update package with checksum verification mode' {

        $choco_path = Get-Command choco.exe | ForEach-Object Source
        $choco_hash = Get-FileHash $choco_path -Algorithm SHA256 | ForEach-Object Hash
        Get-Content $global:au_Root\test_package_with_streams_1\update.ps1 | Set-Variable content
        $content -replace '@\{.+1\.3.+\}', "@{ Version = '1.3.2'; ChecksumType32 = 'sha256'; Checksum32 = '$choco_hash'}" | Set-Variable content
        $content -replace 'update', "update -ChecksumFor 32" | Set-Variable content
        $content | Set-Content $global:au_Root\test_package_with_streams_1\update.ps1

        $res = updateall -Options $Options 6> $null
        $res.Count | Should -Be $pkg_no
        $res[0].Updated | Should -Be $true
    }

    It 'should limit update time' {
        Get-Content $global:au_Root\test_package_with_streams_1\update.ps1 | Set-Variable content
        $content -replace 'update', "sleep 10; update" | Set-Variable content
        $content | Set-Content $global:au_Root\test_package_with_streams_1\update.ps1
        $Options.UpdateTimeout = 5

        $res = updateall -Options $Options 3>$null 6> $null
        $res[0].Error -eq "Job terminated due to the 5s UpdateTimeout" | Should -Be $true
    }

    It 'should update all packages when forced' {
        $Options.Force = $true

        $res = updateall -Options $Options 6> $null

        lsau | Measure-Object | ForEach-Object Count | Should -Be $pkg_no
        $res.Count | Should -Be $pkg_no
        ($res.Result -match 'update is forced').Count | Should -Be $pkg_no
        ($res | Where-Object Updated).Count | Should -Be $pkg_no
    }

    It 'should update no packages when none is newer' {
        $res = updateall 6> $null

        lsau | Measure-Object | ForEach-Object Count | Should -Be $pkg_no
        $res.Count | Should -Be $pkg_no
        ($res.Result -match 'No new version found').Count | Should -Be $streams_no
        ($res | Where-Object Updated).Count | Should -Be 0
    }

    AfterAll {
        Set-Location $saved_pwd
    }
}

