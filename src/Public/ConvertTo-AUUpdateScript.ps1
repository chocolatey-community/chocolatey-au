function ConvertTo-AUUpdateScript {
    <#
    .SYNOPSIS
        Converts conventional legacy update scripts without executing them.
    .DESCRIPTION
        Parses a conventional legacy script and writes a separate data-based
        migrated script. Ordinary top-level helper functions are retained, and
        release lookups run in the package directory. Unsupported or ambiguous
        input produces diagnostics and no output file. The source is never
        overwritten. Review and test the generated script before using it.
        WhatIf returns the proposed script without writing it.
    .PARAMETER Path
        Path to the legacy update script. The source is read but never executed.
    .PARAMETER OutputPath
        Destination for the migrated script. Defaults to update.migrated.ps1
        alongside the source. It must not be the source path.
    .PARAMETER Force
        Allow replacement of an existing destination file, never the source.
    .INPUTS
        None.
    .OUTPUTS
        System.Management.Automation.PSCustomObject. Includes Success, Written,
        SourcePath, OutputPath, Diagnostics, and Script.
    .EXAMPLE
        $parameters = @{ Path = 'C:\packages\example\update.ps1'; WhatIf = $true }
        $preview = ConvertTo-AUUpdateScript @parameters
        $preview.Diagnostics
        $preview.Script

        Previews the migration and its diagnostics without writing a file.
    .EXAMPLE
        $parameters = @{ Path = 'C:\packages\example\update.ps1' }
        $migration = ConvertTo-AUUpdateScript @parameters

        Writes update.migrated.ps1 if the source can be converted safely.
    .LINK
        Update-AUPackage
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string] $Path,
        [string] $OutputPath,
        [switch] $Force
    )

    $sourcePath = (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
    if (-not $OutputPath) {
        $OutputPath = Join-Path (Split-Path $sourcePath -Parent) 'update.migrated.ps1'
    }
    $destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    if ($sourcePath -eq $destination) {
        throw 'The converter never overwrites the source script.'
    }
    if ((Test-Path -LiteralPath $destination) -and -not $Force) {
        throw "Output already exists: $destination. Use Force to replace the output, not the source."
    }
    $tokens = $null
    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref] $tokens, [ref] $parseErrors)
    $diagnostics = [Collections.Generic.List[string]]::new()
    foreach ($errorRecord in $parseErrors) {
        $diagnostics.Add("Line $($errorRecord.Extent.StartLineNumber): $($errorRecord.Message)")
    }
    if ($ast.ParamBlock -or $ast.BeginBlock -or $ast.ProcessBlock -or $ast.DynamicParamBlock) {
        $diagnostics.Add('Script parameter or lifecycle blocks require manual migration to the AUOptions contract.')
    }
    if ($ast.UsingStatements.Count -gt 0 -or $ast.ScriptRequirements) {
        $diagnostics.Add('Using statements and script requirements require manual migration; the converter will not discard them.')
    }
    $hookNames = @('au_GetLatest', 'au_SearchReplace', 'au_BeforeUpdate', 'au_AfterUpdate')
    $optionNames = @(
        'Force', 'NoCheckUrl', 'NoCheckChocoVersion', 'ChecksumFor', 'Timeout',
        'IncludeStream', 'NoHostOutput', 'NoReadme', 'Version', 'GalleryPackageRootUrl', 'WhatIf'
    )
    $functions = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $hooks = @{}
    foreach ($function in $functions) {
        $name = $function.Name -replace '^global:', ''
        if ($name -in $hookNames) {
            if ($hooks.ContainsKey($name) -or $ast.EndBlock.Statements -notcontains $function) {
                $diagnostics.Add("Line $($function.Extent.StartLineNumber): duplicate or conditional hook $name requires manual migration.")
            }
            $hooks[$name] = $function
        }
        elseif ($function.Name -match '^(global|script):' -or $ast.EndBlock.Statements -notcontains $function) {
            $diagnostics.Add("Line $($function.Extent.StartLineNumber): scoped or nested helper functions require manual migration.")
        }
    }
    foreach ($requiredHook in @('au_GetLatest', 'au_SearchReplace')) {
        if (-not $hooks.ContainsKey($requiredHook)) {
            $diagnostics.Add("Required hook not found: $requiredHook")
        }
    }
    foreach ($optionalHook in @('au_BeforeUpdate', 'au_AfterUpdate')) {
        if ($hooks.ContainsKey($optionalHook)) {
            $diagnostics.Add("Hook $optionalHook requires manual migration to preserve its update timing.")
        }
    }
    $automaticVariables = @(
        '_', 'PSItem', 'null', 'true', 'false', 'args', 'Matches',
        'PSVersionTable', 'PSScriptRoot', 'PSCommandPath', 'PSBoundParameters',
        'PSCmdlet', 'MyInvocation', 'Error', 'Host', 'ExecutionContext', 'input',
        'LASTEXITCODE', 'PWD', 'HOME', 'PID', 'PSHOME', 'IsWindows', 'IsLinux', 'IsMacOS'
    )
    $hookLocalNames = @{}
    foreach ($hook in $hooks.Values) {
        $localNames = @($hook.FindAll({
                    param($node)
                    $node -is [Management.Automation.Language.ParameterAst]
                }, $true) | ForEach-Object { $_.Name.VariablePath.UserPath })
        $localNames += @($hook.FindAll({
                    param($node)
                    $node -is [Management.Automation.Language.AssignmentStatementAst]
                }, $true) | ForEach-Object {
                if ($_.Left -is [Management.Automation.Language.VariableExpressionAst]) {
                    $_.Left.VariablePath.UserPath
                }
            })
        $localNames += @($hook.FindAll({
                    param($node)
                    $node -is [Management.Automation.Language.ForEachStatementAst]
                }, $true) | ForEach-Object { $_.Variable.VariablePath.UserPath })
            $hookLocalNames[$hook.Name -replace '^global:', ''] = @($localNames | Where-Object { $_ })
        foreach ($reference in $hook.FindAll({
                    param($node)
                    $node -is [Management.Automation.Language.VariableExpressionAst]
                }, $true)) {
            $variableName = $reference.VariablePath.UserPath -replace '^global:', ''
            if ($variableName -in $automaticVariables -or $variableName -in $localNames -or
                $variableName -eq 'Latest' -or $variableName -like 'au_*' -or $variableName -like 'env:*') {
                continue
            }
            $diagnostics.Add("Line $($reference.Extent.StartLineNumber): capture '$variableName' explicitly in context instead of relying on caller scope.")
        }
    }
    $variables = $ast.FindAll({ param($node) $node -is [Management.Automation.Language.VariableExpressionAst] }, $true)
    $otherHookLocals = @($hookLocalNames['au_GetLatest'])
    foreach ($name in @($hookLocalNames['au_SearchReplace'])) {
        if ($name -and $name -in $otherHookLocals) {
            $diagnostics.Add("Hook-local variable '$name' is shared between hooks and requires manual migration.")
        }
    }
    foreach ($variable in $variables) {
        $pathName = $variable.VariablePath.UserPath
        $unqualified = $pathName -replace '^global:', ''
        $isState = $unqualified -eq 'Latest' -or $unqualified -like 'au_*'
        if ($pathName -match '^(global|script):' -and (-not $isState -or $pathName -like 'script:*')) {
            $diagnostics.Add("Line $($variable.Extent.StartLineNumber): unsupported scoped variable $pathName.")
        }
        if ($unqualified -like 'au_*' -and $unqualified.Substring(3) -notin $optionNames) {
            $diagnostics.Add("Line $($variable.Extent.StartLineNumber): unsupported legacy option $unqualified.")
        }
        if ($unqualified -in @('Context', 'AUContext', 'AUOptions', 'AULatest', 'AUUpdateParameters', 'AUReleaseParameters', 'AUReplacements', 'AUPreview')) {
            $diagnostics.Add("Line $($variable.Extent.StartLineNumber): reserved migration variable $unqualified is already in use.")
        }
        $parent = $variable.Parent
        while ($null -ne $parent -and $parent -isnot [Management.Automation.Language.FunctionDefinitionAst]) {
            $parent = $parent.Parent
        }
        if ($null -eq $parent -and $unqualified -in @($hookLocalNames['au_GetLatest']) + @($hookLocalNames['au_SearchReplace'])) {
            $diagnostics.Add("Line $($variable.Extent.StartLineNumber): hook-local variable '$unqualified' overlaps script scope and requires manual migration.")
        }
        if ($isState -and $null -ne $parent) {
            $functionName = $parent.Name -replace '^global:', ''
            if ($functionName -notin $hookNames -or $unqualified -like 'au_*') {
                $diagnostics.Add("Line $($variable.Extent.StartLineNumber): pass context explicitly through helper functions and move option changes before Update-Package.")
            }
        }
        if ($unqualified -eq 'Latest' -and $null -eq $parent) {
            $diagnostics.Add("Line $($variable.Extent.StartLineNumber): shared Latest outside hooks requires manual migration.")
        }
        if ($unqualified -eq 'args') {
            $parentName = if ($null -ne $parent) { $parent.Name -replace '^global:', '' } else { '' }
            $supportedArgs = $parentName -and ($parentName -notin $hookNames -or
                ($parentName -in @('au_BeforeUpdate', 'au_AfterUpdate') -and $variable.Parent.Extent.Text -ceq '$args[0]'))
            if (-not $supportedArgs) {
                $diagnostics.Add("Line $($variable.Extent.StartLineNumber): implicit arguments require manual migration.")
            }
        }
    }
    $commands = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true))
    $updates = @($commands | Where-Object { $_.GetCommandName() -in @('update', 'Update-Package') })
    if ($updates.Count -ne 1 -or $ast.EndBlock.Statements -notcontains $updates[0].Parent) {
        $diagnostics.Add('Expected exactly one unconditional, top-level Update-Package command.')
    }
    foreach ($command in $commands) {
        $name = $command.GetCommandName()
        if ($null -eq $name -or $name -in @('Invoke-Expression', 'Set-Variable', 'New-Variable', 'Get-Variable', 'Remove-Variable', 'Set-Alias', 'New-Alias') -or $command.InvocationOperator -eq 'Dot') {
            $diagnostics.Add("Line $($command.Extent.StartLineNumber): dynamic invocation, dot-sourcing, or scope mutation requires manual migration.")
        }
        if ($name -in $hookNames -or $name -match '^(global:|function:|Chocolatey-AU\\|AU\\)') {
            $diagnostics.Add("Line $($command.Extent.StartLineNumber): direct or qualified hook/module invocation requires manual migration.")
        }
        if ($name -in @('Import-Module', 'ipmo')) {
            if ($command.Extent.Text -notmatch '^(Import-Module|ipmo)\s+[''"]?(Chocolatey-AU|AU)[''"]?\s*$') {
                $diagnostics.Add("Line $($command.Extent.StartLineNumber): only a simple AU module import can be converted automatically.")
            }
        }
        foreach ($type in $ast.FindAll({ param($node) $node -is [Management.Automation.Language.TypeConstraintAst] }, $true)) {
            if ($type.TypeName.FullName -in @('AUVersion', 'AUPackage')) {
                $isHookParameter = $type.Parent -is [Management.Automation.Language.ParameterAst] -and
                @($hooks.Values | Where-Object {
                        ($_.Name -replace '^global:', '') -in @('au_BeforeUpdate', 'au_AfterUpdate') -and
                        $_.Extent.StartOffset -lt $type.Extent.StartOffset -and $_.Extent.EndOffset -gt $type.Extent.EndOffset
                    }).Count -gt 0
                if (-not $isHookParameter) {
                    $diagnostics.Add("Line $($type.Extent.StartLineNumber): legacy AUVersion/AUPackage types require manual migration to strings/context objects.")
                }
            }
        }
    }
    $scriptText = ''
    if ($diagnostics.Count -eq 0) {
        try {
            $statements = [Collections.Generic.List[string]]::new()
            $statements.Add('#requires -Version 5.1')
            $statements.Add(@'
[CmdletBinding()]
param(
    [Parameter()]
    [hashtable] $AUOptions = @{}
)
'@)
            $statements.Add('$AUOptions = @{} + $AUOptions')
            $latestHook = Convert-AUDataHook -Hook $hooks['au_GetLatest']
            $replacementHook = Convert-AUDataHook -Hook $hooks['au_SearchReplace']
            $previousEnd = 0
            foreach ($statement in $ast.EndBlock.Statements) {
                foreach ($comment in $tokens | Where-Object {
                        $_.Kind -eq 'Comment' -and $_.Extent.StartOffset -ge $previousEnd -and $_.Extent.EndOffset -le $statement.Extent.StartOffset
                    }) {
                    $statements.Add($comment.Text)
                }
                $previousEnd = $statement.Extent.EndOffset
                if ($statement -is [Management.Automation.Language.FunctionDefinitionAst] -and ($statement.Name -replace '^global:', '') -in $hookNames) {
                    continue
                }
                if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) {
                    $statements.Add($statement.Extent.Text)
                    continue
                }
                if ($statement -is [Management.Automation.Language.PipelineAst] -and $statement.PipelineElements[0] -is [Management.Automation.Language.CommandAst]) {
                    $command = $statement.PipelineElements[0]
                    if ($command.GetCommandName() -in @('Import-Module', 'ipmo')) {
                        continue
                    }
                    if ($command -eq $updates[0]) {
                        if ($statement.PipelineElements.Count -ne 1) {
                            throw 'Piped update results require manual migration.'
                        }
                        $statements.Add('$AUUpdateParameters = @{ Path = $PSScriptRoot; Options = $AUOptions; RegexSearchReplace = $true }')
                        foreach ($parameter in @(Convert-AUDataUpdateParameters -Command $command)) {
                            $statements.Add($parameter)
                        }
                        $statements.Add(@'
$AUPreview = if ($AUUpdateParameters.ContainsKey('WhatIf')) { [bool] $AUUpdateParameters.WhatIf }
elseif ($AUOptions.ContainsKey('WhatIf')) { [bool] $AUOptions.WhatIf }
else { [bool] $WhatIfPreference }
if ($AUPreview) {
    $AUUpdateParameters.Latest = @{ Version = '0.0' }
    $AUUpdateParameters.Replacements = @{}
    $AUUpdateParameters.WhatIf = $true
    Update-AUPackage @AUUpdateParameters
}
else {
Push-Location -LiteralPath $PSScriptRoot
try {
'@)
                        if ($replacementHook.UsesVersion) {
                            $statements.Add(@'
if (($AUUpdateParameters.ContainsKey('Force') -and [bool] $AUUpdateParameters.Force) -or
    (-not $AUUpdateParameters.ContainsKey('Force') -and $AUOptions.ContainsKey('Force') -and [bool] $AUOptions.Force)) {
    throw 'Forced updates with Latest.Version replacements require manual migration.'
}
'@)
                        }
                        foreach ($line in $latestHook.Statements) { $statements.Add($line) }
                        $statements.Add('$AULatest = ' + $latestHook.Expression)
                        foreach ($line in $latestHook.TrailingComments) { $statements.Add($line) }
                        $statements.Add(@'
$AUReleaseParameters = @{ Latest = $AULatest }
foreach ($setting in @('ChecksumFor', 'Timeout', 'NoHostOutput')) {
    if ($AUUpdateParameters.ContainsKey($setting)) { $AUReleaseParameters[$setting] = $AUUpdateParameters[$setting] }
    elseif ($AUOptions.ContainsKey($setting)) { $AUReleaseParameters[$setting] = $AUOptions[$setting] }
}
$AULatest = Get-LatestVersion @AUReleaseParameters
'@)
                        foreach ($line in $replacementHook.Statements) { $statements.Add($line) }
                        $statements.Add('$AUReplacements = ' + $replacementHook.Expression)
                        foreach ($line in $replacementHook.TrailingComments) { $statements.Add($line) }
                        $statements.Add(@'
$AUUpdateParameters.Latest = $AULatest
$AUUpdateParameters.Replacements = $AUReplacements
Update-AUPackage @AUUpdateParameters
}
finally {
    Pop-Location
}
}
'@)
                        continue
                    }
                }
                $statements.Add((Convert-AUExpressionText -Text $statement.Extent.Text -ContextVariable 'AUOptions' -DirectState))
            }
            foreach ($comment in $tokens | Where-Object { $_.Kind -eq 'Comment' -and $_.Extent.StartOffset -ge $previousEnd }) {
                $statements.Add($comment.Text)
            }
            $scriptText = $statements -join ([Environment]::NewLine + [Environment]::NewLine)
            $validationErrors = $null
            $convertedAst = [Management.Automation.Language.Parser]::ParseInput($scriptText, [ref] $null, [ref] $validationErrors)
            if ($validationErrors.Count -gt 0) {
                throw ('Converted script is invalid: ' + ($validationErrors.Message -join '; '))
            }
            if ($convertedAst.Find({
                        param($node)
                        ($node -is [Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.IsGlobal) -or
                        ($node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -match '^global:') -or
                        ($node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -match '^global:')
                    }, $true)) {
                throw 'Remaining global scope references require manual migration.'
            }
        }
        catch {
            $diagnostics.Add($_.Exception.Message)
            $scriptText = ''
        }
    }
    $written = $false
    if ($diagnostics.Count -eq 0 -and $PSCmdlet.ShouldProcess($destination, 'Write migrated update script')) {
        Write-AUText -Path $destination -Text $scriptText -Bom
        $written = $true
    }
    [pscustomobject] @{
        Success     = $diagnostics.Count -eq 0
        Written     = $written
        SourcePath  = $sourcePath
        OutputPath  = $destination
        Diagnostics = $diagnostics.ToArray()
        Script      = $scriptText
    }
}
