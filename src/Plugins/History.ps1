[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Info', Justification = 'Uniform plugin invocation contract.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [ValidateRange(1, 100000)]
    [int] $Lines = 30,
    [string] $Github_UserRepo = 'chocolatey/chocolatey-coreteampackages',
    [string] $PackageSourceRootUrl,
    [string] $Path = 'Update-History.md'
)

if (-not $PackageSourceRootUrl) {
    $PackageSourceRootUrl = 'https://github.com/' + $Github_UserRepo
}
$log = @(Invoke-AUNative -Command 'git' -ArgumentList @('--no-pager', 'log', '--grep=^AU: ', '--no-merges', '--all', '--date=short', '--format=%ad%x1f%h%x1f%s'))
$dates = [ordered] @{}
foreach ($line in $log) {
    $parts = [string] $line -split [char] 31, 3
    if ($parts.Count -ne 3) {
        throw 'Unexpected git log format.'
    }
    if (-not $dates.Contains($parts[0])) {
        if ($dates.Count -eq $Lines) {
            break
        }
        $dates[$parts[0]] = @()
    }
    $description = $parts[2].Replace('[', '\[').Replace(']', '\]')
    $dates[$parts[0]] += '[{0}]({1}/commit/{2})' -f $description, $PackageSourceRootUrl.TrimEnd('/'), $parts[1]
}
$report = @('# Update History', '')
foreach ($date in $dates.Keys) {
    $report += '**{0}** {1}' -f $date, ($dates[$date] -join ' | ')
}
Write-AUText -Path $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) -Text ($report -join [Environment]::NewLine)
$Path
