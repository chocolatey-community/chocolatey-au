function New-AUPackageSnapshot {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $backup = Join-Path ([IO.Path]::GetTempPath()) ('chocolatey-au-' + [guid]::NewGuid().ToString('N'))
    if (-not $PSCmdlet.ShouldProcess($Path, 'Back up package files for rollback')) {
        return
    }
    New-Item -Path $backup -ItemType Directory -ErrorAction Stop | Out-Null
    $files = @{}
    try {
        foreach ($file in Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction Stop) {
            $destination = Join-Path $backup ([guid]::NewGuid().ToString('N'))
            Copy-Item -LiteralPath $file.FullName -Destination $destination -ErrorAction Stop
            $files[$file.FullName] = $destination
        }
    }
    catch {
        Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop
        throw
    }
    [pscustomobject] @{
        Path   = $Path
        Backup = $backup
        Files  = $files
    }
}

function Restore-AUPackageSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Snapshot
    )

    foreach ($file in Get-ChildItem -LiteralPath $Snapshot.Path -Recurse -File -Force -ErrorAction Stop) {
        if (-not $Snapshot.Files.ContainsKey($file.FullName)) {
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
        }
    }
    foreach ($path in $Snapshot.Files.Keys) {
        $parent = Split-Path $path -Parent
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -Path $parent -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }
        Copy-Item -LiteralPath $Snapshot.Files[$path] -Destination $path -Force -ErrorAction Stop
    }
}
