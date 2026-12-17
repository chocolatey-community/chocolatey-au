# Migrate an existing update.ps1 to Chocolatey-AU 1.0.0

Use this guide if you already maintain a Chocolatey package with an AU
update.ps1 script.

This release is **not a drop-in replacement for scripts using the older au_ hooks**.
It changes how your script gives instructions and information to AU.
A conversion command can do much of the
editing for conventional scripts, but you still need to review and test the
result. It does not promise that every existing script can be converted.

You will keep the original script, produce a separate converted copy, and test
that copy before replacing anything.

## In this guide

- [Back up the package](#1-make-a-separate-working-copy)
- [Load the release separately](#2-download-the-release-into-a-separate-test-location)
- [Preview the conversion](#3-preview-the-conversion-without-running-your-script)
- [Review the converted code](#5-understand-and-review-what-changed)
- [Optionally simplify replacements](#optional-use-variable-names-instead-of-regex)
- [Test a real update](#7-run-a-real-update-in-the-test-copy)
- [Switch over safely](#9-replace-the-original-only-after-testing)
- [Troubleshooting](#when-conversion-needs-help)

You do not need to simplify the code to migrate successfully. First preserve
working behavior; make optional readability changes afterward.

## 1. Make a separate working copy

Copy the **whole package folder**, not just update.ps1, to a testing location.
For example:

~~~powershell
New-Item -Path 'C:\au-migration' -ItemType Directory -Force
Copy-Item -LiteralPath 'C:\packages\my-package' -Destination 'C:\au-migration\my-package' -Recurse -ErrorAction Stop
~~~

Replace my-package with your actual folder name. Use a destination that does not
already exist. Keep your original folder and normal automation unchanged.
If you use Git, also make sure the original working version is saved in a commit.

The folder may contain other files that affect updates, such as a .nuspec,
installation scripts, README content, or a JSON file tracking release streams.
Keep these together.

> A copied folder protects your originals, but it does not make a script safe.
> Existing hooks may publish files, change settings, or call other services.
> Review them before executing a converted script. Use a disposable test
> environment if they have effects outside the package folder.

## 2. Download the release into a separate test location

You need Windows PowerShell 5.1 or PowerShell 7, Chocolatey CLI, and access to
the PowerShell Gallery. Open a **new PowerShell window** so an older AU module
is not already loaded.

Download Chocolatey-AU 1.0.0 without installing it over your existing setup:

~~~powershell
New-Item -Path 'C:\au-migration\modules' -ItemType Directory -Force
Save-Module -Name Chocolatey-AU -RequiredVersion 1.0.0 -Repository PSGallery -Path 'C:\au-migration\modules'
~~~

Save-Module downloads the published module into the folder you choose. It does
not replace your installed version. If prompted for the NuGet provider or
repository trust, verify the official PowerShell Gallery before accepting.
Follow your organization's policies if it requires an internal repository.

Tell this test window where to find the downloaded module, then load it:

~~~powershell
$testModulePath = 'C:\au-migration\modules'
$env:PSModulePath = $testModulePath + [IO.Path]::PathSeparator + $env:PSModulePath
Import-Module -FullyQualifiedName @{
    ModuleName    = 'Chocolatey-AU'
    ModuleVersion = '1.0.0'
    Guid          = 'b7d2739f-1548-422a-aec5-d678de49e7c9'
}

Get-Command ConvertTo-AUUpdateScript | Select-Object Name, Source
choco --version
Set-Location 'C:\au-migration\my-package'
~~~

You should see ConvertTo-AUUpdateScript from Chocolatey-AU and a Chocolatey
version number. Stop if either command fails.

The downloaded files remain on disk, but the module search-path change applies
only to this window. In a new test window, repeat the second code block; you do
not need to download the module again.

## 3. Preview the conversion without running your script

Run:

~~~powershell
$preview = ConvertTo-AUUpdateScript -Path .\update.ps1 -WhatIf
$preview | Select-Object Success, Written, OutputPath
$preview.Diagnostics
$preview.Script
~~~

The converter **reads** the existing script. It does not execute it, contact its
download websites, or run its update hooks.

Read the results this way:

| Result | Meaning |
| --- | --- |
| Success is True | The converter understood the supported parts of the script. You still need to test the result. |
| Written is False | Expected for this preview: no converted file was saved. |
| OutputPath | Where the converted file will be saved when you omit WhatIf. |
| Diagnostics | Explanations of anything that prevented conversion. |
| Script | The proposed converted script, if conversion succeeded. |

If Success is False, go to [When conversion needs help](#when-conversion-needs-help)
below. Do not continue as though the conversion worked.

## 4. Save the converted copy

If the preview succeeded, run:

~~~powershell
$migration = ConvertTo-AUUpdateScript -Path .\update.ps1
$migration | Select-Object Success, Written, OutputPath
$migration.Diagnostics
~~~

Both Success and Written should now be True. You should have:

~~~text
update.ps1             Your original script, unchanged
update.migrated.ps1    The converted copy to review and test
~~~

If update.migrated.ps1 already exists, the converter stops rather than replacing
it. Save any edits you want to keep before trying again. Only if you deliberately
want to replace that **generated copy**, use:

~~~powershell
$migration = ConvertTo-AUUpdateScript -Path .\update.ps1 -Force
~~~

Force here cannot overwrite the source update.ps1. Do not set OutputPath to the
original filename.

## 5. Understand and review what changed

Open both scripts side by side in your editor.
Newly converted scripts accept the common `-Verbose` parameter. For an existing
converted script without `[CmdletBinding()]`, add it immediately before its
`param` block to enable `-Verbose` without converting the script again.

For supported scripts, the converter moves the release lookup and replacement
data into the script itself. For example, the old shape:

~~~powershell
function global:au_GetLatest {
    @{
        Version = '2.0.0'
        URL64   = 'https://example.com/application.msi'
    }
}
~~~

becomes release data passed to Get-LatestVersion:

~~~powershell
$AULatest = @{
    Version = '2.0.0'
    URL64   = 'https://example.com/application.msi'
}
$AUReleaseParameters = @{ Latest = $AULatest }
$AULatest = Get-LatestVersion @AUReleaseParameters
~~~

The generated script then creates a replacement dictionary and calls
Update-AUPackage. These are fragments, not commands to run separately. The
generated preview branch avoids running the release lookup during WhatIf.
Normal runs calculate checksums before checking whether an update is needed, so
they may download installers even when the package is already current.

Use this checklist when reviewing the generated file:

- Chocolatey-AU is imported before the converted script runs.
- It passes the package script's own folder to Update-AUPackage.
- The release lookup produces $AULatest, which Get-LatestVersion enriches.
- References to Latest in replacement data now use $AULatest.
- The update parameters enable RegexSearchReplace so existing replacement patterns
  retain their meaning. You do not need to rewrite them during migration.
- Supported au_ settings have moved to AUOptions.
- There are no local au_ hook functions or New-AUUpdateRunner setup.
- Ordinary top-level helper functions are retained; review their behavior.
- Download addresses explicitly use URL32 or URL64 when automatic checksums
  are needed. AU does not run installation scripts to discover URLs.
- There are no passwords or access tokens embedded in the script.

Do not delete unfamiliar logic just to make the script shorter. If it performs
work outside the package folder, decide how to test that work safely first.

### Optional: use variable names instead of regex

Skip this subsection if the converted script is working and you want to keep its
existing replacements. A **regular expression**, or regex, is a pattern used to
find text. New scripts can avoid it for ordinary installer variable assignments.

For example, converted replacement data may use this pattern:

~~~powershell
$AUReplacements = @{
    'tools\chocolateyInstall.ps1' = @{
        '^\$url64\s*=.*$' = ('$url64 = ''{0}''' -f $AULatest.URL64)
    }
}
~~~

**Replacement dictionary:** when the target file has exactly one standalone line
such as $url64 = 'old-address', you can use:

~~~powershell
$AUReplacements = @{
    'tools\chocolateyInstall.ps1' = @{
        url64 = $AULatest.URL64
    }
}
~~~

Then change RegexSearchReplace to $false in the generated $AUUpdateParameters
hashtable. Do not leave it enabled: it would treat url64 as a text pattern instead
of a variable name.

Review **all** the other replacement keys in that dictionary too. Prefix any
remaining regex keys with regex: to make their purpose explicit. Keep the
compatibility switch until you have finished that review. The
[replacement reference](../REFERENCE.md#searchreplace-return-value) explains
supported assignments and mixed variable/regex examples. Retest after editing.

## 6. Preview the converted update

Run the **converted file**, still in your test copy:

~~~powershell
.\update.migrated.ps1 -AUOptions @{ WhatIf = $true }
~~~

This is different from the conversion preview in step 3:

- Step 3 previews the **script conversion** without writing a converted file.
- This step previews the **package update** using the converted script.

For a converted script, WhatIf skips the inlined release lookup and replacement
data and does not download installers, change package files, or build a package.
It does not test your website parsing or replacement rules. WhatIf is not a
safety barrier around arbitrary top-level commands elsewhere in your script.

## 7. Run a real update in the test copy

After review, run:

~~~powershell
$result = .\update.migrated.ps1
$result | Select-Object Name, Updated, NuspecVersion, RemoteVersion, Ignored
~~~

This **does** run the release lookup and may download installers, edit files,
and build a .nupkg. It does not install or publish the package, but other script
commands may have additional effects.

If it reports no new version, that is normal when the package is already current.
To exercise the replacement and build steps anyway, use this **only in your
disposable package copy**:

~~~powershell
$result = .\update.migrated.ps1 -AUOptions @{ Force = $true }
~~~

Force can produce a date-based revision instead of keeping the existing version.
Converted scripts that use Latest.Version in replacements reject forced updates
because that version may change. Adapt those scripts manually before forcing.
Stream-based scripts require manual migration. Do not publish forced test builds.

## 8. Check the files and test the package

Compare the test folder with the original. If the test copy is in a Git working
tree, your editor's source-control view can help show the changes.

Check that:

- The .nuspec has the intended version.
- Installation scripts contain the correct download addresses and checksums.
- No placeholder values or unexpected text were introduced.
- A .nupkg was built when an update was needed or forced.
- Any custom release lookup behavior still works as intended.

NuspecVersion in the returned result means the version **before** the update.
RemoteVersion is the version selected for the update. Inspect the files too;
do not rely only on a successful command.

Test installation, application use, and uninstallation in a disposable virtual
machine with Chocolatey. For example, copy just the built .nupkg to
**C:\package-test** on that machine and run these commands from an administrator
PowerShell window:

~~~powershell
Set-Location 'C:\package-test'
choco install your-package-id --source . --yes
~~~

Replace your-package-id with the id from the .nuspec. Start the application and
check it works. Only then run the removal command separately:

~~~powershell
choco uninstall your-package-id --yes
~~~

These commands really install and remove software.

## 9. Replace the original only after testing

Return to your original package folder. Keep a backup of update.ps1 **outside**
the package folder, then deliberately copy the reviewed update.migrated.ps1 from
your test copy into place as update.ps1.

Do not copy back forced test versions, generated .nupkg files, or temporary
credentials. Keep intentional changes to other maintenance files only after
reviewing them.

Before enabling scheduled updates:

1. Make the published module available to the account and PowerShell edition
   that run the scheduled job. Once you are ready to switch, run this as that
   account in that edition:

   ~~~powershell
   Install-Module -Name Chocolatey-AU -RequiredVersion 1.0.0 -Repository PSGallery -Scope CurrentUser
   ~~~

   If PowerShell reports a conflicting module or command, stop and review the
   existing installation rather than adding Force or AllowClobber blindly.
   The test window's temporary PSModulePath does not configure scheduled jobs.
2. Keep older packages on their existing module until they are migrated.
   Use separate processes and explicit module versions or module search paths
   during the transition; do not remove a version they still depend on.
3. If you have a separate batch runner, review it against the release's
   [compatibility reference](../REFERENCE.md#compatibility-with-older-scripts). Converting one update.ps1 does not
   convert your batch runner, scheduling, plugin configuration, or credentials.
4. Run the new update.ps1 manually in that same environment.
5. Review and save the changes in source control, then resume scheduling.

If you need to go back, restore the original script **and any other changed
maintenance files** from your backup or source control. Open a fresh window
configured for the old module before running the old script.

## When conversion needs help

Diagnostics usually include a line number and the construct the converter
cannot safely change. Your original script is not modified, and an unsuccessful
conversion does not write a converted file.

| Diagnostic or symptom | What it means / next step |
| --- | --- |
| Required hook not found | Confirm you selected the package's actual update.ps1. Hooks loaded from another file need manual migration. |
| Capture a variable explicitly in context | A hook uses a value from outside itself. Review its dependencies and adapt the script manually; do not restore a global variable. |
| Unsupported legacy option | There is no automatic conversion for that setting. Check the reference before choosing a replacement. |
| Dynamic invocation, dot-sourcing, or scoped or nested helper functions | The script loads or calls code in a way the converter cannot safely rewrite. Manual review is needed. Ordinary top-level helper functions are retained. |
| Hook requires manual migration to preserve its update timing | BeforeUpdate or AfterUpdate runs at a specific point in the old workflow and cannot be safely moved to the data-based script automatically. |
| Streams, dynamic release keys, or updater-owned Latest fields require manual migration | The converter cannot preserve these values in a single data-based update. Review the callback-based API in the reference. |
| Forced updates with Latest.Version replacements require manual migration | The forced version may differ from the version used when replacement data was built. Adapt the script before forcing. |
| Parameter/lifecycle blocks or requirements need manual migration | Preserve what those declarations do while adapting the script; do not simply delete them. |
| Output already exists | Review or save the earlier converted copy. Use Force only to deliberately replace that output. |
| Module cannot be found | Repeat the module-loading block in step 2 in a fresh window. Check that the saved module folder still exists. |
| URL/checksum or replacement errors during execution | Conversion succeeded, but the live update logic still needs fixing. Check the release source and affected file rather than disabling validation. |

If you are not comfortable editing the flagged logic, share the diagnostics and
a **redacted** script with another maintainer. Never include tokens, passwords,
or private download addresses when asking for public help.

For a complete working script to compare with, see the
[JiffShot walkthrough](new-package.md). For supported changes and limitations,
see the [technical reference](../REFERENCE.md).
