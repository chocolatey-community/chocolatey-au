function Get-RemoteFiles {
    <#
    .SYNOPSIS
        Embeds installers and stores their filenames and checksums in Context.Latest.
    .DESCRIPTION
        Downloads the URL32 and URL64 values from Context.Latest into the package
        tools directory. It records FileName, Checksum, and ChecksumType fields
        for each architecture. Uses Context.Options.Timeout and any download
        headers in Context.Latest.Options.Headers. Supports WhatIf.
    .PARAMETER Context
        AU context containing the package path and installer URLs.
    .PARAMETER Purge
        Remove existing files in tools with the same extension before downloading.
        This can delete unrelated files with that extension.
    .PARAMETER NoSuffix
        Omit the default _x32 or _x64 filename suffix. Avoid using this when
        both installers would resolve to the same filename.
    .PARAMETER FileNameBase
        Override the filename without its extension and architecture suffix.
    .PARAMETER FileNameSkip
        Number of URL path components to skip when selecting the filename.
        Defaults to 0; valid values are 0 through 100.
    .PARAMETER Algorithm
        Hash algorithm: MD5, SHA1, SHA256, SHA384, or SHA512. Defaults to SHA256.
    .INPUTS
        None.
    .OUTPUTS
        None. Results are stored in Context.Latest and files under tools.
    .EXAMPLE
        $contextParameters = @{ Path = 'C:\packages\example'; Latest = @{ URL64 = 'https://example.test/app.exe' } }
        $context = New-AUContext @contextParameters
        $downloadParameters = @{ Context = $context; WhatIf = $true }
        Get-RemoteFiles @downloadParameters

        Previews embedding the 64-bit installer without downloading it.
    .LINK
        New-AUContext
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Preserves the existing public command name.')]
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [object] $Context,
        [switch] $Purge,
        [switch] $NoSuffix,
        [string] $FileNameBase,
        [ValidateRange(0, 100)]
        [int] $FileNameSkip = 0,
        [ValidateSet('MD5', 'SHA1', 'SHA256', 'SHA384', 'SHA512')]
        [string] $Algorithm = 'SHA256'
    )

    $latest = $Context.Latest
    $tools = Join-Path $Context.Path 'tools'
    $timeout = if ($Context.Options.ContainsKey('Timeout')) {
        $Context.Options.Timeout
    }
    else {
        100
    }
    $headers = @{}
    if ($latest.ContainsKey('Options') -and $latest.Options.ContainsKey('Headers')) {
        $headers = $latest.Options.Headers
    }
    $purged = @{}
    foreach ($architecture in @('32', '64')) {
        $url = $latest['URL' + $architecture]
        if (-not $url) {
            continue
        }
        $urlPath = if (Test-Path -LiteralPath $url -PathType Leaf) {
            $url
        }
        else {
            ([uri] $url).AbsolutePath
        }
        $parts = $urlPath -split '[/\\]'
        if ($FileNameSkip -ge $parts.Count) {
            throw 'FileNameSkip exceeds the number of URL path components.'
        }
        $remoteName = [uri]::UnescapeDataString($parts[$parts.Count - 1 - $FileNameSkip])
        $extension = if ($latest['FileType']) {
            '.' + $latest.FileType.TrimStart('.')
        }
        else {
            [IO.Path]::GetExtension($remoteName)
        }
        if ($extension -notmatch '^\.[a-zA-Z0-9]+$') {
            throw "Unknown or unsafe file type: $extension"
        }
        $base = if ($FileNameBase) {
            $FileNameBase
        }
        else {
            [IO.Path]::GetFileNameWithoutExtension($remoteName)
        }
        if ([string]::IsNullOrWhiteSpace($base) -or $base.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
            throw "Invalid installer filename: $base"
        }
        $suffix = if ($NoSuffix) {
            ''
        }
        else {
            '_x' + $architecture
        }
        $name = $base + $suffix + $extension
        $destination = Resolve-AUPackagePath -Root $Context.Path -Path (Join-Path 'tools' $name)
        if (-not $PSCmdlet.ShouldProcess($destination, 'Download installer and calculate checksum')) {
            continue
        }
        New-Item -Path $tools -ItemType Directory -Force -ErrorAction Stop | Out-Null
        if ($Purge -and -not $purged.ContainsKey($extension)) {
            Get-ChildItem -LiteralPath $tools -File -Filter ('*' + $extension) -ErrorAction Stop |
                Remove-Item -Force -ErrorAction Stop
            $purged[$extension] = $true
        }
        Save-AUDownload -Url $url -Destination $destination -Headers $headers -Timeout $timeout
        $latest['Checksum' + $architecture] = (Get-FileHash -LiteralPath $destination -Algorithm $Algorithm -ErrorAction Stop).Hash.ToLowerInvariant()
        $latest['ChecksumType' + $architecture] = $Algorithm.ToLowerInvariant()
        $latest['FileName' + $architecture] = $name
    }
}
