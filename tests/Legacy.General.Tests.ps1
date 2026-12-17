BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Chocolatey-AU.psd1')
    . (Join-Path $PSScriptRoot 'Legacy.Fixtures.ps1')
}

Describe 'Legacy General and AUPackage scenarios' -Tag LegacyParity {
    It 'uses explicit package roots instead of the au_root global variable' {
        $fixture = New-LegacyFixture -Root $TestDrive
        $packages = @(Get-AUPackages -Path (Split-Path $fixture.Path -Parent))
        $packages.Count | Should -Be 1
        $packages[0].Name | Should -Be $fixture.Name
    }

    It 'rejects an empty context path instead of constructing a package without a path' {
        { New-AUContext -Path '' } | Should -Throw
    }

    It 'rejects a null context instead of constructing a package from a null hashtable' {
        { Update-Package -Context $null -GetLatest { @{ Version = '1.3' } } -SearchReplace { @{} } } | Should -Throw
    }

    It 'serializes and deserializes package properties and stream results without a custom class' {
        $fixture = New-LegacyFixture -Root $TestDrive -Streams
        Mock -ModuleName Chocolatey-AU Invoke-AUNative { 'packed fixture' }
        $update = $fixture.Parameters
        $package = Update-Package @update
        $package.Pushed = $true
        $package.Error = 'example error'
        $package.IgnoreMessage = 'example reason'
        $package.Ignored = $true
        $path = Join-Path $TestDrive 'package.xml'
        $package | Export-Clixml -LiteralPath $path -Depth 30
        $actual = Import-Clixml -LiteralPath $path
        foreach ($name in @(
                'Path', 'Name', 'Updated', 'Pushed', 'RemoteVersion', 'NuspecVersion',
                'Error', 'NuspecPath', 'Ignored', 'IgnoreMessage', 'StreamsPath'
            )) {
            $actual.$name | Should -Be $package.$name
        }
        ($actual.Result -join ',') | Should -Be ($package.Result -join ',')
        $actual.NuspecXml.OuterXml.Replace("`r`n", "`n") | Should -Be $package.NuspecXml.OuterXml.Replace("`r`n", "`n")
        foreach ($stream in $package.Streams.Keys) {
            foreach ($property in @('Path', 'Name', 'Updated', 'RemoteVersion', 'NuspecVersion')) {
                $actual.Streams[$stream][$property] | Should -Be $package.Streams[$stream][$property]
            }
        }
        $actual.Latest.Version | Should -Be $package.Latest.Version
    }
}
