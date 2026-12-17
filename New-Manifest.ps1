[CmdletBinding(SupportsShouldProcess)]
param()

$moduleRoot = Join-Path $PSScriptRoot 'src'
$parameters = @{
    Path                 = Join-Path $moduleRoot 'Chocolatey-AU.psd1'
    RootModule           = 'Chocolatey-AU.psm1'
    ModuleVersion        = '1.0.0'
    Guid                 = 'b7d2739f-1548-422a-aec5-d678de49e7c9'
    Author               = 'Chocolatey Community'
    CompanyName          = 'Chocolatey Community'
    Copyright            = '(c) Chocolatey Community. Licensed under GPL-2.0.'
    Description          = 'Chocolatey Automatic Package Updater with explicit invocation-owned context.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @(
        'ConvertTo-AUUpdateScript'
        'Get-AUPackages'
        'Get-RemoteChecksum'
        'Get-RemoteFiles'
        'Get-Version'
        'Get-LatestVersion'
        'Invoke-AUPackageBatch'
        'Invoke-AUPlugin'
        'New-AUContext'
        'New-AUUpdateRunner'
        'Push-Package'
        'Set-DescriptionFromReadme'
        'Test-Package'
        'Update-AUPackage'
        'Update-Package'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @('gau', 'lsau', 'update', 'updateall', 'Update-AUPackages')
    Tags                 = @('chocolatey', 'update', 'module', 'package')
    LicenseUri           = 'https://www.gnu.org/licenses/gpl-2.0.txt'
    ProjectUri           = 'https://github.com/chocolatey-community/chocolatey-au'
}
if ($PSCmdlet.ShouldProcess($parameters.Path, 'Generate module manifest')) {
    New-ModuleManifest @parameters
}
