function Set-DescriptionFromReadme {
    <#
    .SYNOPSIS
        Replaces a package description with selected lines from its README.
    .DESCRIPTION
        Reads a UTF-8 README, optionally skips lines at either end, and writes
        the remaining text to the description element of the package nuspec.
        Requires a package result with Path, NuspecPath, and NuspecXml. Supports
        WhatIf; the README is still read during a preview.
    .PARAMETER Package
        Package result object, such as the Package supplied to an update hook.
    .PARAMETER SkipFirst
        Number of leading lines to omit. Defaults to 0.
    .PARAMETER SkipLast
        Number of trailing lines to omit. Defaults to 0.
    .PARAMETER ReadmePath
        README path. Relative paths are resolved from the package directory.
        Defaults to README.md.
    .INPUTS
        None.
    .OUTPUTS
        None. Updates the nuspec description unless WhatIf is specified.
    .EXAMPLE
        $parameters = @{ Package = $package; SkipFirst = 2; WhatIf = $true }
        Set-DescriptionFromReadme @parameters

        Previews setting the description from the README, excluding two lines.
        The $package variable must contain an AU package result.
    .LINK
        Update-Package
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [object] $Package,
        [ValidateRange(0, 2147483647)]
        [int] $SkipFirst = 0,
        [ValidateRange(0, 2147483647)]
        [int] $SkipLast = 0,
        [string] $ReadmePath = 'README.md'
    )

    $path = if ([IO.Path]::IsPathRooted($ReadmePath)) {
        $ReadmePath
    }
    else {
        Join-Path $Package.Path $ReadmePath
    }
    $lines = @(Get-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop)
    $count = [Math]::Max(0, $lines.Count - $SkipFirst - $SkipLast)
    $description = @($lines | Select-Object -Skip $SkipFirst -First $count) -join [Environment]::NewLine
    $node = $Package.NuspecXml.SelectSingleNode('//*[local-name()="metadata"]/*[local-name()="description"]')
    if ($null -eq $node) {
        throw "Nuspec has no description element: $($Package.NuspecPath)"
    }
    if ($PSCmdlet.ShouldProcess($Package.NuspecPath, 'Set description from README')) {
        $node.InnerText = $description
        Write-AUText -Path $Package.NuspecPath -Text $Package.NuspecXml.InnerXml
    }
}
