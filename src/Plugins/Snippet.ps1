[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Info', Justification = 'Uniform plugin invocation contract.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [Parameter(Mandatory)]
    [string] $Id,
    [Parameter(Mandatory)]
    [string] $ApiToken,
    [Parameter(Mandatory)]
    [string[]] $Path,
    [string] $FileName = 'Update-AUPackages.md',
    [string] $Domain = 'gitlab.com'
)

$files = @(Get-ChildItem -Path $Path -File -ErrorAction Stop)
if ($files.Count -ne 1) {
    throw 'Snippet requires exactly one input file.'
}
$body = @{
    files = @(@{ action = 'update'; file_path = $FileName; content = [IO.File]::ReadAllText($files[0].FullName) })
}
$uri = 'https://{0}/api/v4/snippets/{1}' -f $Domain, [uri]::EscapeDataString($Id)
Invoke-AUJsonRequest -Uri $uri -Method Put -Headers @{ 'PRIVATE-TOKEN' = $ApiToken } -Body $body | Out-Null
'https://{0}/-/snippets/{1}' -f $Domain, $Id
