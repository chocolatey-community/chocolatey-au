[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [Parameter(Mandatory)]
    [string] $Branch,
    [string] $BaseBranch = 'master',
    [string[]] $Assignees = @(),
    [string[]] $Reviewers = @(),
    [string[]] $TeamReviewers = @(),
    [string] $GitHubAPI = 'https://api.github.com',
    [Parameter(Mandatory)]
    [string] $ApiKey
)

if (@($Info.result.updated).Count -eq 0) {
    Write-Information 'No packages updated.'
    return
}
$repository = Get-AUGitRepository
$root = $GitHubAPI.TrimEnd('/') + '/repos/' + $repository
$headers = @{ Accept = 'application/vnd.github+json'; Authorization = 'Bearer ' + $ApiKey }
$title = [string] (Invoke-AUNative -Command 'git' -ArgumentList @('log', '-1', '--pretty=%s'))
$response = Invoke-AUJsonRequest -Uri ($root + '/pulls') -Method Post -Headers $headers -Body @{ title = $title; head = $Branch; base = $BaseBranch }
if ($Assignees.Count -gt 0) {
    Invoke-AUJsonRequest -Uri ($root + '/issues/' + $response.number + '/assignees') -Method Post -Headers $headers -Body @{ assignees = $Assignees } | Out-Null
}
if ($Reviewers.Count -gt 0 -or $TeamReviewers.Count -gt 0) {
    $body = @{ reviewers = $Reviewers; team_reviewers = $TeamReviewers }
    Invoke-AUJsonRequest -Uri ($root + '/pulls/' + $response.number + '/requested_reviewers') -Method Post -Headers $headers -Body $body | Out-Null
}
$response.html_url
