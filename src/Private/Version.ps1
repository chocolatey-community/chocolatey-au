function ConvertTo-AUVersionData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Version,
        [switch] $Loose
    )

    $number = '(?<Number>\d+(?:\.\d+){1,3})'
    $pattern = '^' + $number + '(?:-(?<Prerelease>[0-9A-Za-z-]+))?(?:\+(?<Metadata>[0-9A-Za-z-]+))?$'
    if ($Loose) {
        $pattern = $number + '(?:[- ]*(?<Prerelease>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+| \d+)*))?(?:[+ *](?<Metadata>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+| \d+)*))?'
    }
    $match = [regex]::Match($Version, $pattern)
    $numeric = $null
    if (-not $match.Success -or -not [version]::TryParse($match.Groups['Number'].Value, [ref] $numeric)) {
        throw [ArgumentException]::new("Invalid version: $Version")
    }
    $prerelease = $match.Groups['Prerelease'].Value -replace '[. ]', ''
    $metadata = $match.Groups['Metadata'].Value -replace '[. ]', ''
    $text = $numeric.ToString()
    if ($prerelease) {
        $text += '-' + $prerelease
    }
    if ($metadata) {
        $text += '+' + $metadata
    }
    [pscustomobject] @{
        Number     = $numeric
        Prerelease = $prerelease
        Metadata   = $metadata
        Text       = $text
    }
}

function Compare-AUVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Left,
        [Parameter(Mandatory)]
        [string] $Right
    )

    $leftVersion = ConvertTo-AUVersionData -Version $Left
    $rightVersion = ConvertTo-AUVersionData -Version $Right
    $comparison = $leftVersion.Number.CompareTo($rightVersion.Number)
    if ($comparison -ne 0) {
        return $comparison
    }
    if (-not $leftVersion.Prerelease -and $rightVersion.Prerelease) {
        return 1
    }
    if ($leftVersion.Prerelease -and -not $rightVersion.Prerelease) {
        return -1
    }
    return [string]::Compare($leftVersion.Prerelease, $rightVersion.Prerelease, [StringComparison]::OrdinalIgnoreCase)
}
