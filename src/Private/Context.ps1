function Copy-AUState {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object] $Value
    )

    if ($Value -is [System.Collections.IDictionary]) {
        $copy = if ($Value -is [Collections.Specialized.OrderedDictionary]) {
            [ordered] @{}
        }
        else {
            @{}
        }
        foreach ($key in $Value.Keys) {
            $copy[$key] = Copy-AUState -Value $Value[$key]
        }
        return , $copy
    }
    if ($Value -is [array]) {
        return , @($Value | ForEach-Object { Copy-AUState -Value $_ })
    }
    return , $Value
}
