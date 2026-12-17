BeforeAll {
    $previousModulePath = $env:PSModulePath
    $moduleRoot = Join-Path $TestDrive 'modules'
    New-Item -Path (Join-Path $moduleRoot 'Chocolatey-AU') -ItemType Directory -Force | Out-Null
    Copy-Item -Path (Join-Path $PSScriptRoot '..\src\*') -Destination (Join-Path $moduleRoot 'Chocolatey-AU') -Recurse -Force
    $env:PSModulePath = $moduleRoot + [IO.Path]::PathSeparator + $env:PSModulePath
    $testModulePath = Join-Path $moduleRoot 'Chocolatey-AU\Chocolatey-AU.psd1'
}

AfterAll {
    $env:PSModulePath = $previousModulePath
}

Describe 'Real Chocolatey packing' {
    It 'runs the documented data-based update script and builds an archive' -Skip:(-not (Get-Command choco -ErrorAction SilentlyContinue)) {
        Remove-Module Chocolatey-AU -Force -ErrorAction Ignore
        Import-Module $testModulePath -Force
        $root = Join-Path $TestDrive 'documented-package'
        New-Item -Path (Join-Path $root 'tools') -ItemType Directory -Force | Out-Null
        $installer = Join-Path $TestDrive 'jiffshot.msi'
        [IO.File]::WriteAllText($installer, 'fixture installer, never executed')
        $nuspec = '<package><metadata><id>au-guide-integration</id><version>1.0.0</version><authors>Chocolatey Community</authors><description>Local test</description></metadata><files><file src="tools\**" target="tools" /></files></package>'
        [IO.File]::WriteAllText((Join-Path $root 'au-guide-integration.nuspec'), $nuspec)
        [IO.File]::WriteAllText((Join-Path $root 'tools\chocolateyInstall.ps1'), '$url64 = ''old''' + [Environment]::NewLine + '$checksum64 = ''old''')
        $guide = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\guides\new-package.md'))
        $example = [regex]::Match($guide, '(?s)## 5\. Add the update script.*?~~~powershell\s+(.*?)\s+~~~')
        $example.Success | Should -BeTrue
        $script = Join-Path $root 'update.ps1'
        [IO.File]::WriteAllText($script, $example.Groups[1].Value)
        Mock Invoke-RestMethod -ModuleName Chocolatey-AU {
            [pscustomobject] @{ tag_name = 'v1.1.0'; assets = @([pscustomobject] @{ name = 'Devolutions.Jiffshot-windows-x64-1.1.0.msi'; browser_download_url = $installer }) }
        }
        $result = & $script -AUOptions @{ NoCheckChocoVersion = $true; NoHostOutput = $true }
        $result.Updated | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $root 'au-guide-integration.1.1.0.nupkg') | Should -BeTrue
        $content = [IO.File]::ReadAllText((Join-Path $root 'tools\chocolateyInstall.ps1'))
        $content | Should -Match ([regex]::Escape((Get-FileHash $installer).Hash.ToLowerInvariant()))
        Remove-Module Chocolatey-AU -Force -ErrorAction Ignore
    }

    It 'converts a legacy script, downloads a local installer, replaces metadata and builds a real archive' -Skip:(-not (Get-Command choco -ErrorAction SilentlyContinue)) {
        Remove-Module Chocolatey-AU -Force -ErrorAction Ignore
        Import-Module $testModulePath -Force
        $root = Join-Path $TestDrive 'package'
        New-Item -Path (Join-Path $root 'tools') -ItemType Directory -Force | Out-Null
        $installer = Join-Path $TestDrive 'installer.exe'
        [IO.File]::WriteAllText($installer, 'fixture installer, never executed')
        $nuspec = @'
<?xml version="1.0"?>
<package xmlns="http://schemas.microsoft.com/packaging/2015/06/nuspec.xsd">
  <metadata>
    <id>au-rewrite-integration</id>
    <version>1.0.0</version>
    <authors>Chocolatey Community</authors>
    <description>Local fixture for rewrite integration tests.</description>
    <tags>test</tags>
  </metadata>
  <files><file src="tools\**" target="tools" /></files>
</package>
'@
        [IO.File]::WriteAllText((Join-Path $root 'au-rewrite-integration.nuspec'), $nuspec)
        $installScript = '$url32 = ''old-url''' + [Environment]::NewLine + '$checksum32 = ''old-hash'''
        [IO.File]::WriteAllText((Join-Path $root 'tools\chocolateyInstall.ps1'), $installScript)
        $legacy = @'
Import-Module Chocolatey-AU
function SCOPEau_GetLatest {
    @{ Version = '1.1.0'; URL32 = 'INSTALLER' }
}
function SCOPEau_SearchReplace {
    @{ 'tools\chocolateyInstall.ps1' = @{
        'old-url' = $Latest.URL32
        'old-hash' = $Latest.Checksum32
    } }
}
Update-Package -NoCheckChocoVersion -NoHostOutput -ChecksumFor 32
'@
        $legacy = $legacy.Replace('SCOPE', ('global' + ':')).Replace('INSTALLER', $installer.Replace("'", "''"))
        $source = Join-Path $root 'update.ps1'
        [IO.File]::WriteAllText($source, $legacy)
        $migration = ConvertTo-AUUpdateScript -Path $source
        $migration.Diagnostics | Should -BeNullOrEmpty
        $migration.Success | Should -BeTrue
        $result = & $migration.OutputPath
        $result.Updated | Should -BeTrue
        $result.RemoteVersion | Should -Be '1.1.0'
        $archive = Join-Path $root 'au-rewrite-integration.1.1.0.nupkg'
        Test-Path -LiteralPath $archive | Should -BeTrue
        $hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
        $result.Latest.Checksum32 | Should -Be $hash
        $updated = [IO.File]::ReadAllText((Join-Path $root 'tools\chocolateyInstall.ps1'))
        $updated | Should -Match ([regex]::Escape($installer))
        $updated | Should -Match $hash
        Remove-Module Chocolatey-AU -Force -ErrorAction Ignore
    }
}
