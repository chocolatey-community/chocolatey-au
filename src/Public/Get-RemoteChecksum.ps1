function Get-RemoteChecksum {
    <#
    .SYNOPSIS
        Downloads a URL or reads a local file and returns a lowercase checksum.
    .DESCRIPTION
        Downloads an HTTP or HTTPS resource, or copies an existing local file,
        to a temporary file and hashes it. The temporary file is removed after
        success or failure. This command does not run the downloaded file.
    .PARAMETER Url
        HTTP or HTTPS download URL, or path to an existing local file.
    .PARAMETER Algorithm
        Hash algorithm: MD5, SHA1, SHA256, SHA384, or SHA512. Defaults to SHA256.
    .PARAMETER Headers
        HTTP request headers. Defaults to an empty hashtable.
    .PARAMETER Timeout
        Download timeout in seconds, from 1 through 2147483. Defaults to 100.
    .INPUTS
        None.
    .OUTPUTS
        System.String. The lowercase hexadecimal checksum.
    .EXAMPLE
        $parameters = @{ Url = 'https://example.test/app.exe'; Algorithm = 'SHA256' }
        Get-RemoteChecksum @parameters

        Downloads and hashes the installer without executing it.
    .LINK
        Get-LatestVersion
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Url,
        [ValidateSet('MD5', 'SHA1', 'SHA256', 'SHA384', 'SHA512')]
        [string] $Algorithm = 'SHA256',
        [hashtable] $Headers = @{},
        [ValidateRange(1, 2147483)]
        [int] $Timeout = 100
    )

    $temporaryFile = [IO.Path]::GetTempFileName()
    try {
        Save-AUDownload -Url $Url -Destination $temporaryFile -Headers $Headers -Timeout $Timeout
        (Get-FileHash -LiteralPath $temporaryFile -Algorithm $Algorithm -ErrorAction Stop).Hash.ToLowerInvariant()
    }
    finally {
        Remove-Item -LiteralPath $temporaryFile -Force -ErrorAction Stop
    }
}
