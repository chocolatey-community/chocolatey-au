[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [pscredential] $Credential,
    [string] $PushURL = 'origin',
    [switch] $Force,
    [switch] $AddNew,
    [ValidateSet('single', 'atomic', 'atomictag')]
    [string] $CommitStrategy = 'single',
    [string] $Branch = 'master'
)

Invoke-AUGitPublish @PSBoundParameters
