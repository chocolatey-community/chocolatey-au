function Push-Package {
    <#
    .SYNOPSIS
        Pushes the newest, or all, local packages using Chocolatey.
    .DESCRIPTION
        Finds nupkg files in Path and pushes the most recently modified file,
        or all files when All is specified, using choco push. Credentials are
        selected from ApiKey, an api_key file in Path or its parent, then the
        api_key environment variable. Chocolatey may use its own configured
        credentials when none is supplied. Supports WhatIf.
    .PARAMETER All
        Push every nupkg in Path instead of only the most recently modified one.
    .PARAMETER Path
        Directory containing package archives. Defaults to the current directory.
    .PARAMETER Source
        Push endpoint. Defaults to https://push.chocolatey.org.
    .PARAMETER ApiKey
        API key for the push endpoint. Do not store credentials in scripts.
    .PARAMETER Force
        Pass --force to Chocolatey when pushing each package.
    .INPUTS
        None.
    .OUTPUTS
        System.Object. Output produced by Chocolatey.
    .EXAMPLE
        $parameters = @{ Path = 'C:\packages\example'; WhatIf = $true }
        Push-Package @parameters

        Previews pushing the newest package without publishing it.
    .LINK
        Test-Package
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch] $All,
        [string] $Path = (Get-Location).Path,
        [string] $Source = 'https://push.chocolatey.org',
        [string] $ApiKey,
        [switch] $Force
    )

    if (-not $ApiKey) {
        foreach ($candidate in @((Join-Path $Path 'api_key'), (Join-Path (Split-Path $Path -Parent) 'api_key'))) {
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $ApiKey = (Get-Content -LiteralPath $candidate -Raw -ErrorAction Stop).Trim()
                break
            }
        }
        if (-not $ApiKey) {
            $ApiKey = $env:api_key
        }
    }
    $packages = @(Get-ChildItem -LiteralPath $Path -Filter '*.nupkg' -File -ErrorAction Stop | Sort-Object LastWriteTimeUtc -Descending)
    if (-not $All) {
        $packages = @($packages | Select-Object -First 1)
    }
    if ($packages.Count -eq 0) {
        throw "There is no nupkg file in $Path"
    }
    foreach ($package in $packages) {
        $arguments = @('push', $package.FullName, '--source', $Source)
        if ($ApiKey) {
            $arguments += @('--api-key', $ApiKey)
        }
        if ($Force) {
            $arguments += '--force'
        }
        if ($PSCmdlet.ShouldProcess($package.Name, "Push to $Source")) {
            Invoke-AUNative -Command 'choco' -ArgumentList $arguments
        }
    }
}
