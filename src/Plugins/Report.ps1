[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [ValidateSet('markdown', 'text')]
    [string] $Type = 'markdown',
    [string] $Path = 'Update-AUPackages.md',
    [hashtable] $Params = @{}
)

$title = if ($Params['Title']) {
    $Params['Title']
}
else {
    'Update-AUPackages'
}
$lines = [Collections.Generic.List[string]]::new()
$lines.Add($(if ($Type -eq 'markdown') {
            '# ' + $title
        }
        else {
            $title
        }))
$lines.Add('UTC: ' + $Info.startTime.ToUniversalTime().ToString('yyyy-MM-dd HH:mm'))
foreach ($statistic in $Info.stats) {
    $lines.Add($statistic)
}
if ($Params['UserMessage']) {
    $lines.Add($Params['UserMessage'])
}
$sourceRoot = if ($Params['PackageSourceRootUrl']) {
    $Params['PackageSourceRootUrl']
}
elseif ($Params['Github_UserRepo']) {
    'https://github.com/' + $Params['Github_UserRepo']
}
else {
    ''
}
$branch = if ($Params['PackageSourceBranch']) {
    $Params['PackageSourceBranch']
}
else {
    'master'
}
foreach ($section in @('pushed', 'errors', 'ignored', 'ok')) {
    $packages = @($Info.result.$section)
    if ($packages.Count -eq 0) {
        continue
    }
    $lines.Add('')
    $lines.Add($(if ($Type -eq 'markdown') {
                '## ' + $section
            }
            else {
                $section.ToUpperInvariant()
            }))
    if ($Type -eq 'markdown') {
        $lines.Add('| Package | Previous | Remote | Updated | Pushed |')
        $lines.Add('| --- | --- | --- | --- | --- |')
    }
    foreach ($package in $packages) {
        $name = $package.Name
        if ($Type -eq 'markdown' -and $sourceRoot) {
            $folder = [uri]::EscapeDataString((Split-Path $package.Path -Leaf))
            $name = '[{0}]({1}/tree/{2}/{3})' -f $name, $sourceRoot.TrimEnd('/'), [uri]::EscapeDataString($branch), $folder
        }
        if ($Type -eq 'markdown') {
            $lines.Add(('| {0} | {1} | {2} | {3} | {4} |' -f $name, $package.NuspecVersion, $package.RemoteVersion, $package.Updated, $package.Pushed))
        }
        else {
            $lines.Add(('{0}: {1} -> {2}, updated={3}, pushed={4}' -f $name, $package.NuspecVersion, $package.RemoteVersion, $package.Updated, $package.Pushed))
        }
        $details = @($package.Result)
        if ($package.Error) {
            $details += $package.Error
        }
        if ($package.IgnoreMessage) {
            $details += $package.IgnoreMessage
        }
        foreach ($detail in $details) {
            if ($Type -eq 'markdown') {
                $lines.Add('<pre>' + [Net.WebUtility]::HtmlEncode([string] $detail) + '</pre>')
            }
            else {
                $lines.Add('    ' + [string] $detail)
            }
        }
    }
}
$fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
Write-AUText -Path $fullPath -Text ($lines -join [Environment]::NewLine)
$Path
