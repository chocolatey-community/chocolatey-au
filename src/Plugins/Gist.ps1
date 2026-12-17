[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Info', Justification = 'Uniform plugin invocation contract.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [string] $Id,
    [string] $ApiKey,
    [Parameter(Mandatory)]
    [string[]] $Path,
    [string] $Description = 'Update-AUPackages Report #powershell #chocolatey',
    [string] $GitHubAPI = 'https://api.github.com',
    [bool] $PublicGist = $true
)

$gist = @{ description = $Description; public = $PublicGist; files = @{} }
foreach ($file in Get-ChildItem -Path $Path -File -ErrorAction Stop) {
    $gist.files[$file.Name] = @{ content = [IO.File]::ReadAllText($file.FullName) }
}
if ($gist.files.Count -eq 0) {
    throw 'No gist files were found.'
}
$headers = @{ Accept = 'application/vnd.github+json' }
if ($ApiKey) {
    $headers['Authorization'] = 'Bearer ' + $ApiKey
}
$uri = $GitHubAPI.TrimEnd('/') + '/gists'
$method = 'Post'
if ($Id) {
    $uri += '/' + [uri]::EscapeDataString($Id)
    $method = 'Patch'
}
$response = Invoke-AUJsonRequest -Uri $uri -Method $method -Headers $headers -Body $gist
$response.html_url
