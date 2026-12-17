# Your first automatic package update: JiffShot

This guide creates a small Chocolatey package and an update script for
[JiffShot](https://github.com/Devolutions/jiffshot), a screen capture application
from Devolutions.

The update script checks GitHub for a new release, updates the package's download
address and checksum, and builds a local Chocolatey package. A **checksum** is a
file's fingerprint: Chocolatey uses it to check that the download has not changed.
Running the update script does **not** install JiffShot or publish your package.

This example uses the **Windows x64 MSI** for Intel/AMD Windows 10 or 11.
JiffShot also provides ARM64, MSIX, and portable downloads; this guide does not
package those editions. The filenames were checked against release v0.10.0.
The script discovers the latest release rather than hard-coding that version.

> This is a learning example, not a claim to the community package name.
> Before publishing, check whether a JiffShot package already exists and work
> with its maintainers. Publishing and community moderation are separate steps.

## In this guide

- [Prepare the tools and package folder](#1-get-the-tools-ready)
- [Create the package description](#3-add-the-package-description)
- [Create the installation script](#4-add-the-installation-instructions)
- [Create the update script](#5-add-the-update-script)
- [Preview and build](#6-preview-the-operation)
- [Test installation](#8-test-installation-separately)
- [Troubleshooting](#if-something-goes-wrong)

The three file examples below are complete files, not fragments to combine.
For help with PowerShell punctuation, see [Reading the examples](../README.md#reading-the-examples).
Creating folders directly under C:\ may require permission. If you use another
location, substitute that location consistently throughout the guide.

## 1. Get the tools ready

You need:

- Windows PowerShell 5.1 or PowerShell 7 on Windows.
- [Chocolatey CLI](https://docs.chocolatey.org/en-us/choco/setup/).
- A text editor, such as Notepad or Visual Studio Code.
- An internet connection to GitHub.
- Chocolatey-AU 1.0.0 from the PowerShell Gallery.

Open PowerShell and install the module for your Windows account:

~~~powershell
Install-Module -Name Chocolatey-AU -RequiredVersion 1.0.0 -Repository PSGallery -Scope CurrentUser
~~~

If asked to install the NuGet provider or trust PSGallery, check that you are
using the official PowerShell Gallery before accepting. Follow your
organization's software policies if it requires an internal repository.

Installation is a one-time step for this account and PowerShell edition. If you
switch between Windows PowerShell and PowerShell 7, repeat it in the edition you
will use. No repository download or module search-path changes are needed.

Next, load the module and check the tools:

~~~powershell
Import-Module -FullyQualifiedName @{
    ModuleName    = 'Chocolatey-AU'
    ModuleVersion = '1.0.0'
    Guid          = 'b7d2739f-1548-422a-aec5-d678de49e7c9'
}

Get-Command New-AUContext | Select-Object Name, Source
choco --version
~~~

You should see New-AUContext from Chocolatey-AU and a Chocolatey version number.
If either command fails, fix that before continuing. If you already maintain
packages using an older AU release, follow the
[migration guide](migrate-update-script.md) before changing that environment.

## 2. Create the package folder

Run:

~~~powershell
New-Item -Path 'C:\packages\jiffshot\tools' -ItemType Directory -Force
Set-Location 'C:\packages\jiffshot'
~~~

You will create three text files:

~~~text
C:\packages\jiffshot
    jiffshot.nuspec
    update.ps1
    tools
        chocolateyInstall.ps1
~~~

When saving with Notepad, choose **All files**, not Text documents, so it does not
add .txt to the filenames. Save as UTF-8. Paste only the contents of each example,
not the surrounding code-fence markers.

## 3. Add the package description

Create **C:\packages\jiffshot\jiffshot.nuspec** with this content:

~~~xml
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2015/06/nuspec.xsd">
  <metadata>
    <id>jiffshot</id>
    <version>0.0.0</version>
    <title>JiffShot</title>
    <authors>Devolutions</authors>
    <owners>YourChocolateyUsername</owners>
    <projectUrl>https://github.com/Devolutions/jiffshot</projectUrl>
    <description>Screen capture and recording software from Devolutions.</description>
    <tags>jiffshot screenshot screen-capture</tags>
  </metadata>
  <files>
    <file src="tools\**" target="tools" />
  </files>
</package>
~~~

Replace YourChocolateyUsername with your Chocolatey username. The .nuspec file is
the package's label: it describes the application and its version. The starting
version, 0.0.0, deliberately means "not updated yet." AU will replace it.

Only the tools folder is included in the built package. Your update script stays
with your maintenance files.

## 4. Add the installation instructions

**Complete script:** save as **C:\packages\jiffshot\tools\chocolateyInstall.ps1**.

~~~powershell
$ErrorActionPreference = 'Stop'

if (-not [Environment]::Is64BitOperatingSystem) {
    throw 'This example package requires 64-bit Windows.'
}

$url64 = 'REPLACED_BY_AU'
$checksum64 = 'REPLACED_BY_AU'

$installParameters = @{
    PackageName    = $env:ChocolateyPackageName
    FileType       = 'msi'
    SilentArgs     = '/qn /norestart'
    Url64bit       = $url64
    Checksum64     = $checksum64
    ChecksumType64 = 'sha256'
    ValidExitCodes = @(0, 1641, 3010)
}

Install-ChocolateyPackage @installParameters
~~~

The two REPLACED_BY_AU values are placeholders. The next step teaches AU how to
fill them in. Do not install the package until those placeholders have gone.

Chocolatey runs this file **during installation**, not during an update-script
run. Do not run it directly in PowerShell: Install-ChocolateyPackage is a helper
provided by Chocolatey while it installs a package.

The MSI options request a quiet installation without an automatic restart.
An exit code of 3010 means a restart is needed; it does not mean installation
failed. Use an x64 test machine for this example, not ARM64 or 32-bit Windows.

## 5. Add the update script

**Complete script:** save as **C:\packages\jiffshot\update.ps1**.

~~~powershell
[CmdletBinding()]
param(
    [Parameter()]
    [hashtable] $AUOptions = @{}
)

$ErrorActionPreference = 'Stop'

Import-Module -FullyQualifiedName @{
    ModuleName    = 'Chocolatey-AU'
    ModuleVersion = '1.0.0'
    Guid          = 'b7d2739f-1548-422a-aec5-d678de49e7c9'
}

$releaseParameters = @{
    Repository   = 'Devolutions/jiffshot'
    Asset64      = 'Devolutions.Jiffshot-windows-x64-*.msi'
    NoHostOutput = [bool] $AUOptions['NoHostOutput']
}
$latest = Get-LatestVersion @releaseParameters

$replacements = @{
    'tools\chocolateyInstall.ps1' = @{
        url64      = $latest.URL64
        checksum64 = $latest.Checksum64
    }
}

$updateParameters = @{
    Path         = $PSScriptRoot
    Latest       = $latest
    Replacements = $replacements
    Options      = $AUOptions
}
Update-AUPackage @updateParameters
~~~

### What those sections mean

You do not need to understand every symbol to use this example:

| Section | Plain-language meaning |
| --- | --- |
| AUOptions | Settings you may supply when running the script. Normally this is empty. |
| Import-Module | Load the module version this script was written for. |
| Get-LatestVersion | Find the GitHub release, its x64 MSI, and its checksum. |
| replacements | Map installation-script variable names to the new values. |
| Update-AUPackage | Check the version, update the files, and build the package. |

The long Guid value in Import-Module identifies the module. Keep that value as
shown; it is not a token, password, or value you need to create yourself.

Get-LatestVersion finds exactly one release asset matching the x64 MSI pattern.
It stops if the pattern matches none or more than one asset. The returned
hashtable contains Version, URL64, Checksum64, and ChecksumType64. For a release
found elsewhere, supply the version and URL to Get-LatestVersion instead.

The names in replacements identify the variables to update in the installation
script. AU quotes the new values safely for you. Each variable must have exactly
one assignment on its own line, with a quoted string as its existing value.
Keep these names matched to the installation script, without the dollar sign.
You do **not** need to add the package version to that section: AU updates the
.nuspec version automatically.

For example, after a run, the two placeholder lines will have this shape:

~~~powershell
$url64 = 'https://github.com/Devolutions/jiffshot/releases/download/v0.10.0/Devolutions.Jiffshot-windows-x64-0.10.0.msi'
$checksum64 = 'the-actual-64-character-hash-calculated-by-AU'
~~~

This is an illustration, **not content to paste**: the version may be newer and
AU must calculate the real checksum.

Get-LatestVersion downloads the MSI to calculate its SHA256 checksum. During an
update, Update-AUPackage downloads it again to verify that checksum. Calculating
a checksum does not execute the installer.

## 6. Preview the operation

In the same PowerShell window, run:

~~~powershell
Set-Location 'C:\packages\jiffshot'
.\update.ps1 -AUOptions @{ WhatIf = $true }
~~~

You should see a What if message describing the package update.

**This is only a preview of the package update.** Because Get-LatestVersion is
called before Update-AUPackage, this script still contacts GitHub and downloads
the MSI to calculate its checksum. The preview does not change package files or
build a package. It does not validate the replacement rules.

If PowerShell says script execution is disabled, follow your organization's
approved script-execution procedure. Do not disable machine-wide security
settings just to run this guide.

## 7. Build the first local package

Run:

~~~powershell
$result = .\update.ps1 -AUOptions @{ NoCheckChocoVersion = $true }
$result | Select-Object Name, Updated, NuspecVersion, RemoteVersion
~~~

The setting skips the community-feed version check **for this local exercise**,
so an existing community release does not prevent your first local build.
It does not upload anything or change package ownership.

Expect Updated to be True, NuspecVersion to be 0.0.0, and RemoteVersion to be
the current GitHub version. NuspecVersion in this result means the version
**before** the update; the file itself now contains the new version.
If you repeat this step after a successful build, Updated will normally be False
because the local version is now current.

Illustrative output for a first build against release 0.10.0:

~~~text
Name     Updated NuspecVersion RemoteVersion
----     ------- ------------- -------------
jiffshot    True 0.0.0         0.10.0
~~~

If PowerShell prints an error, stop and use the troubleshooting table below.
Do not treat an old .nupkg left from an earlier run as proof this run succeeded.

Check the results:

~~~powershell
Get-Content .\tools\chocolateyInstall.ps1
Get-Content .\jiffshot.nuspec
Get-ChildItem -Filter '*.nupkg'
~~~

Confirm all of the following:

- The download address points to the official Devolutions/jiffshot release and
  ends with the Windows x64 .msi filename, not a ZIP, MSIX, or ARM64 file.
- The checksum is a 64-character hexadecimal value, not REPLACED_BY_AU.
- The .nuspec version matches the release version.
- A file such as jiffshot.0.10.0.nupkg exists, using the current release number.

A .nupkg is the built Chocolatey package. It contains installation instructions,
not the downloaded MSI in this example.

## 8. Test installation separately

Building successfully does not prove installation works. Use a disposable
Windows x64 virtual machine with Chocolatey installed, rather than your everyday
computer.

Copy the newly built .nupkg to **C:\package-test** on that machine. In an
administrator PowerShell window there, run:

~~~powershell
Set-Location 'C:\package-test'
choco install jiffshot --source . --yes
~~~

This command **does install JiffShot**. Check that the application starts and
can take a screenshot. Then test removal:

~~~powershell
choco uninstall jiffshot --yes
~~~

Only continue toward publishing once installation, application use, and removal
work. This guide does not test the live MSI installation for you.

## 9. Use the script for future releases

Back in your package-maintenance folder, run:

~~~powershell
.\update.ps1
~~~

Normally AU reports no new version until GitHub publishes one. When a newer
version appears, it updates the files and builds a new package. This command
does not schedule itself; you can add scheduling later.

Review and save the changed maintenance files in your usual source control.
Do not assume a successful build authorizes publishing to an existing community
package. See the [Chocolatey package documentation](https://docs.chocolatey.org/en-us/create/)
for metadata requirements, testing, and submission.

## If something goes wrong

| Message or symptom | What to do |
| --- | --- |
| Get-LatestVersion is not recognized, or the requested module cannot be found | Repeat step 1 in the PowerShell edition and Windows account you are using. |
| Expected exactly one 64-bit release asset | Open the [release page](https://github.com/Devolutions/jiffshot/releases/latest). The publisher may have changed filenames or not uploaded the MSI yet. Do not substitute an unrelated asset. |
| GitHub returns 403 or 429 | You may have reached GitHub's request limit. Wait and retry; do not put access tokens in the script. |
| A download or checksum fails | Check connectivity and the official release. Investigate rather than disabling checksum checks. |
| Expected exactly one assignment, or unsupported assignment syntax | Compare the url64 and checksum64 lines with step 4. Each must appear once, on its own line, with a quoted string value. |
| No new version found | Compare the .nuspec version with GitHub. An already-current package does not need rebuilding. |
| choco is not recognized | Install Chocolatey CLI and open a new PowerShell window. |

Next: [migrate an existing script](migrate-update-script.md), or return to the
[technical reference](../REFERENCE.md).
