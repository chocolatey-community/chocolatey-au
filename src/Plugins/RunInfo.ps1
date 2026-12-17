[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [string] $Path = 'update_info.xml',
    [string[]] $Exclude = @('password', 'api.?key', 'token', 'secret', 'credential', 'authorization')
)

$protected = Protect-AUData -Value $Info -Exclude $Exclude
$protected | Export-Clixml -LiteralPath $Path -Depth 40 -ErrorAction Stop
$Path
