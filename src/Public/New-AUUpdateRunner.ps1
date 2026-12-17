function New-AUUpdateRunner {
    <#
    .SYNOPSIS
        Creates a local update command for hook-based update scripts.
    .DESCRIPTION
        Returns a scriptblock to dot-source inside an update script. It sets up
        a local update alias that uses AUContext and discovers the script's
        au_GetLatest and au_SearchReplace functions. Optional au_BeforeUpdate
        and au_AfterUpdate functions are also used when present in that script.
        For a data-based workflow without hooks, use Get-LatestVersion and
        Update-AUPackage instead.
    .INPUTS
        None.
    .OUTPUTS
        System.Management.Automation.ScriptBlock. Dot-source it in the script.
    .EXAMPLE
        . (New-AUUpdateRunner)

        Sets up the local update command in a script that already defines
        AUContext and the required au_GetLatest and au_SearchReplace hooks.
    .LINK
        Update-AUPackage
    #>
    [CmdletBinding()]
    [OutputType([scriptblock])]
    param()

    [scriptblock]::Create(@'
function Invoke-AULocalUpdate {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter()] [switch] $RegexSearchReplace,
        [Parameter()] [switch] $NoCheckUrl,
        [Parameter()] [switch] $NoCheckChocoVersion,
        [Parameter()] [string] $ChecksumFor,
        [Parameter()] [int] $Timeout,
        [Parameter()] [string[]] $IncludeStream,
        [Parameter()] [switch] $Force,
        [Parameter()] [switch] $NoHostOutput,
        [Parameter()] [switch] $NoReadme,
        [Parameter()] [string] $Version,
        [Parameter()] [string] $GalleryPackageRootUrl
    )

    $scriptPath = $MyInvocation.ScriptName
    $getLatest = Get-Command -Name au_GetLatest -CommandType Function -ErrorAction Stop
    $searchReplace = Get-Command -Name au_SearchReplace -CommandType Function -ErrorAction Stop
    if ($scriptPath -and ($getLatest.ScriptBlock.File -ne $scriptPath -or $searchReplace.ScriptBlock.File -ne $scriptPath)) {
        throw 'Define au_GetLatest and au_SearchReplace in the update script.'
    }
    $updateParameters = @{} + $PSBoundParameters
    $updateParameters.Context = $AUContext
    $updateParameters.GetLatest = $getLatest.ScriptBlock
    $updateParameters.SearchReplace = $searchReplace.ScriptBlock
    foreach ($hook in @('BeforeUpdate', 'AfterUpdate')) {
        $command = Get-Command -Name ('au_' + $hook) -CommandType Function -ErrorAction SilentlyContinue
        if ($command -and (-not $scriptPath -or $command.ScriptBlock.File -eq $scriptPath)) {
            $updateParameters[$hook] = $command.ScriptBlock
        }
    }
    if ($WhatIfPreference -and -not $updateParameters.ContainsKey('WhatIf') -and -not $AUContext.Options.ContainsKey('WhatIf')) {
        $updateParameters.WhatIf = $true
    }
    Chocolatey-AU\Update-AUPackage @updateParameters
}
Set-Alias -Name update -Value Invoke-AULocalUpdate -Scope Local -WhatIf:$false -Confirm:$false
'@)
}