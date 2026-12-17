[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [Parameter(Mandatory)]
    [string] $WebHookUrl,
    [string] $MessageFormat = '[Update Status: {0} packages. {1} updated, {2} published, {3} failed]({4})'
)

$gistUrl = if ($Info.plugin_results.ContainsKey('Gist')) {
    @($Info.plugin_results.Gist)[-1]
}
else {
    ''
}
$body = @{ message = $MessageFormat -f @($Info.result.all).Count, $Info.updated, $Info.pushed, $Info.error_count.total, $gistUrl }
if ($Info.error_count.total -gt 0) {
    $body['level'] = 'error'
}
Invoke-RestMethod -Uri $WebHookUrl -Method Post -Body $body -UseBasicParsing -ErrorAction Stop
