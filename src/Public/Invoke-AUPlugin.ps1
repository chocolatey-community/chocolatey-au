function Invoke-AUPlugin {
    <#
    .SYNOPSIS
        Invokes a bundled or explicitly selected external plugin with run info.
    .DESCRIPTION
        Runs a bundled plugin, or a plugin from PluginPath if no bundled plugin
        with that name exists. Plugin-specific Parameters are passed to it along
        with Info. Plugins may write files or contact external services; use
        WhatIf to preview without invoking the plugin.
    .PARAMETER Name
        Plugin name without the .ps1 extension. Names must start with a letter
        and contain only letters, digits, underscores, or hyphens.
    .PARAMETER Info
        AUInfo run information, such as the result of Invoke-AUPackageBatch with
        PassThruInfo.
    .PARAMETER Parameters
        Plugin-specific parameter dictionary. It cannot replace Info.
    .PARAMETER PluginPath
        Directory containing external plugins. Bundled plugins take precedence.
    .INPUTS
        None.
    .OUTPUTS
        System.Object. Any output produced by the selected plugin.
    .EXAMPLE
        $batchParameters = @{ Path = 'C:\packages'; NoPlugins = $true; PassThruInfo = $true }
        $info = Invoke-AUPackageBatch @batchParameters
        $pluginParameters = @{
            Name = 'Report'
            Info = $info
            Parameters = @{ Path = 'C:\reports\updates.md' }
        }
        Invoke-AUPlugin @pluginParameters

        Updates packages and generates a report. The batch runs update scripts.
    .LINK
        Invoke-AUPackageBatch
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9_-]*$')]
        [string] $Name,
        [Parameter(Mandatory)]
        [object] $Info,
        [System.Collections.IDictionary] $Parameters = @{},
        [string] $PluginPath
    )

    $ErrorActionPreference = 'Stop'
    $path = Join-Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'plugins') ($Name + '.ps1')
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -and $PluginPath) {
        $path = Join-Path $PluginPath ($Name + '.ps1')
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Plugin not found: $Name"
    }
    if ($Parameters.Contains('Info')) {
        throw 'Plugin parameters cannot replace Info.'
    }
    if ($PSCmdlet.ShouldProcess($Name, 'Run plugin')) {
        & $path -Info $Info @Parameters
    }
}
