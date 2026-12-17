function Test-Package {
    <#
    .SYNOPSIS
        Tests a package locally or in a configured Vagrant test environment.
    .DESCRIPTION
        Selects a nupkg or packs a nuspec, reads the package identity, and tests
        installation and optionally uninstallation. When neither Install nor
        Uninstall is specified, this command installs the package by default.
        Local installation changes the machine; use a disposable environment.
        Vagrant mode stages the package and settings and runs vagrant up.
        Supports WhatIf and confirmation.
    .PARAMETER Nu
        Package directory, nuspec, or nupkg. Defaults to the current directory.
        A directory selects its newest nupkg, or its only nuspec if none exists.
    .PARAMETER Install
        Install the package as part of the test.
    .PARAMETER Uninstall
        Uninstall the package as part of the test.
    .PARAMETER Parameters
        Package parameters passed to Chocolatey or saved for the Vagrant test.
    .PARAMETER Vagrant
        Path to a configured Vagrant environment. If omitted, testing is local.
    .PARAMETER VagrantOpen
        Start vagrant up in a separate process instead of waiting for it.
    .PARAMETER VagrantNoClear
        Keep existing nupkg and XML files in the Vagrant packages directory.
        Without this switch, those files are removed before staging the package.
    .INPUTS
        None.
    .OUTPUTS
        System.Object. Output produced by Chocolatey or Vagrant, when applicable.
    .EXAMPLE
        $parameters = @{ Nu = 'C:\packages\example'; Install = $true; WhatIf = $true }
        Test-Package @parameters

        Previews a local installation test without packing or installing.
    .EXAMPLE
        $parameters = @{ Nu = 'C:\packages\example'; Install = $true; Uninstall = $true; Vagrant = 'C:\test-vm' }
        Test-Package @parameters

        Stages the package and installation and uninstallation settings for the
        configured Vagrant environment and runs vagrant up.
    .LINK
        Push-Package
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [string] $Nu = (Get-Location).Path,
        [switch] $Install,
        [switch] $Uninstall,
        [string] $Parameters,
        [string] $Vagrant,
        [switch] $VagrantOpen,
        [switch] $VagrantNoClear
    )

    $item = Get-Item -LiteralPath $Nu -ErrorAction Stop
    if ($item.PSIsContainer) {
        $candidates = @(Get-ChildItem -LiteralPath $item.FullName -File -ErrorAction Stop)
        $item = $candidates | Where-Object Extension -EQ '.nupkg' | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
        if (-not $item) {
            $specifications = @($candidates | Where-Object Extension -EQ '.nuspec')
            if ($specifications.Count -ne 1) {
                throw 'Expected a nupkg or exactly one nuspec file.'
            }
            $item = $specifications[0]
        }
    }
    if ($item.Extension -notin @('.nuspec', '.nupkg')) {
        throw 'File is not a nupkg or nuspec.'
    }
    if (-not $PSCmdlet.ShouldProcess($item.FullName, 'Pack and test package (may install software)')) {
        return
    }
    if ($item.Extension -eq '.nuspec') {
        Invoke-AUNative -Command 'choco' -ArgumentList @('pack', $item.FullName, '--outputdirectory', $item.DirectoryName)
        $item = Get-ChildItem -LiteralPath $item.DirectoryName -Filter '*.nupkg' -File |
            Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
        if (-not $item) {
            throw 'Chocolatey pack did not produce a package.'
        }
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($item.FullName)
    try {
        $entry = @($archive.Entries | Where-Object FullName -Like '*.nuspec')
        if ($entry.Count -ne 1) {
            throw 'Package archive must contain exactly one nuspec.'
        }
        $reader = [IO.StreamReader]::new($entry[0].Open())
        try {
            $xml = [xml] $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $archive.Dispose()
    }
    $name = [string] $xml.package.metadata.id
    $version = [string] $xml.package.metadata.version
    if (-not $Install -and -not $Uninstall) {
        $Install = $true
    }
    if ($Vagrant) {
        $packagesPath = Join-Path $Vagrant 'packages'
        New-Item -Path $packagesPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
        if (-not $VagrantNoClear) {
            Get-ChildItem -LiteralPath $packagesPath -File -ErrorAction Stop |
                Where-Object Extension -In @('.nupkg', '.xml') | Remove-Item -Force -ErrorAction Stop
        }
        Copy-Item -LiteralPath $item.FullName -Destination $packagesPath -ErrorAction Stop
        $settings = @{ Install = [bool] $Install; Uninstall = [bool] $Uninstall; Parameters = $Parameters }
        $settings | Export-Clixml -LiteralPath (Join-Path $packagesPath "$name.$version.xml") -ErrorAction Stop
        if ($VagrantOpen) {
            Start-Process -FilePath 'vagrant' -ArgumentList 'up' -WorkingDirectory $Vagrant -ErrorAction Stop
        }
        else {
            Push-Location -LiteralPath $Vagrant
            try {
                Invoke-AUNative -Command 'vagrant' -ArgumentList @('up')
            }
            finally {
                Pop-Location
            }
        }
        return
    }
    if ($Install) {
        $arguments = @('install', $name, '--version', $version, '--source', ($item.DirectoryName + ';https://community.chocolatey.org/api/v2/'), '--yes', '--force')
        if ($Parameters) {
            $arguments += @('--package-parameters', $Parameters)
        }
        Invoke-AUNative -Command 'choco' -ArgumentList $arguments
    }
    if ($Uninstall) {
        Invoke-AUNative -Command 'choco' -ArgumentList @('uninstall', $name, '--yes')
    }
}
