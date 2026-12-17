function Update-Package {
    <#
    .SYNOPSIS
        Updates and packs a package using explicit context and callbacks.
    .DESCRIPTION
        Callbacks receive Context and Package, in that order. GetLatest must
        return a hashtable or 'ignore'. SearchReplace must return a dictionary.
        The command compares versions, checks URLs and gallery availability,
        calculates or verifies checksums, applies replacements, and packs the
        package. Changes are rolled back when an update fails. WhatIf previews
        without running callbacks or modifying files. For data-based updates
        without callbacks, use Update-AUPackage. Update-AUPackage also accepts
        these callbacks; this command remains available for compatibility.
    .PARAMETER Context
        AUContext created for the package with New-AUContext. Options provide
        defaults unless a corresponding parameter is explicitly supplied.
    .PARAMETER GetLatest
        Scriptblock called once with Context and Package. Return exactly one
        release hashtable or the string 'ignore'. A Streams dictionary can
        provide release data for multiple named streams.
    .PARAMETER SearchReplace
        Scriptblock called with Context and Package for each updating stream.
        Return a dictionary mapping package-relative files to replacement
        dictionaries. Context.Latest contains the current stream's data.
    .PARAMETER BeforeUpdate
        Optional scriptblock called with Context and Package for each updating
        stream after checksum calculation and before README and file updates.
        Pipeline output is added to the package log.
    .PARAMETER AfterUpdate
        Optional scriptblock called with Context and Package for each updating
        stream after replacements and stream state are written, before packing.
        Pipeline output is added to the package log.
    .PARAMETER RegexSearchReplace
        Interpret all replacement keys as regular expressions for legacy scripts.
        Otherwise plain variable names update PowerShell assignments, and text
        patterns may be prefixed with regex:.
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
    .PARAMETER IncludeStream
        Stream names to process as an array or comma-separated strings. Unknown
        names cause an error. When forcing, only one stream may be selected.
    .PARAMETER Force
        Update even if the remote version is not newer and skip the gallery check.
        Without an explicit IncludeStream, only the newest stream is forced.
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
        update status, versions, log messages, and stream information.
    .EXAMPLE
        $contextParameters = @{ Path = 'C:\packages\example' }
        $context = New-AUContext @contextParameters
        $parameters = @{
            Context = $context
            GetLatest = { param([Parameter()] $Context, [Parameter()] $Package) @{ Version = '1.2.3' } }
            SearchReplace = { param([Parameter()] $Context, [Parameter()] $Package) @{} }
            WhatIf = $true
        }
        Update-Package @parameters

        Previews a callback-based update without executing either callback.
    .LINK
        New-AUContext
    .LINK
        Update-AUPackage
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object] $Context,
        [Parameter(Mandatory)]
        [scriptblock] $GetLatest,
        [Parameter(Mandatory)]
        [scriptblock] $SearchReplace,
        [scriptblock] $BeforeUpdate,
        [scriptblock] $AfterUpdate,
        [switch] $RegexSearchReplace,
        [switch] $NoCheckUrl,
        [switch] $NoCheckChocoVersion,
        [ValidateSet('all', '32', '64', 'none')]
        [string] $ChecksumFor = 'all',
        [ValidateRange(1, 2147483)]
        [int] $Timeout = 100,
        [string[]] $IncludeStream,
        [switch] $Force,
        [switch] $NoHostOutput,
        [switch] $NoReadme,
        [string] $Version,
        [string] $GalleryPackageRootUrl = 'https://community.chocolatey.org/packages'
    )

    $ErrorActionPreference = 'Stop'
    $optionNames = @(
        'NoCheckUrl', 'NoCheckChocoVersion', 'ChecksumFor', 'Timeout',
        'IncludeStream', 'Force', 'NoHostOutput', 'NoReadme', 'Version',
        'GalleryPackageRootUrl', 'RegexSearchReplace'
    )
    foreach ($name in $Context.Options.Keys) {
        if ($name -eq 'WhatIf') {
            if (-not $PSBoundParameters.ContainsKey('WhatIf')) {
                $WhatIfPreference = [bool] $Context.Options[$name]
            }
        }
        elseif ($name -notin $optionNames) {
            throw "Unknown package option: $name"
        }
        elseif (-not $PSBoundParameters.ContainsKey($name)) {
            Set-Variable -Name $name -Value $Context.Options[$name] -Scope Local -WhatIf:$false -Confirm:$false
        }
    }
    if ($ChecksumFor -notin @('all', '32', '64', 'none') -or $Timeout -lt 1 -or $Timeout -gt 2147483) {
        throw 'Invalid ChecksumFor or Timeout in context options.'
    }
    $package = Get-AUPackageResult -Path $Context.Path
    if (-not $PSCmdlet.ShouldProcess($Context.Path, 'Run update callbacks and pack package')) {
        return $package
    }
    $Context.Options['Timeout'] = $Timeout
    Push-Location -LiteralPath $Context.Path
    try {
        if (-not $Context.Latest.ContainsKey('PackageName')) {
            $Context.Latest['PackageName'] = $package.Name
        }
        Write-AUPackageLog -Package $package -Message 'Checking latest version' -NoHostOutput:$NoHostOutput
        $response = & $GetLatest $Context $package
        if ($response -is [string] -and $response -eq 'ignore') {
            $package.Ignored = $true
            $package.IgnoreMessage = 'GetLatest returned ignore'
            return $package
        }
        if ($response -isnot [hashtable]) {
            throw 'GetLatest must return exactly one hashtable or ignore.'
        }
        $common = Copy-AUState -Value $Context.Latest
        foreach ($key in $response.Keys) {
            if ($key -ne 'Streams') {
                $common[$key] = $response[$key]
            }
        }
        $streamNames = @('')
        $hasStreams = $response.ContainsKey('Streams')
        if ($hasStreams) {
            if ($response.Streams -isnot [System.Collections.IDictionary] -or $response.Streams.Count -eq 0) {
                throw 'Streams must be a non-empty dictionary.'
            }
            $streamNames = @($response.Streams.Keys)
            if ($response.Streams -is [hashtable]) {
                $streamNames = @($streamNames | Sort-Object -Descending)
            }
            if ($IncludeStream) {
                $IncludeStream = @($IncludeStream | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() })
                foreach ($stream in $IncludeStream) {
                    if ($stream -notin $streamNames) {
                        throw "Unknown stream: $stream"
                    }
                }
                $streamNames = @($streamNames | Where-Object { $_ -in $IncludeStream })
            }
            elseif ($Force) {
                $streamNames = @($streamNames[0])
            }
            if ($Force -and $streamNames.Count -ne 1) {
                throw 'A single stream must be included when forcing package update.'
            }
            [array]::Reverse($streamNames)
        }
        foreach ($stream in $streamNames) {
            $latest = Copy-AUState -Value $common
            $oldVersion = $package.NuspecVersion
            if ($hasStreams) {
                Write-AUPackageLog -Package $package -Message "Stream: $stream" -NoHostOutput:$NoHostOutput
                $streamData = $response.Streams[$stream]
                if ($streamData -eq 'ignore' -or $package.StreamVersions[$stream] -eq 'ignore') {
                    continue
                }
                if ($streamData -isnot [hashtable]) {
                    throw "Stream $stream must return a hashtable or ignore."
                }
                foreach ($key in $streamData.Keys) {
                    $latest[$key] = $streamData[$key]
                }
                $latest['Stream'] = $stream
                $oldVersion = if ($package.StreamVersions.Contains($stream)) {
                    $package.StreamVersions[$stream]
                }
                else {
                    '0.0'
                }
            }
            if ($latest.ContainsKey('NuspecVersion')) {
                $oldVersion = [string] $latest.NuspecVersion
            }
            try {
                ConvertTo-AUVersionData -Version $oldVersion | Out-Null
            }
            catch [ArgumentException] {
                Write-Warning "Invalid stored version '$oldVersion' for $($package.Name) stream '$stream'; using 0.0."
                $oldVersion = '0.0'
            }
            $latest['NuspecVersion'] = $oldVersion
            $package.NuspecVersion = $oldVersion
            if (-not $latest['Version']) {
                throw 'GetLatest must provide Version for each update.'
            }
            $remoteVersion = (ConvertTo-AUVersionData -Version $latest.Version).Text
            $comparison = Compare-AUVersion -Left $remoteVersion -Right $oldVersion
            Write-AUPackageLog -Package $package -Message "nuspec version: $oldVersion" -NoHostOutput:$NoHostOutput
            Write-AUPackageLog -Package $package -Message "remote version: $remoteVersion" -NoHostOutput:$NoHostOutput
            $updated = $false
            $shouldUpdate = $comparison -gt 0 -or $Force
            if ($Force -and $comparison -le 0) {
                Write-AUPackageLog -Package $package -Message 'No new version found, but update is forced' -NoHostOutput:$NoHostOutput
                if ($Version) {
                    $remoteVersion = (ConvertTo-AUVersionData -Version $Version).Text
                }
                else {
                    $parsed = ConvertTo-AUVersionData -Version $oldVersion
                    $revisionDate = [datetime]::MinValue
                    $isDate = [datetime]::TryParseExact(
                        $parsed.Number.Revision.ToString(), 'yyyyMMdd',
                        [Globalization.CultureInfo]::InvariantCulture,
                        [Globalization.DateTimeStyles]::None, [ref] $revisionDate
                    )
                    if ($parsed.Number.Revision -eq -1 -or $isDate) {
                        $build = [Math]::Max(0, $parsed.Number.Build)
                        $remoteVersion = '{0}.{1}.{2}.{3}' -f $parsed.Number.Major, $parsed.Number.Minor, $build, (Get-Date -Format 'yyyyMMdd')
                        if ($parsed.Prerelease) {
                            $remoteVersion += '-' + $parsed.Prerelease
                        }
                        if ($parsed.Metadata) {
                            $remoteVersion += '+' + $parsed.Metadata
                        }
                    }
                }
            }
            $latest['Version'] = $remoteVersion
            $Context.Latest = $latest
            $package.Latest = $latest
            $package.RemoteVersion = $remoteVersion
            $headers = @{}
            if ($latest.ContainsKey('Options') -and $latest.Options.ContainsKey('Headers')) {
                $headers = $latest.Options.Headers
            }
            if (-not $NoCheckUrl) {
                foreach ($key in @($latest.Keys | Where-Object { $_ -match '^URL(?:32|64)?$' })) {
                    Test-AUDownloadUrl -Url $latest[$key] -Headers $headers -Timeout $Timeout
                }
            }
            if ($shouldUpdate -and -not $NoCheckChocoVersion -and -not $Force) {
                $galleryUri = '{0}/{1}/{2}' -f $GalleryPackageRootUrl.TrimEnd('/'), [uri]::EscapeDataString($latest.PackageName), [uri]::EscapeDataString($remoteVersion)
                if (Test-AUGalleryVersion -Uri $galleryUri -Timeout $Timeout) {
                    Write-AUPackageLog -Package $package -Message 'Version already exists in the Chocolatey community feed' -NoHostOutput:$NoHostOutput
                    $shouldUpdate = $false
                }
            }
            if ($shouldUpdate) {
                Write-AUPackageLog -Package $package -Message 'New version is available' -NoHostOutput:$NoHostOutput
                $snapshot = New-AUPackageSnapshot -Path $Context.Path
                try {
                    if ($ChecksumFor -ne 'none') {
                        if ($latest['URL'] -and -not $latest['URL32'] -and -not $latest['URL64']) {
                            throw 'Automatic checksums require URL32 or URL64. Map the installer URL explicitly or use ChecksumFor none.'
                        }
                        $architectures = if ($ChecksumFor -eq 'all') {
                            @('32', '64')
                        }
                        else {
                            @($ChecksumFor)
                        }
                        foreach ($architecture in $architectures) {
                            $url = $latest['URL' + $architecture]
                            if (-not $url) {
                                continue
                            }
                            Write-AUPackageLog -Package $package -Message "Calculating $architecture-bit checksum" -NoHostOutput:$NoHostOutput
                            $algorithm = if ($latest['ChecksumType' + $architecture]) {
                                $latest['ChecksumType' + $architecture]
                            }
                            else {
                                'SHA256'
                            }
                            $hash = Get-RemoteChecksum -Url $url -Algorithm $algorithm -Headers $headers -Timeout $Timeout
                            $expected = $latest['Checksum' + $architecture]
                            if ($expected -and $expected -ne $hash) {
                                throw "Hash for $architecture bit version mismatch: actual = '$hash', expected = '$expected'"
                            }
                            $latest['Checksum' + $architecture] = $hash
                            $latest['ChecksumType' + $architecture] = $algorithm.ToLowerInvariant()
                        }
                    }
                    $package.RemoteVersion = $remoteVersion
                    if ($BeforeUpdate) {
                        & $BeforeUpdate $Context $package | ForEach-Object {
                            Write-AUPackageLog -Package $package -Message ([string] $_) -NoHostOutput:$NoHostOutput
                        }
                    }
                    if (-not $NoReadme -and (Test-Path -LiteralPath (Join-Path $Context.Path 'README.md'))) {
                        Set-DescriptionFromReadme -Package $package -SkipFirst 2
                    }
                    Update-AUPackageFile -Context $Context -Package $package -SearchReplace $SearchReplace -RegexSearchReplace:$RegexSearchReplace
                    if ($hasStreams) {
                        $package.StreamVersions[$stream] = $remoteVersion
                        Write-AUText -Path $package.StreamsPath -Text ($package.StreamVersions | ConvertTo-Json)
                    }
                    if ($AfterUpdate) {
                        & $AfterUpdate $Context $package | ForEach-Object {
                            Write-AUPackageLog -Package $package -Message ([string] $_) -NoHostOutput:$NoHostOutput
                        }
                    }
                    $packOutput = Invoke-AUNative -Command 'choco' -ArgumentList @('pack', $package.NuspecPath, '--limit-output')
                    foreach ($line in $packOutput) {
                        Write-AUPackageLog -Package $package -Message ([string] $line) -NoHostOutput:$NoHostOutput
                    }
                    $package.Name = [string] $latest.PackageName
                    $package.Updated = $true
                    $updated = $true
                }
                catch {
                    Restore-AUPackageSnapshot -Snapshot $snapshot
                    throw
                }
                finally {
                    Remove-Item -LiteralPath $snapshot.Backup -Recurse -Force -ErrorAction Stop
                }
            }
            else {
                Write-AUPackageLog -Package $package -Message 'No new version found' -NoHostOutput:$NoHostOutput
            }
            if ($hasStreams) {
                $package.Streams[$stream] = @{
                    Name          = $package.Name
                    Path          = $package.Path
                    Updated       = $updated
                    NuspecVersion = $oldVersion
                    RemoteVersion = $remoteVersion
                }
            }
        }
        if ($hasStreams -and $package.Updated) {
            $lastUpdated = @($package.Streams.Values | Where-Object { $_.Updated })[-1]
            $package.RemoteVersion = $lastUpdated.RemoteVersion
            $package.NuspecVersion = $lastUpdated.NuspecVersion
        }
        if ($package.Updated) {
            Write-AUPackageLog -Package $package -Message 'Package updated' -NoHostOutput:$NoHostOutput
        }
        $package
    }
    finally {
        Pop-Location
    }
}
