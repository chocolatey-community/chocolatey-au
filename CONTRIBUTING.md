# Developing Chocolatey-AU

This page is for contributors changing the module. Package maintainers should
start with the [README](README.md) and [guides](README.md#get-started).

## Layout

- [public](src/Public): exported functions.
- [private](src/Private): internal helpers.
- [plugins](src/Plugins): bundled plugin scripts.
- [tests](tests): Pester 5 tests.

Use a fresh PowerShell process to avoid mixing installed and working-copy
modules. From the repository root:

~~~powershell
Import-Module .\src\Chocolatey-AU.psd1
~~~

For scripts importing by module name, prepend the working-copy parent directory
to the current process's search path:

~~~powershell
$env:PSModulePath = (Resolve-Path .\src).Path + [IO.Path]::PathSeparator + $env:PSModulePath
~~~

Do not overwrite an installed module to test local changes.

## Manifest

[New-Manifest.ps1](New-Manifest.ps1) uses New-ModuleManifest to generate the
manifest. Regenerate it when exports or module metadata change:

~~~powershell
.\New-Manifest.ps1
~~~

Keep package state invocation-owned and pass it explicitly between functions.
Do not introduce global variables or backtick escape/continuation characters.

## Validation

Use Pester 5 and PSScriptAnalyzer. From the repository root:

~~~powershell
.\Test.ps1
powershell.exe -NoProfile -NonInteractive -File .\Test.ps1
Invoke-ScriptAnalyzer -Path .\src -Recurse -Severity Warning,Error
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
~~~

Validate behavior on Windows PowerShell 5.1 and PowerShell 7. Tests use local
fixtures and mocked publishing requests; they do not install software or publish.
The real Chocolatey packing test is skipped when Chocolatey is unavailable.

## Behavioral regression tests

The root [tests](tests) include the Pester 5 rewrite suite and LegacyParity regression ports.
The LegacyParity ports preserve their fixtures, version matrices, package scenarios, and stream
assertions while using the current context/hook interface.

| Original tests | Current tests |
| --- | --- |
| AUPackage and General | [Legacy.General.Tests.ps1](tests/Legacy.General.Tests.ps1) |
| Get-Version | [Legacy.Get-Version.Tests.ps1](tests/Legacy.Get-Version.Tests.ps1) |
| Update-Package | [Legacy.Update-Package.Tests.ps1](tests/Legacy.Update-Package.Tests.ps1) |
| Update-Package.Streams | [Legacy.Update-Package.Streams.Tests.ps1](tests/Legacy.Update-Package.Streams.Tests.ps1) |
| Update-AUPackages and Update-AUPackages.Streams | [Legacy.Update-AUPackages.Tests.ps1](tests/Legacy.Update-AUPackages.Tests.ps1) |

Run only those scenarios with:

~~~powershell
Invoke-Pester -Path .\tests -TagFilter LegacyParity -Output Detailed
~~~

Intentional contract differences are asserted explicitly: normalized version
strings instead of private classes, context settings instead of globals,
non-executing WhatIf, structured ignore results, local checksum fixtures,
and report content rather than historical table spacing.

Release scenarios use mocked publishing APIs, including cases previously skipped
in the original suite. The separate integration test checks real package packing.
