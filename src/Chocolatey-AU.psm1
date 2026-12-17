#requires -Version 5.1

Set-StrictMode -Version Latest

foreach ($directory in @('private', 'public')) {
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $directory) -Filter '*.ps1' -File | Sort-Object Name) {
        . $file.FullName
    }
}

Set-Alias -Name gau -Value Get-AUPackages
Set-Alias -Name lsau -Value Get-AUPackages
Set-Alias -Name update -Value Update-Package
Set-Alias -Name Update-AUPackages -Value Invoke-AUPackageBatch
Set-Alias -Name updateall -Value Invoke-AUPackageBatch

$publicFunctions = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'public') -Filter '*.ps1' -File |
    Select-Object -ExpandProperty BaseName
Export-ModuleMember -Function $publicFunctions -Alias @('gau', 'lsau', 'update', 'updateall', 'Update-AUPackages')
