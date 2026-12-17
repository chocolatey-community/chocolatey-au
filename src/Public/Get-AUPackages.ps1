function Get-AUPackages {
    <#
    .SYNOPSIS
        Finds published package directories containing update.ps1.
    .DESCRIPTION
        Searches immediate child directories of Path for update.ps1 and returns
        matching directories sorted by name. Directories beginning with an
        underscore are excluded. This command does not run update scripts.
    .PARAMETER Name
        One or more wildcard patterns for directory names. Defaults to '*'.
    .PARAMETER Path
        Parent directory to search. Defaults to the current directory.
    .INPUTS
        None.
    .OUTPUTS
        System.IO.DirectoryInfo. One object for each matching package directory.
    .EXAMPLE
        $parameters = @{ Path = 'C:\packages'; Name = @('editor*', 'browser*') }
        Get-AUPackages @parameters

        Lists matching package directories under C:\packages.
    .LINK
        Invoke-AUPackageBatch
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Preserves the existing public command name.')]
    [CmdletBinding()]
    [OutputType([IO.DirectoryInfo])]
    param(
        [string[]] $Name = @('*'),
        [string] $Path = (Get-Location).Path
    )

    foreach ($directory in Get-ChildItem -LiteralPath $Path -Directory -ErrorAction Stop | Sort-Object Name) {
        if ($directory.Name.StartsWith('_')) {
            continue
        }
        if (-not (Test-Path -LiteralPath (Join-Path $directory.FullName 'update.ps1') -PathType Leaf)) {
            continue
        }
        foreach ($pattern in $Name) {
            if ($directory.Name -like $pattern) {
                $directory
                break
            }
        }
    }
}
