function Invoke-AUUpdateScript {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,
        [hashtable] $Options = @{},
        [System.Collections.IDictionary] $BatchOptions = @{}
    )

    $scriptPath = Join-Path $Path 'update.ps1'
    $command = Get-Command -Name $scriptPath -ErrorAction Stop
    if (-not $command.Parameters.ContainsKey('AUOptions')) {
        throw "Migrate $scriptPath with ConvertTo-AUUpdateScript before running batch updates."
    }
    $repeatCount = if ($BatchOptions.Contains('RepeatCount')) {
        [int] $BatchOptions['RepeatCount']
    }
    else {
        1
    }
    if ($repeatCount -lt 0) {
        throw 'RepeatCount cannot be negative.'
    }
    for ($attempt = 0; $attempt -le $repeatCount; $attempt++) {
        try {
            $output = @(& $scriptPath -AUOptions $Options)
            if ($output.Count -eq 0 -or $output[-1].PSObject.TypeNames -notcontains 'AUPackage') {
                throw "$scriptPath must return an AUPackage result."
            }
            return $output[-1]
        }
        catch {
            $message = $_.Exception.Message
            $repeat = @($BatchOptions['RepeatOn'] | Where-Object { $message -like "*$_*" }).Count -gt 0
            if ($repeat -and $attempt -lt $repeatCount) {
                Write-Warning "Retrying ${scriptPath}: $message"
                if ($BatchOptions['RepeatSleep']) {
                    Start-Sleep -Seconds $BatchOptions['RepeatSleep']
                }
                continue
            }
            $ignore = @($BatchOptions['IgnoreOn'] | Where-Object { $message -like "*$_*" }).Count -gt 0
            if ($ignore) {
                Write-Warning "Ignoring ${scriptPath}: $message"
                $package = Get-AUPackageResult -Path $Path
                $package.Ignored = $true
                $package.IgnoreMessage = $message
                return $package
            }
            throw
        }
    }
}

function Get-AURunInfo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Result,
        [Parameter(Mandatory)]
        [datetime] $StartTime,
        [Parameter(Mandatory)]
        [System.Collections.IDictionary] $Options
    )

    $errors = @($Result | Where-Object { $_.Error })
    $updated = @($Result | Where-Object Updated)
    $pushed = @($Result | Where-Object Pushed)
    $ignored = @($Result | Where-Object Ignored)
    $minutes = ((Get-Date) - $StartTime).TotalMinutes.ToString('0.##', [Globalization.CultureInfo]::InvariantCulture)
    $info = [pscustomobject] @{
        PSTypeName     = 'AUInfo'
        result         = [pscustomobject] @{
            all     = $Result
            errors  = $errors
            ok      = @($Result | Where-Object { -not $_.Error -and -not $_.Ignored })
            updated = $updated
            pushed  = $pushed
            ignored = $ignored
        }
        error_count    = [pscustomobject] @{
            total  = $errors.Count
            update = @($errors | Where-Object { -not $_.Updated }).Count
            push   = @($errors | Where-Object { $_.Updated -and -not $_.Pushed }).Count
        }
        error_info     = @($errors | ForEach-Object { '{0}: {1}' -f $_.Name, $_.Error })
        packages       = @($Result | ForEach-Object Path)
        startTime      = $StartTime
        minutes        = $minutes
        updated        = $updated.Count
        pushed         = $pushed.Count
        ignored        = $ignored.Count
        stats          = @(
            "Finished $($Result.Count) packages after $minutes minutes."
            "$($updated.Count) updated, $($pushed.Count) pushed, $($ignored.Count) ignored."
            "$($errors.Count) errors."
        )
        options        = $Options
        plugin_results = @{}
        plugin_errors  = @{}
    }
    $info
}
