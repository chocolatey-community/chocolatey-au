function New-LegacyFixture {
    param(
        [Parameter(Mandatory)]
        [string] $Root,
        [switch] $Streams
    )

    $name = if ($Streams) {
        'test_package_with_streams'
    }
    else {
        'test_package'
    }
    $source = Join-Path (Split-Path $PSScriptRoot -Parent) ('tests\' + $name)
    $parent = Join-Path $Root ([guid]::NewGuid().ToString('N'))
    New-Item -Path $parent -ItemType Directory -Force | Out-Null
    Copy-Item -LiteralPath $source -Destination $parent -Recurse -ErrorAction Stop
    $path = Join-Path $parent $name
    $fixture = [pscustomobject] @{
        Path       = $path
        Name       = $name
        Data       = @{ Version = '1.3' }
        Parameters = @{
            Context       = New-AUContext -Path $path -Options @{
                NoCheckUrl          = $true
                NoCheckChocoVersion = $true
                NoHostOutput        = $true
                ChecksumFor         = 'none'
            }
            SearchReplace = { param($Context, $Package) @{} }
        }
    }
    if ($Streams) {
        $fixture.Data = @{
            Fake    = 1
            Streams = [ordered] @{
                '1.4' = @{ Version = '1.4-beta1' }
                '1.3' = @{ Version = '1.3.1' }
                '1.2' = @{ Version = '1.2.4' }
            }
        }
    }
    $fixture.Parameters.GetLatest = { param($Context, $Package) $fixture.Data }.GetNewClosure()
    $fixture
}

function Get-LegacyNuspec {
    param([Parameter(Mandatory)] [object] $Fixture)
    [xml] [IO.File]::ReadAllText((Join-Path $Fixture.Path ($Fixture.Name + '.nuspec')))
}

function Get-LegacyStreams {
    param([Parameter(Mandatory)] [object] $Fixture)
    Get-Content -LiteralPath (Join-Path $Fixture.Path ($Fixture.Name + '.json')) -Raw | ConvertFrom-Json
}

function Set-LegacyStoredVersion {
    param(
        [Parameter(Mandatory)] [object] $Fixture,
        [Parameter(Mandatory)] [string] $Version,
        [string] $Stream
    )
    if ($Stream) {
        $saved = Get-LegacyStreams -Fixture $Fixture
        $saved.$Stream = $Version
        $saved | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Fixture.Path ($Fixture.Name + '.json')) -Encoding UTF8
    }
    else {
        $xml = Get-LegacyNuspec -Fixture $Fixture
        $xml.package.metadata.version = $Version
        $xml.Save((Join-Path $Fixture.Path ($Fixture.Name + '.nuspec')))
    }
}

function New-LegacyBatchFixture {
    param(
        [Parameter(Mandatory)] [string] $Root,
        [switch] $Streams
    )

    $rootPath = Join-Path $Root ([guid]::NewGuid().ToString('N'))
    $count = if ($Streams) {
        2
    }
    else {
        3
    }
    $fixtures = @(
        foreach ($index in 1..$count) {
            $fixture = New-LegacyFixture -Root $rootPath -Streams:$Streams
            $name = $fixture.Name + '_' + $index
            $path = Join-Path $rootPath $name
            Move-Item -LiteralPath $fixture.Path -Destination $path
            $oldName = $fixture.Name
            $fixture.Path = $path
            $fixture.Name = $name
            $xml = [xml] [IO.File]::ReadAllText((Join-Path $path ($oldName + '.nuspec')))
            $xml.package.metadata.id = $name
            $xml.Save((Join-Path $path ($name + '.nuspec')))
            Remove-Item -LiteralPath (Join-Path $path ($oldName + '.nuspec'))
            if ($Streams) {
                Move-Item -LiteralPath (Join-Path $path ($oldName + '.json')) -Destination (Join-Path $path ($name + '.json'))
                $fixture.Data.Streams['1.2'].Version = '1.2.3'
            }
            else {
                $fixture.Data.Version = '1.2.3'
            }
            $fixture
        }
    )
    $commandPath = Join-Path $rootPath 'native-stub'
    New-Item -Path $commandPath -ItemType Directory | Out-Null
    [IO.File]::WriteAllLines((Join-Path $commandPath 'choco.cmd'), @('@echo off', 'echo packed fixture', 'exit /b 0'))
    $batch = [pscustomobject] @{
        Path       = $rootPath
        Fixtures   = $fixtures
        NativePath = $commandPath
        Options    = [ordered] @{
            Threads             = 3
            NoCheckUrl          = $true
            NoCheckChocoVersion = $true
            NoHostOutput        = $true
            ChecksumFor         = 'none'
        }
    }
    foreach ($fixture in $fixtures) {
        Write-LegacyBatchScript -Batch $batch -Fixture $fixture
    }
    $batch
}

function Write-LegacyBatchScript {
    param(
        [Parameter(Mandatory)] [object] $Batch,
        [Parameter(Mandatory)] [object] $Fixture,
        [string] $BeforeUpdate = ''
    )

    $Fixture.Data | Export-Clixml -LiteralPath (Join-Path $Fixture.Path 'latest.xml') -Depth 20
    $template = @'
param([hashtable] $AUOptions = @{})
$ErrorActionPreference = 'Stop'
$previousPath = $env:PATH
$env:PATH = 'NATIVEPATH' + [IO.Path]::PathSeparator + $env:PATH
try {
    BEFOREUPDATE
    $context = New-AUContext -Path $PSScriptRoot -Options $AUOptions
    Update-Package -Context $context -GetLatest {
        param($Context, $Package)
        Import-Clixml -LiteralPath (Join-Path $Context.Path 'latest.xml')
    } -SearchReplace { param($Context, $Package) @{} }
}
finally {
    $env:PATH = $previousPath
}
'@
    $text = $template.Replace('NATIVEPATH', $Batch.NativePath.Replace("'", "''")).Replace('BEFOREUPDATE', $BeforeUpdate)
    [IO.File]::WriteAllText((Join-Path $Fixture.Path 'update.ps1'), $text)
}
