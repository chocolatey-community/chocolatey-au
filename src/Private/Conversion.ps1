function ConvertTo-AUSingleQuotedString {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string] $Value
    )

    "'" + $Value.Replace("'", "''") + "'"
}

function Convert-AUTextEdit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text,
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Edits
    )

    $previousStart = $Text.Length
    foreach ($edit in $Edits | Sort-Object Start -Descending) {
        if ($edit.End -gt $previousStart) {
            throw 'Overlapping migration edits require manual conversion.'
        }
        $Text = $Text.Remove($edit.Start, $edit.End - $edit.Start).Insert($edit.Start, $edit.Text)
        $previousStart = $edit.Start
    }
    $Text
}

function Convert-AUExpressionText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text,
        [Parameter(Mandatory)]
        [string] $ContextVariable,
        [Parameter()]
        [switch] $DirectState
    )

    $tokens = $null
    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref] $tokens, [ref] $parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw 'Cannot parse a migration fragment.'
    }
    $edits = [Collections.Generic.List[object]]::new()
    $strings = @($ast.FindAll({
                param($node)
                $node -is [Management.Automation.Language.ExpandableStringExpressionAst]
            }, $true))
    $outerStrings = @($strings | Where-Object {
            $candidate = $_
            @($strings | Where-Object {
                    $_ -ne $candidate -and $_.Extent.StartOffset -lt $candidate.Extent.StartOffset -and $_.Extent.EndOffset -gt $candidate.Extent.EndOffset
                }).Count -eq 0
        })
    foreach ($expression in $outerStrings) {
        $raw = $expression.Extent.Text
        if (-not $raw.StartsWith('"')) {
            throw "Expandable here-strings require manual conversion (line $($expression.Extent.StartLineNumber))."
        }
        $parts = [Collections.Generic.List[string]]::new()
        $position = $expression.Extent.StartOffset + 1
        foreach ($nested in $expression.NestedExpressions) {
            $literalText = $Text.Substring($position, $nested.Extent.StartOffset - $position)
            $literalAst = [Management.Automation.Language.Parser]::ParseInput(('"' + $literalText + '"'), [ref] $null, [ref] $null)
            $literal = $literalAst.EndBlock.Statements[0].PipelineElements[0].Expression.Value
            $parts.Add((ConvertTo-AUSingleQuotedString -Value $literal))
            $converted = Convert-AUExpressionText -Text $nested.Extent.Text -ContextVariable $ContextVariable -DirectState:$DirectState
            $parts.Add('([string](' + $converted + '))')
            $position = $nested.Extent.EndOffset
        }
        $literalText = $Text.Substring($position, $expression.Extent.EndOffset - 1 - $position)
        $literalAst = [Management.Automation.Language.Parser]::ParseInput(('"' + $literalText + '"'), [ref] $null, [ref] $null)
        $literal = $literalAst.EndBlock.Statements[0].PipelineElements[0].Expression.Value
        $parts.Add((ConvertTo-AUSingleQuotedString -Value $literal))
        $edits.Add(@{ Start = $expression.Extent.StartOffset; End = $expression.Extent.EndOffset; Text = '(' + ($parts -join ' + ') + ')' })
    }
    $variables = $ast.FindAll({
            param($node)
            $node -is [Management.Automation.Language.VariableExpressionAst]
        }, $true)
    foreach ($variable in $variables) {
        $insideString = @($outerStrings | Where-Object {
                $_.Extent.StartOffset -le $variable.Extent.StartOffset -and $_.Extent.EndOffset -ge $variable.Extent.EndOffset
            }).Count -gt 0
        if ($insideString) {
            continue
        }
        $path = $variable.VariablePath.UserPath -replace '^global:', ''
        $replacement = $null
        if ($path -eq 'Latest') {
            $replacement = if ($DirectState) { '$AULatest' } else { '$' + $ContextVariable + '.Latest' }
        }
        elseif ($path -like 'au_*') {
            $replacement = if ($DirectState) { '$AUOptions.' + $path.Substring(3) } else { '$' + $ContextVariable + '.Options.' + $path.Substring(3) }
        }
        if ($replacement) {
            if ($variable.Splatted) {
                throw 'Splatting legacy state requires manual conversion.'
            }
            $edits.Add(@{ Start = $variable.Extent.StartOffset; End = $variable.Extent.EndOffset; Text = $replacement })
        }
    }
    foreach ($token in $tokens | Where-Object Kind -EQ 'LineContinuation') {
        $edits.Add(@{ Start = $token.Extent.StartOffset; End = $token.Extent.EndOffset; Text = ' ' })
    }
    Convert-AUTextEdit -Text $Text -Edits $edits.ToArray()
}

