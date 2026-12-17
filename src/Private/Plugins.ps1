function Invoke-AUJsonRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Uri,
        [string] $Method = 'Get',
        [hashtable] $Headers = @{},
        [object] $Body
    )

    $parameters = @{
        Uri             = $Uri
        Method          = $Method
        Headers         = $Headers
        ContentType     = 'application/json'
        UseBasicParsing = $true
        ErrorAction     = 'Stop'
    }
    if ($PSBoundParameters.ContainsKey('Body')) {
        $parameters['Body'] = $Body | ConvertTo-Json -Depth 30 -Compress
    }
    Invoke-RestMethod @parameters
}

function Get-AUGitRepository {
    [CmdletBinding()]
    param()

    $origin = [string] (Invoke-AUNative -Command 'git' -ArgumentList @('config', '--get', 'remote.origin.url'))
    if ($origin -notmatch '[:/]([^/:]+/[^/]+?)(?:\.git)?$') {
        throw 'Cannot determine owner/repository from remote.origin.url.'
    }
    $Matches[1]
}

function Invoke-AUGitPublish {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Info,
        [switch] $Force,
        [switch] $AddNew,
        [ValidateSet('single', 'atomic', 'atomictag')]
        [string] $CommitStrategy = 'single',
        [string] $Branch = 'master',
        [string] $PushUrl = 'origin',
        [pscredential] $Credential
    )

    $packages = @(if ($Force) {
            $Info.result.updated
        }
        else {
            $Info.result.pushed
        })
    if ($packages.Count -eq 0) {
        Write-Information 'No packages to commit.'
        return
    }
    Push-Location -LiteralPath (Split-Path $packages[0].Path -Parent)
    try {
        $currentBranch = [string] (Invoke-AUNative -Command 'git' -ArgumentList @('branch', '--show-current'))
        if ($currentBranch.Trim() -ne $Branch) {
            throw "Check out $Branch before running the Git plugin; the plugin will not reset branches."
        }
        $gitOptions = @()
        if ($Credential) {
            $network = $Credential.GetNetworkCredential()
            $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($network.UserName + ':' + $network.Password))
            $gitOptions = @('-c', ('http.extraHeader=Authorization: Basic ' + $encoded))
        }
        Invoke-AUNative -Command 'git' -ArgumentList ($gitOptions + @('pull', '--ff-only', $PushUrl, $Branch)) |
            ForEach-Object { Write-Information -MessageData $_ }
        $staged = @(Invoke-AUNative -Command 'git' -ArgumentList @('diff', '--cached', '--name-only'))
        if ($staged.Count -gt 0) {
            throw 'The index already has staged files; commit or unstage them before running the Git plugin.'
        }
        $groups = if ($CommitStrategy -eq 'single') {
            , $packages
        }
        else {
            $packages | ForEach-Object { , @($_) }
        }
        foreach ($group in $groups) {
            foreach ($package in $group) {
                $arguments = @('add')
                if (-not $AddNew) {
                    $arguments += '--update'
                }
                Invoke-AUNative -Command 'git' -ArgumentList ($arguments + @('--', $package.Path)) |
                    ForEach-Object { Write-Information -MessageData $_ }
            }
            $changed = @(Invoke-AUNative -Command 'git' -ArgumentList @('diff', '--cached', '--name-only'))
            if ($changed.Count -eq 0) {
                continue
            }
            $message = if ($CommitStrategy -eq 'single') {
                'AU: {0} updated - {1}' -f $packages.Count, (($packages | ForEach-Object Name) -join ' ')
            }
            else {
                'AU: {0} upgraded from {1} to {2}' -f $group[0].Name, $group[0].NuspecVersion, $group[0].RemoteVersion
            }
            $message += [Environment]::NewLine + '[skip ci]'
            Invoke-AUNative -Command 'git' -ArgumentList @('commit', '-m', $message) |
                ForEach-Object { Write-Information -MessageData $_ }
            if ($CommitStrategy -eq 'atomictag') {
                $tag = '{0}-{1}' -f $group[0].Name, $group[0].RemoteVersion
                Invoke-AUNative -Command 'git' -ArgumentList @('tag', '-a', $tag, '-m', $tag) |
                    ForEach-Object { Write-Information -MessageData $_ }
            }
        }
        Invoke-AUNative -Command 'git' -ArgumentList ($gitOptions + @('push', $PushUrl, $Branch)) |
            ForEach-Object { Write-Information -MessageData $_ }
        if ($CommitStrategy -eq 'atomictag') {
            Invoke-AUNative -Command 'git' -ArgumentList ($gitOptions + @('push', $PushUrl, '--follow-tags')) |
                ForEach-Object { Write-Information -MessageData $_ }
        }
    }
    finally {
        Pop-Location
    }
}

function Protect-AUData {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object] $Value,
        [Parameter(Mandatory)]
        [string[]] $Exclude
    )

    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [pscredential] -or $Value -is [securestring]) {
        return '*****'
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $copy = [ordered] @{}
        foreach ($key in $Value.Keys) {
            $secret = @($Exclude | Where-Object { [string] $key -match $_ }).Count -gt 0
            $copy[$key] = if ($secret) {
                '*****'
            }
            else {
                Protect-AUData -Value $Value[$key] -Exclude $Exclude
            }
        }
        return , $copy
    }
    if ($Value -is [xml]) {
        return $Value.OuterXml
    }
    if ($Value -is [System.Collections.IList]) {
        $copy = @($Value | ForEach-Object { Protect-AUData -Value $_ -Exclude $Exclude })
        return , $copy
    }
    if ($Value -is [pscustomobject]) {
        $copy = [ordered] @{}
        foreach ($property in $Value.PSObject.Properties) {
            $secret = @($Exclude | Where-Object { $property.Name -match $_ }).Count -gt 0
            $copy[$property.Name] = if ($secret) {
                '*****'
            }
            else {
                Protect-AUData -Value $property.Value -Exclude $Exclude
            }
        }
        return [pscustomobject] $copy
    }
    $Value
}
