function Invoke-AUPackageBatch {
    <#
    .SYNOPSIS
        Runs package update scripts in owned, bounded background jobs.
    .DESCRIPTION
        Discovers immediate package directories and runs their update.ps1
        scripts in background jobs. Each script must accept AUOptions and return
        an AUPackage result. Options contains package defaults, batch settings,
        and ordered plugin configuration. Only jobs started by this command are
        managed. WhatIf skips running scripts, jobs, pushes, and plugins.
    .PARAMETER Name
        Wildcard patterns selecting package directory names. Defaults to '*'.
    .PARAMETER Options
        Dictionary of package defaults, batch settings, and plugin dictionaries.
        Batch settings include Threads (default 10), UpdateTimeout (default 1200
        seconds), Push, PushAll, PushSource, PluginPath, BeforeEach, AfterEach,
        Script, RepeatOn, RepeatCount, RepeatSleep, IgnoreOn, and WhatIf. Plugin
        dictionaries are invoked in dictionary order unless NoPlugins is set.
    .PARAMETER Path
        Parent directory of package directories. Defaults to the current directory.
    .PARAMETER NoPlugins
        Skip configured plugins. Package update scripts still run.
    .PARAMETER PassThruInfo
        Return an AUInfo object with package results, statistics, and plugin
        results instead of returning the individual package results.
    .INPUTS
        None.
    .OUTPUTS
        System.Management.Automation.PSCustomObject. AUPackage results, or one
        AUInfo object when PassThruInfo is specified. WhatIf returns no result.
    .EXAMPLE
        $parameters = @{ Path = 'C:\packages'; Name = @('editor*'); WhatIf = $true }
        Invoke-AUPackageBatch @parameters

        Previews a batch without running its update scripts or plugins.
    .EXAMPLE
        $options = [ordered] @{ Threads = 2; Report = @{ Path = 'C:\reports\updates.md' } }
        $parameters = @{ Path = 'C:\packages'; Options = $options; PassThruInfo = $true }
        $info = Invoke-AUPackageBatch @parameters

        Runs package scripts using up to two jobs, generates a report, and
        returns run information. The scripts can modify and pack packages.
    .LINK
        Get-AUPackages
    .LINK
        Invoke-AUPlugin
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseUsingScopeModifierInNewRunspaces', '', Justification = 'All job inputs are explicitly transported through ArgumentList and param blocks.')]
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string[]] $Name = @('*'),
        [System.Collections.IDictionary] $Options = [ordered] @{},
        [string] $Path = (Get-Location).Path,
        [switch] $NoPlugins,
        [switch] $PassThruInfo
    )

    $ErrorActionPreference = 'Stop'
    if ($Options.Contains('WhatIf') -and -not $PSBoundParameters.ContainsKey('WhatIf')) {
        $WhatIfPreference = [bool] $Options['WhatIf']
    }
    $startTime = Get-Date
    $packages = @(Get-AUPackages -Name $Name -Path $Path)
    $threads = if ($Options.Contains('Threads')) {
        [int] $Options['Threads']
    }
    else {
        10
    }
    $updateTimeout = if ($Options.Contains('UpdateTimeout')) {
        [int] $Options['UpdateTimeout']
    }
    else {
        1200
    }
    if ($threads -lt 1 -or $updateTimeout -lt 1) {
        throw 'Threads and UpdateTimeout must be positive integers.'
    }
    $packageOptions = @{}
    $packageOptionNames = @(
        'NoCheckUrl', 'NoCheckChocoVersion', 'ChecksumFor', 'Timeout',
        'IncludeStream', 'Force', 'NoHostOutput', 'NoReadme', 'Version',
        'GalleryPackageRootUrl', 'RegexSearchReplace'
    )
    $batchOptionNames = @(
        'Threads', 'UpdateTimeout', 'Push', 'PushAll', 'PushSource', 'PluginPath',
        'BeforeEach', 'AfterEach', 'Script', 'RepeatOn', 'RepeatCount', 'RepeatSleep', 'IgnoreOn', 'WhatIf'
    )
    foreach ($key in $Options.Keys) {
        if ($key -in $packageOptionNames) {
            $packageOptions[$key] = $Options[$key]
        }
        elseif ($key -notin $batchOptionNames -and $Options[$key] -isnot [System.Collections.IDictionary]) {
            throw "Unknown batch option: $key"
        }
    }
    if (-not $PSCmdlet.ShouldProcess($Path, "Update $($packages.Count) packages and run configured plugins")) {
        return
    }
    if ($Options['Script']) {
        & $Options['Script'] 'START' $packages | ForEach-Object { Write-Information -MessageData $_ }
    }
    $jobs = [Collections.Generic.List[object]]::new()
    $results = [Collections.Generic.List[object]]::new()
    $index = 0
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'Chocolatey-AU.psd1'
    try {
        while ($index -lt $packages.Count -or $jobs.Count -gt 0) {
            while ($index -lt $packages.Count -and $jobs.Count -lt $threads) {
                $directory = $packages[$index]
                $job = Start-Job -ArgumentList $modulePath, $directory.FullName, $packageOptions, $Options, $VerbosePreference -ScriptBlock {
                    param($ModulePath, $PackagePath, $PackageOptions, $BatchOptions, $JobVerbosePreference)
                    $ErrorActionPreference = 'Stop'
                    Import-Module $ModulePath -Force -ErrorAction Stop -Verbose:$false
                    $VerbosePreference = $JobVerbosePreference
                    & (Get-Module Chocolatey-AU) {
                        param($PackagePath, $PackageOptions, $BatchOptions)
                        Push-Location -LiteralPath $PackagePath
                        try {
                            if ($BatchOptions['BeforeEach']) {
                                & ([scriptblock]::Create([string] $BatchOptions['BeforeEach'])) (Split-Path $PackagePath -Leaf) $BatchOptions |
                                    ForEach-Object { Write-Information -MessageData $_ }
                            }
                            $package = Invoke-AUUpdateScript -Path $PackagePath -Options $PackageOptions -BatchOptions $BatchOptions
                            if ($package.Updated -and $BatchOptions['Push']) {
                                try {
                                    $push = @{ Path = $PackagePath; All = [bool] $BatchOptions['PushAll'] }
                                    if ($BatchOptions['PushSource']) {
                                        $push['Source'] = $BatchOptions['PushSource']
                                    }
                                    $package.Result += @(Push-Package @push)
                                    $package.Pushed = $true
                                }
                                catch {
                                    $package.Error = 'Push failed: ' + $_.Exception.Message
                                    Write-Warning $package.Error
                                }
                            }
                            if ($BatchOptions['AfterEach']) {
                                & ([scriptblock]::Create([string] $BatchOptions['AfterEach'])) (Split-Path $PackagePath -Leaf) $BatchOptions |
                                    ForEach-Object { Write-Information -MessageData $_ }
                            }
                            $package
                        }
                        finally {
                            Pop-Location
                        }
                    } $PackagePath $PackageOptions $BatchOptions
                }
                $jobs.Add([pscustomobject] @{ Job = $job; Path = $directory.FullName; Started = Get-Date; Output = [Collections.Generic.List[object]]::new() })
                $index++
            }
            foreach ($entry in @($jobs.ToArray())) {
                $timedOut = ((Get-Date) - $entry.Started).TotalSeconds -gt $updateTimeout
                $jobState = $entry.Job.State
                try {
                    foreach ($item in @(Receive-Job -Job $entry.Job -ErrorAction Stop)) {
                        $entry.Output.Add($item)
                    }
                    if ($timedOut) {
                        Stop-Job -Job $entry.Job -ErrorAction Stop
                        throw "UpdateTimeout exceeded (${updateTimeout}s)."
                    }
                    if ($jobState -in @('Running', 'NotStarted')) {
                        continue
                    }
                    if ($jobState -ne 'Completed' -or $entry.Output.Count -ne 1) {
                        throw 'Package job did not return exactly one package result.'
                    }
                    $package = $entry.Output[0]
                    $package.PSObject.TypeNames.Insert(0, 'AUPackage')
                }
                catch {
                    if ($entry.Job.State -in @('Running', 'NotStarted')) {
                        Stop-Job -Job $entry.Job -ErrorAction Stop
                    }
                    $message = $_.Exception.Message
                    Write-Warning "Update failed for $($entry.Path): $message"
                    $package = [pscustomobject] @{
                        PSTypeName    = 'AUPackage'
                        Path          = $entry.Path
                        Name          = Split-Path $entry.Path -Leaf
                        NuspecVersion = ''
                        RemoteVersion = ''
                        Updated       = $false
                        Pushed        = $false
                        Ignored       = $false
                        IgnoreMessage = ''
                        Error         = $message
                        Result        = @($message)
                        Streams       = [ordered] @{}
                    }
                }
                $results.Add($package)
                Remove-Job -Job $entry.Job -Force -ErrorAction Stop
                $jobs.Remove($entry) | Out-Null
            }
            if ($jobs.Count -gt 0) {
                Start-Sleep -Milliseconds 100
            }
        }
    }
    finally {
        foreach ($entry in $jobs) {
            Stop-Job -Job $entry.Job -ErrorAction Stop
            Remove-Job -Job $entry.Job -Force -ErrorAction Stop
        }
    }
    $info = Get-AURunInfo -Result @($results.ToArray() | Sort-Object Name) -StartTime $startTime -Options $Options
    if (-not $NoPlugins) {
        foreach ($key in $Options.Keys) {
            if ($Options[$key] -isnot [System.Collections.IDictionary] -or $key -in $batchOptionNames) {
                continue
            }
            try {
                $pluginArguments = @{ Name = $key; Info = $info; Parameters = $Options[$key] }
                if ($Options['PluginPath']) {
                    $pluginArguments['PluginPath'] = $Options['PluginPath']
                }
                $info.plugin_results[$key] = @(Invoke-AUPlugin @pluginArguments)
            }
            catch {
                $info.plugin_errors[$key] = $_.Exception.Message
                Write-Error -Message "Plugin $key failed: $($_.Exception.Message)" -ErrorAction Continue
            }
        }
    }
    if ($Options['Script']) {
        & $Options['Script'] 'END' $info | ForEach-Object { Write-Information -MessageData $_ }
    }
    if ($PassThruInfo) {
        $info
    }
    else {
        $info.result.all
    }
}