function Convert-AUDataHook {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Management.Automation.Language.FunctionDefinitionAst] $Hook
    )

    $name = $Hook.Name -replace '^global:', ''
    if (@($Hook.Parameters | Where-Object { $null -ne $_ }).Count -gt 0 -or ($Hook.Body.ParamBlock -and $Hook.Body.ParamBlock.Parameters.Count -gt 0) -or
        $Hook.Body.BeginBlock -or $Hook.Body.ProcessBlock -or $Hook.Body.DynamicParamBlock) {
        throw "Hook $name has parameters or lifecycle blocks requiring manual migration."
    }
    if ($Hook.Body.ParamBlock) {
        foreach ($attribute in $Hook.Body.ParamBlock.Attributes) {
            if ($attribute.Extent.Text -notmatch '^\[CmdletBinding\(\)\]$') {
                throw "Hook $name has attributes requiring manual migration."
            }
        }
    }
    $bodyStatements = @($Hook.Body.EndBlock.Statements)
    if ($bodyStatements.Count -eq 0) {
        throw "Hook $name must end with a literal hashtable for data-based migration."
    }
    $scopeSensitive = $Hook.Find({
            param($node)
            $node -is [Management.Automation.Language.VariableExpressionAst] -and
            $node.VariablePath.UserPath -in @('args', 'input', 'PSBoundParameters', 'PSCmdlet', 'MyInvocation')
        }, $true)
    if ($scopeSensitive) {
        throw "Hook $name uses scope-sensitive automatic variables requiring manual migration."
    }
    $last = $bodyStatements[-1]
    $pipeline = if ($last -is [Management.Automation.Language.ReturnStatementAst]) { $last.Pipeline } else { $last }
    if ($pipeline -isnot [Management.Automation.Language.PipelineAst] -or $pipeline.PipelineElements.Count -ne 1 -or
        $pipeline.PipelineElements[0] -isnot [Management.Automation.Language.CommandExpressionAst] -or
        $pipeline.PipelineElements[0].Expression -isnot [Management.Automation.Language.HashtableAst]) {
        throw "Hook $name must end with a literal hashtable for data-based migration."
    }
    $hash = $pipeline.PipelineElements[0].Expression
    if ($name -eq 'au_GetLatest') {
        foreach ($pair in $hash.KeyValuePairs) {
            if ($pair.Item1 -isnot [Management.Automation.Language.StringConstantExpressionAst] -or $pair.Item1.Value -eq 'Streams') {
                throw 'Dynamic release keys and streams require manual migration.'
            }
        }
        if ($Hook.Find({ param($node) $node -is [Management.Automation.Language.VariableExpressionAst] -and ($node.VariablePath.UserPath -replace '^global:', '') -eq 'Latest' }, $true)) {
            throw 'GetLatest references to shared Latest require manual migration.'
        }
    }
    else {
        if ($bodyStatements.Count -gt 1) {
            throw 'SearchReplace statements before its return require manual migration to preserve their timing.'
        }
        if ($hash.Find({
                    param($node)
                    $node -is [Management.Automation.Language.CommandAst] -or
                    $node -is [Management.Automation.Language.InvokeMemberExpressionAst]
                }, $true)) {
            throw 'SearchReplace expressions with commands or method calls require manual migration.'
        }
        foreach ($reference in $Hook.FindAll({
                    param($node)
                    $node -is [Management.Automation.Language.VariableExpressionAst] -and
                    ($node.VariablePath.UserPath -replace '^global:', '') -eq 'Latest'
                }, $true)) {
            $access = $reference.Parent
            if ($access -is [Management.Automation.Language.MemberExpressionAst] -and $access.Member -is [Management.Automation.Language.StringConstantExpressionAst]) {
                $field = $access.Member.Value
            }
            elseif ($access -is [Management.Automation.Language.IndexExpressionAst] -and $access.Index -is [Management.Automation.Language.StringConstantExpressionAst]) {
                $field = $access.Index.Value
            }
            else {
                throw 'Dynamic SearchReplace access to Latest requires manual migration.'
            }
            if ($field -in @('PackageName', 'NuspecVersion', 'Stream', 'Streams')) {
                throw "SearchReplace access to Latest.$field requires manual migration."
            }
        }
    }
    $statements = [Collections.Generic.List[string]]::new()
    $hookTokens = $null
    [Management.Automation.Language.Parser]::ParseInput($Hook.Body.Extent.Text, [ref] $hookTokens, [ref] $null) | Out-Null
    $previousEnd = $Hook.Body.Extent.StartOffset + 1
    for ($index = 0; $index -lt $bodyStatements.Count - 1; $index++) {
        $statement = $bodyStatements[$index]
        foreach ($comment in $hookTokens | Where-Object {
                $_.Kind -eq 'Comment' -and ($_.Extent.StartOffset + $Hook.Body.Extent.StartOffset) -ge $previousEnd -and
                ($_.Extent.EndOffset + $Hook.Body.Extent.StartOffset) -le $statement.Extent.StartOffset
            }) {
            $statements.Add($comment.Text)
        }
        $isMessage = $statement -is [Management.Automation.Language.PipelineAst] -and $statement.PipelineElements.Count -eq 1 -and
            $statement.PipelineElements[0] -is [Management.Automation.Language.CommandAst] -and
            $statement.PipelineElements[0].GetCommandName() -in @('Write-Verbose', 'Write-Information')
        if ($statement -isnot [Management.Automation.Language.AssignmentStatementAst] -and -not $isMessage) {
            throw "Hook $name contains control flow or output requiring manual migration."
        }
        if ($statement.Find({ param($node) $node -is [Management.Automation.Language.ReturnStatementAst] }, $true)) {
            throw "Hook $name contains an early return requiring manual migration."
        }
        $statements.Add((Convert-AUExpressionText -Text $statement.Extent.Text -ContextVariable 'AUOptions' -DirectState))
        $previousEnd = $statement.Extent.EndOffset
    }
    foreach ($comment in $hookTokens | Where-Object {
            $_.Kind -eq 'Comment' -and ($_.Extent.StartOffset + $Hook.Body.Extent.StartOffset) -ge $previousEnd -and
            ($_.Extent.EndOffset + $Hook.Body.Extent.StartOffset) -le $last.Extent.StartOffset
        }) {
        $statements.Add($comment.Text)
    }
    $trailingComments = @($hookTokens | Where-Object {
            $_.Kind -eq 'Comment' -and ($_.Extent.StartOffset + $Hook.Body.Extent.StartOffset) -ge $last.Extent.EndOffset
        } | ForEach-Object Text)
    [pscustomobject] @{
        Statements = $statements.ToArray()
        Expression = Convert-AUExpressionText -Text $hash.Extent.Text -ContextVariable 'AUOptions' -DirectState
        TrailingComments = $trailingComments
        UsesVersion = $name -eq 'au_SearchReplace' -and [bool] $Hook.Find({
                param($node)
                ($node -is [Management.Automation.Language.MemberExpressionAst] -and
                    $node.Expression -is [Management.Automation.Language.VariableExpressionAst] -and
                    ($node.Expression.VariablePath.UserPath -replace '^global:', '') -eq 'Latest' -and
                    $node.Member -is [Management.Automation.Language.StringConstantExpressionAst] -and $node.Member.Value -eq 'Version') -or
                ($node -is [Management.Automation.Language.IndexExpressionAst] -and
                    $node.Target -is [Management.Automation.Language.VariableExpressionAst] -and
                    ($node.Target.VariablePath.UserPath -replace '^global:', '') -eq 'Latest' -and
                    $node.Index -is [Management.Automation.Language.StringConstantExpressionAst] -and $node.Index.Value -eq 'Version')
            }, $true)
    }
}

