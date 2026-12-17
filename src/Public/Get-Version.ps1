function Get-Version {
    <#
    .SYNOPSIS
        Extracts a Chocolatey-compatible version from text.
    .DESCRIPTION
        Searches text for a version and returns its normalized string form.
        Delimiter can narrow the candidate to text between matching delimiter
        characters. Invalid version text causes an error.
    .PARAMETER Version
        Text containing a version. This parameter accepts pipeline input.
    .PARAMETER Delimiter
        Characters surrounding the version to extract, such as a hyphen.
    .INPUTS
        System.String. Text containing a version.
    .OUTPUTS
        System.String. The normalized version.
    .EXAMPLE
        $parameters = @{ Version = 'Latest release: 1.2.3 beta 4' }
        Get-Version @parameters

        Returns 1.2.3-beta4.
    .EXAMPLE
        $parameters = @{ Delimiter = '-' }
        'https://example.test/app-1.2.3-win64.exe' | Get-Version @parameters

        Extracts the version between hyphens from the supplied URL.
    .LINK
        Get-LatestVersion
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [string] $Version,
        [char[]] $Delimiter
    )

    process {
        $candidate = $Version
        if ($Delimiter) {
            $characters = [regex]::Escape(($Delimiter -join ''))
            $match = [regex]::Match($Version, "[$characters](\d+\.\d+[^$characters]*)[$characters]")
            if ($match.Success) {
                $candidate = $match.Groups[1].Value
            }
        }
        (ConvertTo-AUVersionData -Version $candidate -Loose).Text
    }
}
