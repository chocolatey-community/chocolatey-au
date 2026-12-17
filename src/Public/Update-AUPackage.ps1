function Update-AUPackage {
    <#
    .SYNOPSIS
        Updates and packs a package using release data or callbacks.
    .DESCRIPTION
        Latest is a hashtable containing Version and any URL and checksum
        fields. Replacements maps package-relative files to replacement values.
        This command compares versions, checks URLs and gallery availability,
        verifies checksums, updates files with rollback on failure, and packs
        the package. Alternatively, supply Context and callbacks to process
        release streams and run hooks. Multiple release streams require callbacks.
        WhatIf skips callbacks, file modifications, and packing, but cannot undo
        a release lookup or download already performed by the caller.
    .PARAMETER Latest
        Hashtable containing Version and optional URL32, URL64, Checksum32,
        Checksum64, checksum types, and other release data. Stream data is not
        supported. Get-LatestVersion can produce this hashtable.
    .PARAMETER Replacements
        Dictionary mapping package-relative files to dictionaries of variable
        names or text patterns and their replacement values. Ordinary variable
        values must be single-line strings. Prefix text patterns with regex:,
        or use RegexSearchReplace for legacy regular-expression replacements.
    .PARAMETER Path
        Package directory containing exactly one nuspec. Defaults to the current
        directory.
    .PARAMETER Options
        Hashtable of package defaults. Explicit command parameters take precedence.
        WhatIf can also be supplied here. Defaults to an empty hashtable.
    .PARAMETER Context
        AUContext created for the package with New-AUContext.
    .PARAMETER GetLatest
        Callback receiving Context and Package and returning release data or ignore.
    .PARAMETER SearchReplace
        Callback receiving Context and Package and returning replacement dictionaries.
    .PARAMETER BeforeUpdate
        Optional callback run after checksum calculation and before file updates.
    .PARAMETER AfterUpdate
        Optional callback run after file updates and before packing.
    .PARAMETER IncludeStream
        Stream names to process. When forcing, only one stream may be selected.
    .PARAMETER RegexSearchReplace
        Interpret replacement keys as regular expressions for legacy scripts.
    .PARAMETER NoCheckUrl
        Skip download URL checks. Does not skip checksum downloads.
    .PARAMETER NoCheckChocoVersion
        Skip checking whether the version exists in the configured gallery.
    .PARAMETER ChecksumFor
        Architectures to download and hash or verify: all, 32, 64, or none.
        Defaults to all. Existing checksums are verified against downloads.
    .PARAMETER Timeout
        Timeout for AU-managed requests in seconds. Defaults to 100; valid values
        are 1 through 2147483.
    .PARAMETER Force
        Update even if the remote version is not newer and skip the gallery check.
    .PARAMETER NoHostOutput
        Suppress the displayed package log. Messages remain in the result.
    .PARAMETER NoReadme
        Do not update the nuspec description from README.md.
    .PARAMETER Version
        Version to use with Force when the remote version is not newer. It does
        not override a newer remote version.
    .PARAMETER GalleryPackageRootUrl
        Package gallery root used for version checks. Defaults to
        https://community.chocolatey.org/packages.
    .INPUTS
        None.
    .OUTPUTS
        System.Management.Automation.PSCustomObject. An AUPackage result with
        update status, versions, log messages, and release data.
    .EXAMPLE
        $latest = @{ Version = '1.2.3'; URL64 = 'https://example.test/app.msi'; Checksum64 = 'example-hash' }
        $replacements = @{
            'tools\chocolateyInstall.ps1' = @{
                url64 = $latest.URL64
                checksum64 = $latest.Checksum64
            }
        }
        $parameters = @{
            Path = 'C:\packages\example'
            Latest = $latest
            Replacements = $replacements
            WhatIf = $true
        }
        Update-AUPackage @parameters

        Previews updating the package without checking the placeholder URL,
        verifying the placeholder checksum, changing files, or packing.
    .EXAMPLE
        $contextParameters = @{ Path = 'C:\packages\example' }
        $context = New-AUContext @contextParameters
        $parameters = @{
            Context = $context
            GetLatest = { param([Parameter()] $Context, [Parameter()] $Package) @{ Version = '1.2.3' } }
            SearchReplace = { param([Parameter()] $Context, [Parameter()] $Package) @{} }
            WhatIf = $true
        }
        Update-AUPackage @parameters

        Previews a callback-based update without executing either callback.
    .LINK
        Get-LatestVersion
    .LINK
        Update-Package
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Data')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Data')]
        [hashtable] $Latest,
        [Parameter(Mandatory, ParameterSetName = 'Data')]
        [System.Collections.IDictionary] $Replacements,
        [Parameter(ParameterSetName = 'Data')]
        [string] $Path = (Get-Location).Path,
        [Parameter(ParameterSetName = 'Data')]
        [hashtable] $Options = @{},
        [Parameter(Mandatory, ParameterSetName = 'Callbacks')]
        [object] $Context,
        [Parameter(Mandatory, ParameterSetName = 'Callbacks')]
        [scriptblock] $GetLatest,
        [Parameter(Mandatory, ParameterSetName = 'Callbacks')]
        [scriptblock] $SearchReplace,
        [Parameter(ParameterSetName = 'Callbacks')]
        [scriptblock] $BeforeUpdate,
        [Parameter(ParameterSetName = 'Callbacks')]
        [scriptblock] $AfterUpdate,
        [Parameter(ParameterSetName = 'Callbacks')]
        [string[]] $IncludeStream,
        [Parameter()]
        [switch] $RegexSearchReplace,
        [Parameter()]
        [switch] $NoCheckUrl,
        [Parameter()]
        [switch] $NoCheckChocoVersion,
        [Parameter()]
        [ValidateSet('all', '32', '64', 'none')]
        [string] $ChecksumFor = 'all',
        [Parameter()]
        [ValidateRange(1, 2147483)]
        [int] $Timeout = 100,
        [Parameter()]
        [switch] $Force,
        [Parameter()]
        [switch] $NoHostOutput,
        [Parameter()]
        [switch] $NoReadme,
        [Parameter()]
        [string] $Version,
        [Parameter()]
        [string] $GalleryPackageRootUrl
    )

    if ($PSCmdlet.ParameterSetName -eq 'Callbacks') {
        return Update-Package @PSBoundParameters
    }
    if ($Latest.ContainsKey('Streams')) {
        throw 'Multiple streams require Update-AUPackage with stream-aware callbacks.'
    }
    $context = New-AUContext -Path $Path -Options $Options
    $releaseData = Copy-AUState -Value $Latest
    $replacementData = Copy-AUState -Value $Replacements
    $getLatest = { param($Context, $Package) $releaseData }.GetNewClosure()
    $searchReplace = { param($Context, $Package) $replacementData }.GetNewClosure()
    $updateParameters = @{} + $PSBoundParameters
    foreach ($name in @('Latest', 'Replacements', 'Path', 'Options')) {
        $updateParameters.Remove($name)
    }
    $updateParameters.Context = $context
    $updateParameters.GetLatest = $getLatest
    $updateParameters.SearchReplace = $searchReplace
    if ($WhatIfPreference -and -not $updateParameters.ContainsKey('WhatIf') -and -not $Options.ContainsKey('WhatIf')) {
        $updateParameters.WhatIf = $true
    }
    Update-Package @updateParameters
}