function Convert-AUDataUpdateParameters {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Management.Automation.Language.CommandAst] $Command
    )

    $available = (Get-Command -Name Update-AUPackage -CommandType Function).Parameters
    $seen = @{}
    $statements = [Collections.Generic.List[string]]::new()
    $elements = $Command.CommandElements
    for ($index = 1; $index -lt $elements.Count; $index++) {
        $element = $elements[$index]
        if ($element -isnot [Management.Automation.Language.CommandParameterAst]) {
            throw 'Positional or splatted update arguments require manual migration.'
        }
        $name = $element.ParameterName
        if (-not $available.ContainsKey($name)) {
            $matches = @($available.Keys | Where-Object { $_ -like ($name + '*') })
            if ($matches.Count -ne 1) {
                throw "Unsupported or ambiguous update parameter: $name"
            }
            $name = $matches[0]
        }
        if ($name -in @('Latest', 'Replacements', 'Path', 'Options', 'Context', 'GetLatest', 'SearchReplace', 'BeforeUpdate', 'AfterUpdate', 'IncludeStream') -or $seen.ContainsKey($name)) {
            throw "Update parameter $name requires manual migration."
        }
        $seen[$name] = $true
        $argument = $element.Argument
        if ($null -eq $argument -and $available[$name].ParameterType -ne [System.Management.Automation.SwitchParameter]) {
            $index++
            if ($index -ge $elements.Count -or $elements[$index] -is [Management.Automation.Language.CommandParameterAst]) {
                throw "Update parameter $name requires a value."
            }
            $argument = $elements[$index]
        }
        $value = if ($null -eq $argument) {
            '$true'
        }
        elseif ($argument -is [Management.Automation.Language.StringConstantExpressionAst]) {
            ConvertTo-AUSingleQuotedString -Value $argument.Value
        }
        else {
            Convert-AUExpressionText -Text $argument.Extent.Text -ContextVariable 'AUOptions' -DirectState
        }
        $statements.Add('$AUUpdateParameters[' + (ConvertTo-AUSingleQuotedString -Value $name) + '] = ' + $value)
    }
    $statements.ToArray()
}

