function Get-AUPackageResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $nuspecs = @(Get-ChildItem -LiteralPath $Path -Filter '*.nuspec' -File -ErrorAction Stop)
    if ($nuspecs.Count -ne 1) {
        throw "Expected exactly one nuspec in $Path; found $($nuspecs.Count)."
    }
    $xml = [xml]::new()
    $xml.PreserveWhitespace = $true
    $xml.Load($nuspecs[0].FullName)
    $streamsPath = Join-Path $Path ($nuspecs[0].BaseName + '.json')
    $streams = [ordered] @{}
    if (Test-Path -LiteralPath $streamsPath) {
        $saved = Get-Content -LiteralPath $streamsPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        foreach ($property in $saved.PSObject.Properties) {
            $streams[$property.Name] = [string] $property.Value
        }
    }
    [pscustomobject] @{
        PSTypeName     = 'AUPackage'
        Path           = $Path
        Name           = [string] $xml.package.metadata.id
        Updated        = $false
        Pushed         = $false
        RemoteVersion  = ''
        NuspecVersion  = [string] $xml.package.metadata.version
        Result         = @()
        Error          = ''
        NuspecPath     = $nuspecs[0].FullName
        NuspecXml      = $xml
        Ignored        = $false
        IgnoreMessage  = ''
        StreamsPath    = $streamsPath
        StreamVersions = $streams
        Streams        = [ordered] @{}
        Latest         = @{}
    }
}

function Write-AUPackageLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Package,
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Message,
        [switch] $NoHostOutput
    )

    $Package.Result += $Message
    if (-not $NoHostOutput) {
        Write-Information -MessageData $Message -InformationAction Continue
    }
}

function ConvertTo-AUAssignmentText {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Text,
        [Parameter(Mandatory)]
        [string] $Name,
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref] $null, [ref] $parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw "Cannot update variable '$Name': the target script has syntax errors."
    }
    $assignments = @($ast.FindAll({
                param($node)
                $node -is [Management.Automation.Language.AssignmentStatementAst] -and
                $node.Left -is [Management.Automation.Language.VariableExpressionAst] -and
                $node.Left.VariablePath.UserPath -eq $Name
            }, $true))
    if ($assignments.Count -ne 1) {
        throw "Expected exactly one assignment to variable '$Name'; found $($assignments.Count). Use an explicit regex replacement for complex scripts."
    }
    $assignment = $assignments[0]
    $expression = if ($assignment.Right -is [Management.Automation.Language.CommandExpressionAst]) {
        $assignment.Right.Expression
    }
    else {
        $null
    }
    $lineStart = $Text.LastIndexOf([char] 10, $assignment.Extent.StartOffset) + 1
    $prefix = $Text.Substring($lineStart, $assignment.Extent.StartOffset - $lineStart)
    $lineEnd = $Text.IndexOf([char] 10, $assignment.Extent.EndOffset)
    if ($lineEnd -lt 0) {
        $lineEnd = $Text.Length
    }
    $suffix = $Text.Substring($assignment.Extent.EndOffset, $lineEnd - $assignment.Extent.EndOffset)
    $isString = $expression -is [Management.Automation.Language.StringConstantExpressionAst] -or
    $expression -is [Management.Automation.Language.ExpandableStringExpressionAst]
    if ($assignment.Operator -ne 'Equals' -or -not $isString -or
        $assignment.Right.Redirections.Count -gt 0 -or
        $expression.StringConstantType -notin @('SingleQuoted', 'DoubleQuoted') -or
        $assignment.Extent.StartLineNumber -ne $assignment.Extent.EndLineNumber -or
        $prefix -notmatch '^\s*$' -or $suffix -notmatch '^\s*(#.*)?$') {
        throw "Variable '$Name' must have a standalone, single-line quoted-string assignment. Use an explicit regex replacement for other syntax."
    }
    if ($Value.Contains([string] [char] 10) -or $Value.Contains([string] [char] 13) -or $Value.Contains([string] [char] 0)) {
        throw "Variable '$Name' requires a single-line string without null characters."
    }
    $literal = ConvertTo-AUSingleQuotedString -Value $Value
    $Text.Remove($expression.Extent.StartOffset, $expression.Extent.EndOffset - $expression.Extent.StartOffset).Insert($expression.Extent.StartOffset, $literal)
}

function Update-AUPackageFile {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [object] $Context,
        [Parameter(Mandatory)]
        [object] $Package,
        [Parameter(Mandatory)]
        [scriptblock] $SearchReplace,
        [switch] $RegexSearchReplace
    )

    if (-not $PSCmdlet.ShouldProcess($Context.Path, 'Update nuspec and apply file replacements')) {
        return
    }
    $Package.NuspecXml.package.metadata.id = [string] $Context.Latest.PackageName
    $Package.NuspecXml.package.metadata.version = [string] $Context.Latest.Version
    Write-AUText -Path $Package.NuspecPath -Text $Package.NuspecXml.InnerXml

    $replacements = & $SearchReplace $Context $Package
    if ($replacements -isnot [System.Collections.IDictionary]) {
        throw 'SearchReplace must return a dictionary of file paths and replacement dictionaries.'
    }
    foreach ($file in $replacements.Keys) {
        $path = Resolve-AUPackagePath -Root $Context.Path -Path $file
        $text = [IO.File]::ReadAllText($path)
        if ($replacements[$file] -isnot [System.Collections.IDictionary]) {
            throw "Replacements for $file must be a dictionary."
        }
        foreach ($pattern in $replacements[$file].Keys) {
            $value = $replacements[$file][$pattern]
            if (-not $RegexSearchReplace -and $pattern -match '^[A-Za-z_][A-Za-z0-9_]*$') {
                if (-not $path.EndsWith('.ps1', [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Variable replacements require a .ps1 file: $file. Use 'regex:$pattern' for a text pattern."
                }
                if ($value -isnot [string]) {
                    throw "Replacement for variable '$pattern' in '$file' must be a string."
                }
                $text = ConvertTo-AUAssignmentText -Text $text -Name $pattern -Value $value
                continue
            }
            $regexPattern = [string] $pattern
            if (-not $RegexSearchReplace -and $regexPattern.StartsWith('regex:', [StringComparison]::OrdinalIgnoreCase)) {
                $regexPattern = $regexPattern.Substring(6)
            }
            if (-not [regex]::IsMatch($text, $regexPattern, [Text.RegularExpressions.RegexOptions]::Multiline)) {
                throw "Search pattern not found in ${file}: $regexPattern"
            }
            $text = [regex]::Replace($text, $regexPattern, [string] $value, [Text.RegularExpressions.RegexOptions]::Multiline)
        }
        Write-AUText -Path $path -Text $text -Bom:($path.EndsWith('.ps1', [StringComparison]::OrdinalIgnoreCase))
    }
    $Package.NuspecXml.Load($Package.NuspecPath)
}
