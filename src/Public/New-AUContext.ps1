function New-AUContext {
    <#
    .SYNOPSIS
        Creates invocation-owned package state passed explicitly to callbacks.
    .DESCRIPTION
        Creates an AUContext object for an existing package directory. Copies
        supplied options and latest release data so updates do not share mutable
        dictionaries or arrays with the caller. No package files are modified.
    .PARAMETER Path
        Existing package directory. Defaults to the current directory.
    .PARAMETER Options
        Package update defaults as a hashtable. Defaults to an empty hashtable.
    .PARAMETER Latest
        Initial release information as a hashtable. Defaults to an empty hashtable.
    .INPUTS
        None.
    .OUTPUTS
        System.Management.Automation.PSCustomObject. An AUContext object.
    .EXAMPLE
        $parameters = @{ Path = 'C:\packages\example'; Options = @{ NoCheckChocoVersion = $true } }
        $context = New-AUContext @parameters

        Creates a context for an existing package with a gallery check disabled.
    .LINK
        Update-Package
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates only an in-memory object, with no external state changes.')]
    [CmdletBinding()]
    param(
        [string] $Path = (Get-Location).Path,
        [hashtable] $Options = @{},
        [hashtable] $Latest = @{}
    )

    $resolved = Get-Item -LiteralPath $Path -ErrorAction Stop
    if (-not $resolved.PSIsContainer) {
        throw "Package path is not a directory: $Path"
    }
    [pscustomobject] @{
        PSTypeName = 'AUContext'
        Path       = $resolved.FullName
        Options    = Copy-AUState -Value $Options
        Latest     = Copy-AUState -Value $Latest
    }
}
