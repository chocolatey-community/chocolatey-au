function Get-LatestVersion {
    <#
    .SYNOPSIS
        Builds release information from supplied values or a GitHub release.
    .DESCRIPTION
        Returns Version, selected URL fields, and calculated checksums in a
        hashtable from supplied values or the latest GitHub release. GitHub
        asset patterns must match exactly one release asset. Calculates hashes
        by downloading selected installers unless ChecksumFor is none. ApiHeaders
        are sent only to GitHub; Headers are used for installer downloads.
        This command performs its network and download work when called, even
        when a later update command is run with WhatIf.
    .PARAMETER Version
        Chocolatey-compatible version for the supplied-values parameter set.
    .PARAMETER Latest
        Existing release hashtable to normalize and enrich with checksums. Other
        fields are retained. Existing checksums are verified when calculated.
    .PARAMETER Url32
        32-bit installer URL or existing local file for the supplied-values set.
    .PARAMETER Url64
        64-bit installer URL or existing local file for the supplied-values set.
    .PARAMETER Repository
        GitHub repository in owner/name form. Queries its latest release.
    .PARAMETER Asset32
        Wildcard matching exactly one 32-bit release asset in the repository.
    .PARAMETER Asset64
        Wildcard matching exactly one 64-bit release asset in the repository.
    .PARAMETER ChecksumFor
        Architectures to hash: all, 32, 64, or none. Defaults to all.
    .PARAMETER Algorithm
        Hash algorithm: MD5, SHA1, SHA256, SHA384, or SHA512. Defaults to SHA256.
    .PARAMETER Headers
        Installer download headers, also included in the returned Options.Headers
        for subsequent checks. Protect credentials stored in this hashtable.
    .PARAMETER ApiHeaders
        GitHub API request headers. These are not included in the returned data
        and are not sent as installer download headers.
    .PARAMETER NoHostOutput
        Suppress the command's displayed release lookup and checksum messages.
    .PARAMETER Timeout
        Timeout for API and installer requests in seconds. Defaults to 100.
        Valid values are 1 through 2147483.
    .INPUTS
        None.
    .OUTPUTS
        System.Collections.Hashtable. Includes Version, available URL32/URL64,
        and calculated Checksum32/Checksum64 and ChecksumType32/ChecksumType64.
    .EXAMPLE
        $parameters = @{ Repository = 'owner/project'; Asset64 = '*-x64.msi' }
        $latest = Get-LatestVersion @parameters

        Fetches the latest GitHub release, selects one matching x64 MSI, and
        downloads it to calculate its SHA256 checksum.
    .EXAMPLE
        $parameters = @{ Version = '1.2.3'; Url64 = 'C:\downloads\app.exe' }
        $latest = Get-LatestVersion @parameters

        Builds release data and calculates a checksum from a local file.
    .LINK
        Update-AUPackage
    #>
    [CmdletBinding(DefaultParameterSetName = 'Values')]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Data')]
        [hashtable] $Latest,
        [Parameter(Mandatory, ParameterSetName = 'Values')]
        [string] $Version,
        [Parameter(ParameterSetName = 'Values')]
        [string] $Url32,
        [Parameter(ParameterSetName = 'Values')]
        [string] $Url64,
        [Parameter(Mandatory, ParameterSetName = 'GitHub')]
        [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')]
        [string] $Repository,
        [Parameter(ParameterSetName = 'GitHub')]
        [string] $Asset32,
        [Parameter(ParameterSetName = 'GitHub')]
        [string] $Asset64,
        [Parameter()]
        [ValidateSet('all', '32', '64', 'none')]
        [string] $ChecksumFor = 'all',
        [Parameter()]
        [ValidateSet('MD5', 'SHA1', 'SHA256', 'SHA384', 'SHA512')]
        [string] $Algorithm = 'SHA256',
        [Parameter()]
        [hashtable] $Headers = @{},
        [Parameter()]
        [hashtable] $ApiHeaders = @{},
        [Parameter()]
        [switch] $NoHostOutput,
        [Parameter()]
        [ValidateRange(1, 2147483)]
        [int] $Timeout = 100
    )

    if ($PSCmdlet.ParameterSetName -eq 'GitHub') {
        $requestHeaders = @{ 'User-Agent' = 'Chocolatey-AU' }
        foreach ($name in $ApiHeaders.Keys) {
            $requestHeaders[$name] = $ApiHeaders[$name]
        }
        $request = @{
            Uri             = "https://api.github.com/repos/$Repository/releases/latest"
            Headers         = $requestHeaders
            TimeoutSec      = $Timeout
            UseBasicParsing = $true
            ErrorAction     = 'Stop'
        }
        if (-not $NoHostOutput) {
            Write-Information -MessageData "Fetching latest release for $Repository" -InformationAction Continue
        }
        $release = Invoke-RestMethod @request
        $Version = [string] $release.tag_name -replace '^v', ''
        foreach ($architecture in @('32', '64')) {
            $pattern = if ($architecture -eq '32') { $Asset32 } else { $Asset64 }
            if (-not $pattern) {
                continue
            }
            $assets = @($release.assets | Where-Object { $_.name -like $pattern })
            if ($assets.Count -ne 1 -or -not $assets[0].browser_download_url) {
                throw "Expected exactly one $architecture-bit release asset matching '$pattern'; found $($assets.Count)."
            }
            Set-Variable -Name ('Url' + $architecture) -Value ([string] $assets[0].browser_download_url) -WhatIf:$false -Confirm:$false
        }
    }
    $releaseData = if ($PSCmdlet.ParameterSetName -eq 'Data') {
        if ($Latest.ContainsKey('Streams')) {
            throw 'Multiple streams require manual migration.'
        }
        $Version = [string] $Latest['Version']
        $Url32 = [string] $Latest['URL32']
        $Url64 = [string] $Latest['URL64']
        if (-not $PSBoundParameters.ContainsKey('Headers') -and $Latest['Options'] -is [System.Collections.IDictionary] -and $Latest['Options']['Headers']) {
            $Headers = $Latest['Options']['Headers']
        }
        Copy-AUState -Value $Latest
    }
    else {
        @{}
    }
    $releaseData['Version'] = (ConvertTo-AUVersionData -Version $Version).Text
    if ($Headers.Count -gt 0) {
        if ($releaseData['Options'] -isnot [System.Collections.IDictionary]) {
            $releaseData['Options'] = @{}
        }
        $releaseData['Options']['Headers'] = $Headers.Clone()
    }
    foreach ($architecture in @('32', '64')) {
        $url = if ($architecture -eq '32') { $Url32 } else { $Url64 }
        if (-not $url) {
            continue
        }
        $releaseData['URL' + $architecture] = $url
        if ($ChecksumFor -in @('all', $architecture)) {
            if (-not $NoHostOutput) {
                Write-Information -MessageData "Calculating $architecture-bit checksum" -InformationAction Continue
            }
            $hashAlgorithm = if (-not $PSBoundParameters.ContainsKey('Algorithm') -and $releaseData['ChecksumType' + $architecture]) {
                $releaseData['ChecksumType' + $architecture]
            }
            else {
                $Algorithm
            }
            $checksumParameters = @{ Url = $url; Algorithm = $hashAlgorithm; Headers = $Headers; Timeout = $Timeout }
            $hash = Get-RemoteChecksum @checksumParameters
            $expected = $releaseData['Checksum' + $architecture]
            if ($expected -and $expected -ne $hash) {
                throw "Hash for $architecture bit version mismatch: actual = '$hash', expected = '$expected'"
            }
            $releaseData['Checksum' + $architecture] = $hash
            $releaseData['ChecksumType' + $architecture] = $hashAlgorithm.ToLowerInvariant()
        }
    }
    $releaseData
}