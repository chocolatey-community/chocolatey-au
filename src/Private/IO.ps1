function Resolve-AUPackagePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Root,
        [Parameter(Mandatory)]
        [string] $Path
    )

    $rootPath = [IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $fullPath = [IO.Path]::GetFullPath((Join-Path $rootPath $Path))
    if (-not $fullPath.StartsWith($rootPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Path must be inside the package directory: $Path"
    }
    $fullPath
}

function Write-AUText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text,
        [switch] $Bom
    )

    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($Bom.IsPresent))
}

function Invoke-AUNative {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Command,
        [Parameter(Mandatory)]
        [string[]] $ArgumentList
    )

    $output = & $Command @ArgumentList 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "$Command failed with exit code ${LASTEXITCODE}: $($output -join [Environment]::NewLine)"
    }
    $output
}

function Save-AUDownload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Url,
        [Parameter(Mandatory)]
        [string] $Destination,
        [hashtable] $Headers = @{},
        [ValidateRange(1, 2147483)]
        [int] $Timeout = 100
    )

    if (Test-Path -LiteralPath $Url -PathType Leaf) {
        Copy-Item -LiteralPath $Url -Destination $Destination -Force -ErrorAction Stop
        return
    }
    $uri = $null
    if (-not [uri]::TryCreate($Url, [UriKind]::Absolute, [ref] $uri) -or $uri.Scheme -notin @('http', 'https')) {
        throw "Expected an HTTP(S) URL or an existing file: $Url"
    }
    $parameters = @{
        Uri             = $uri
        OutFile         = $Destination
        Headers         = $Headers
        TimeoutSec      = $Timeout
        UseBasicParsing = $true
        ErrorAction     = 'Stop'
    }
    Invoke-WebRequest @parameters | Out-Null
}

function Test-AUDownloadUrl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Url,
        [hashtable] $Headers = @{},
        [int] $Timeout = 100
    )

    if (Test-Path -LiteralPath $Url -PathType Leaf) {
        return
    }
    $uri = $null
    if (-not [uri]::TryCreate($Url, [UriKind]::Absolute, [ref] $uri) -or $uri.Scheme -notin @('http', 'https')) {
        throw "URL syntax is invalid: $Url"
    }
    $response = Invoke-WebRequest -Uri $uri -Method Head -Headers $Headers -TimeoutSec $Timeout -UseBasicParsing -ErrorAction Stop
    if ([string] $response.Headers['Content-Type'] -like '*text/html*') {
        throw "Bad content type 'text/html': $Url"
    }
}

function Test-AUGalleryVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Uri,
        [int] $Timeout = 100
    )

    try {
        Invoke-WebRequest -Uri $Uri -Method Head -TimeoutSec $Timeout -UseBasicParsing -ErrorAction Stop | Out-Null
        return $true
    }
    catch {
        if ((Get-AUHttpStatusCode -ErrorRecord $_) -eq 404) {
            return $false
        }
        throw
    }
}

function Get-AUHttpStatusCode {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Management.Automation.ErrorRecord] $ErrorRecord
    )

    $property = $ErrorRecord.Exception.PSObject.Properties['Response']
    if ($null -ne $property -and $null -ne $property.Value) {
        $status = $property.Value.PSObject.Properties['StatusCode']
        if ($null -ne $status) {
            return [int] $status.Value
        }
    }
}
