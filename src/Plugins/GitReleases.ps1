[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [Parameter(Mandatory)]
    [string] $ApiToken,
    [ValidateSet('date', 'package')]
    [string] $ReleaseType = 'package',
    [string] $ReleaseHeader,
    [string] $ReleaseDescription,
    [string] $DateFormat = '{0:yyyy-MM-dd}',
    [switch] $Force,
    [string] $Branch = 'master'
)

$packages = @(if ($Force) {
        $Info.result.updated
    }
    else {
        $Info.result.pushed
    })
if ($packages.Count -eq 0) {
    Write-Information 'No packages to release.'
    return
}
$repository = Get-AUGitRepository
$headers = @{ Authorization = 'Bearer ' + $ApiToken; Accept = 'application/vnd.github+json' }
$root = 'https://api.github.com/repos/' + $repository + '/releases'
$date = $DateFormat -f (Get-Date)
if (-not $ReleaseHeader) {
    $ReleaseHeader = if ($ReleaseType -eq 'date') {
        'Packages updated on <date>'
    }
    else {
        '<PackageName> <RemoteVersion>'
    }
}
if (-not $ReleaseDescription) {
    $ReleaseDescription = '<PackageName> updated from <NuspecVersion> to <RemoteVersion> on <date>'
}
$artifacts = @(
    foreach ($package in $packages) {
        if ($package.Streams.Count -gt 0) {
            $package.Streams.Values | Where-Object { $_.Updated }
        }
        else {
            $package
        }
    }
)
foreach ($artifact in $artifacts) {
    $tag = if ($ReleaseType -eq 'date') {
        $date
    }
    else {
        $artifact.Name + '-' + $artifact.RemoteVersion
    }
    $uri = $root + '/tags/' + [uri]::EscapeDataString($tag)
    try {
        $release = Invoke-AUJsonRequest -Uri $uri -Headers $headers
    }
    catch {
        if ((Get-AUHttpStatusCode -ErrorRecord $_) -ne 404) {
            throw
        }
        $name = $ReleaseHeader
        $description = $ReleaseDescription
        $substitutions = @{
            '<date>'          = $date
            '<PackageName>'   = $artifact.Name
            '<RemoteVersion>' = $artifact.RemoteVersion
            '<NuspecVersion>' = $artifact.NuspecVersion
        }
        foreach ($placeholder in $substitutions.Keys) {
            $name = $name.Replace($placeholder, $substitutions[$placeholder])
            $description = $description.Replace($placeholder, $substitutions[$placeholder])
        }
        $body = @{ tag_name = $tag; target_commitish = $Branch; name = $name; body = $description; draft = $false; prerelease = $false }
        $release = Invoke-AUJsonRequest -Uri $root -Method Post -Headers $headers -Body $body
    }
    $filename = '{0}.{1}.nupkg' -f $artifact.Name, $artifact.RemoteVersion
    $file = Get-Item -LiteralPath (Join-Path $artifact.Path $filename) -ErrorAction Stop
    foreach ($asset in @($release.assets | Where-Object name -EQ $filename)) {
        Invoke-AUJsonRequest -Uri $asset.url -Method Delete -Headers $headers | Out-Null
    }
    $uploadUri = ($release.upload_url -replace '\{.*\}$', '') + '?name=' + [uri]::EscapeDataString($filename)
    $parameters = @{
        Uri             = $uploadUri
        Method          = 'Post'
        Headers         = $headers
        ContentType     = 'application/zip'
        InFile          = $file.FullName
        UseBasicParsing = $true
        ErrorAction     = 'Stop'
    }
    Invoke-RestMethod @parameters | Out-Null
    $release.html_url
}