function Convert-AUHookText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Management.Automation.Language.FunctionDefinitionAst] $Hook
    )

    $name = $Hook.Name -replace '^global:', ''
    $parameters = @($Hook.Parameters | Where-Object { $null -ne $_ })
    if ($Hook.Body.ParamBlock) {
        $parameters = @($Hook.Body.ParamBlock.Parameters)
    }
    $isUpdateHook = $name -in @('au_BeforeUpdate', 'au_AfterUpdate')
    if ((-not $isUpdateHook -and $parameters.Count -gt 0) -or $parameters.Count -gt 1) {
        throw "Hook $name has unsupported parameters."
    }
    $packageParameter = '$Package'
    if ($parameters.Count -eq 1) {
        $packageParameter = $parameters[0].Extent.Text -replace '(?i)\[AUPackage\]', ''
    }
    $body = $Hook.Body.Extent.Text.Substring(1, $Hook.Body.Extent.Text.Length - 2)
    if ($Hook.Body.ParamBlock) {
        $parameterStart = $Hook.Body.ParamBlock.Extent.StartOffset
        foreach ($attribute in $Hook.Body.ParamBlock.Attributes) {
            $parameterStart = [Math]::Min($parameterStart, $attribute.Extent.StartOffset)
        }
        $offset = $parameterStart - $Hook.Body.Extent.StartOffset - 1
        $body = $body.Remove($offset, $Hook.Body.ParamBlock.Extent.EndOffset - $parameterStart)
    }
    if ($isUpdateHook) {
        $body = $body -replace '\$args\[0\]', '$Package'
    }
    $converted = Convert-AUExpressionText -Text $body -ContextVariable 'Context'
    $ast = [Management.Automation.Language.Parser]::ParseInput($converted, [ref] $null, [ref] $null)
    $edits = [Collections.Generic.List[object]]::new()
    foreach ($command in $ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true)) {
        if ($command.GetCommandName() -eq 'Get-RemoteFiles') {
            $hasContext = @($command.CommandElements | Where-Object {
                    $_ -is [Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'Context'
                }).Count -gt 0
            if (-not $hasContext) {
                $edits.Add(@{ Start = $command.Extent.EndOffset; End = $command.Extent.EndOffset; Text = ' -Context $Context' })
            }
        }
    }
    $converted = Convert-AUTextEdit -Text $converted -Edits $edits.ToArray()
    $paramText = 'param($Context, ' + $packageParameter + ')'
    $definition = @('function ' + $name + ' {')
    if ($Hook.Body.ParamBlock) {
        $definition += @($Hook.Body.ParamBlock.Attributes | ForEach-Object { '    ' + $_.Extent.Text })
    }
    $definition += @('    ' + $paramText, $converted.Trim(), '}')
    $definition -join [Environment]::NewLine
}
