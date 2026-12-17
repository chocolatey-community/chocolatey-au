# Chocolatey-AU settings and script reference

Use this page to look up exact settings and behavior for Chocolatey-AU 1.0.0.
For step-by-step instructions, use the [maintainer guides](README.md#get-started).

- [Package update settings](#package-update-settings)
- [Update hooks](#update-hooks)
- [Update information: Context](#update-information-context)
- [Release streams](#release-streams)
- [Package results](#package-results)
- [Batch settings](#batch-settings)
- [Batch results and plugins](#batch-results-and-plugins)
- [Failures and file recovery](#failures-and-file-recovery)
- [Other commands](#other-commands)
- [Compatibility with older scripts](#compatibility-with-older-scripts)

## Package update settings

For a data-based script, call Get-LatestVersion to obtain a hashtable, then pass
that data and the desired replacements to Update-AUPackage. It checks versions,
updates the files, and packs the package. See the [new package guide](guides/new-package.md)
for a complete example. Multiple streams and update hooks use the callback
parameter set of Update-AUPackage described below. Update-Package remains
available for existing callback-based scripts.

### Where to put settings

| You want to... | Put the setting here |
| --- | --- |
| Change one manual run | In the AUOptions passed to your update.ps1. |
| Set a script's normal defaults | In the Options passed to Update-AUPackage or New-AUContext; preserve incoming AUOptions when adding defaults. |
| Apply a default to every package in a batch | In the batch Options dictionary, alongside Threads and plugin entries. |
| Configure one plugin | Inside that plugin's own dictionary, not at the top of the batch settings. |

For scripts following the [new package guide](guides/new-package.md), supply
settings when running the script:

~~~powershell
.\update.ps1 -AUOptions @{
    Timeout = 180
    NoReadme = $true
}
~~~

These settings are passed to Update-AUPackage through its Options parameter.
They do not change the separate Get-LatestVersion call; configure its Timeout,
ChecksumFor, or NoHostOutput parameters directly. You can also supply settings
directly to Update-AUPackage. A directly supplied parameter
takes precedence over the same option, including an explicit false switch value.
Unknown option names cause an error.

For example, to make a script skip README handling unless the caller overrides
it, build its Options value with this **in-script setup**:

~~~powershell
$packageOptions = @{ NoReadme = $true }
foreach ($name in $AUOptions.Keys) {
    $packageOptions[$name] = $AUOptions[$name]
}
~~~

Pass $packageOptions as the Options value in $updateParameters. This assumes
your script already declares AUOptions. The copy step lets a manual run or batch
supply NoReadme = $false.

| Setting | Default | Meaning |
| --- | --- | --- |
| NoCheckUrl | False | Skip download-link checks (HTTP HEAD requests, which ask the server about a file without downloading its contents). Does not skip checksum downloads. |
| NoCheckChocoVersion | False | Skip checking whether the selected version already exists on the configured gallery. |
| ChecksumFor | all | Download and calculate checksums for all available URL32/URL64 values. Other choices: 32, 64, none. |
| Timeout | 100 seconds | Timeout for each AU-managed web request; integer from 1 through 2147483. Does not configure requests you write inside hooks. |
| IncludeStream | Not set | Select stream names as an array or comma-separated text. Unknown names cause an error. |
| Force | False | Update even if the remote version is not newer; bypass the gallery-version check. See version rules below. |
| Version | Not set | Version to use when Force is enabled and the remote version is not newer. It is not a general version override. |
| NoHostOutput | False | Suppress AU's displayed package log. Messages remain in the returned Result list. Does not silence arbitrary hook output. |
| NoReadme | False | Do not copy README.md into the package description. Normally AU uses it when present, skipping its first two lines. |
| RegexSearchReplace | False | Interpret all SearchReplace keys as regular-expression text patterns for compatibility with older scripts. The converter enables this automatically. |
| GalleryPackageRootUrl | https://community.chocolatey.org/packages | Root for version-existence checks, not the package push endpoint. |
| WhatIf | False | Preview without running hooks, downloading, changing package files, or packing. |

Update-AUPackage also accepts the standard PowerShell Confirm parameter. Do not
put Confirm in Context.Options; it is not a supported context option.

### Version checks and forced updates

Without Force, AU updates only when the remote version is newer than the stored
version and is absent from the gallery. An existing gallery version skips the
update. Only HTTP 404 means "absent"; other gallery failures stop the operation.
Download-link checks still run for a non-ignored version even if no update is needed.

When Force is enabled and the remote version is not newer:

- Version, if supplied, determines the selected version.
- Otherwise, a stored version without a fourth numeric component receives a
  date revision, such as 2.0.0.20261203.
- An existing date-shaped revision is refreshed to today's date.
- A non-date fourth component is not automatically replaced.

Version comparisons follow Chocolatey-compatible SemVer v1 rules. Build metadata
does not affect ordering. Get-Version returns a string, not an object supporting
version comparisons; do not compare its results lexically to decide which is newer.

**Run in PowerShell, in a disposable package copy:** to rebuild an already-current
package using an explicitly chosen test version:

~~~powershell
.\update.ps1 -AUOptions @{
    Force = $true
    Version = '2.0.0.1'
}
~~~

This example applies when the remote version is no newer than the stored version.
If the publisher has a newer release, Version does not replace that release's
version. Do not publish a test build just because this command succeeded.
Force has different meanings in publishing plugins; see the
[Force comparison](guides/plugins.md#the-different-meanings-of-force).

## Update hooks

A hook is a block of instructions AU runs at a particular point in an update.
The following section describes the callback-based API, not the data-based
example in the new-package guide.
PowerShell calls that block a scriptblock. The word callback means the same
thing here.
Every hook receives **Context first, Package second**:

**Optional hook:** define this function in the update script:

~~~powershell
function au_BeforeUpdate {
    param([Parameter()] $Context, [Parameter()] $Package)
    Write-Information "Preparing $($Package.Name)"
}
~~~

You may declare only Context if you do not need Package. Do not rely on variables
from the calling script being available implicitly. Pass information explicitly.

| Hook | Required? | When it runs | Expected output |
| --- | --- | --- | --- |
| GetLatest | Yes | Once, before comparing versions. | Exactly one hashtable, or the string 'ignore'. |
| BeforeUpdate | No | For each updating stream, after automatic checksums and before README/file changes. | Optional messages, added to the package log. |
| SearchReplace | Yes | For each updating stream, after the .nuspec id/version have been set. | A dictionary of package-relative filenames and replacement dictionaries. |
| AfterUpdate | No | After file replacements and stream-version saving, but **before packing**. | Optional messages, added to the package log. |

BeforeUpdate, SearchReplace, and AfterUpdate do not run for unchanged or ignored
streams. No hooks run when AU's WhatIf operation is skipped.

The normal sequence for an updating version is:

~~~text
GetLatest -> version/link checks -> calculate checksums -> BeforeUpdate
          -> update README/installation files -> save stream version
          -> AfterUpdate -> build .nupkg
~~~

GetLatest runs once for the package. The rest repeats for each selected stream
that needs updating. In particular, AfterUpdate is **not** an "after publishing"
or "after packing" hook.

### GetLatest return values

| Field | Required? | Meaning |
| --- | --- | --- |
| Version | Yes, for each selected non-ignored version | Chocolatey-compatible release version. A stream may supply it instead of the common result. |
| URL32 / URL64 | When using automatic installer checksums | Explicit download locations for each architecture. Existing local files are also supported. |
| PackageName | No | Package id; defaults to the id in the .nuspec. Also determines gallery checks. |
| Checksum32 / Checksum64 | No | Expected hashes. AU verifies these against downloaded files when that architecture's automatic checksums are enabled. |
| ChecksumType32 / ChecksumType64 | No | Hash algorithm; SHA256 by default. Supported algorithms: MD5, SHA1, SHA256, SHA384, SHA512. Prefer SHA256 or stronger. |
| Options.Headers | No | Hashtable of HTTP headers for AU's link checks and downloads. This is separate from Context.Options. |
| NuspecVersion | No | Override the stored version used for comparison. Usually leave this to AU. |
| Streams | No | Nonempty dictionary of named release streams; see below. |
| FileType | No | Installer extension used by Get-RemoteFiles, for example exe. |

Additional fields are available to later hooks through Context.Latest.
A generic URL field can be link-checked, but automatic checksums require URL32
or URL64. AU does not execute installation scripts to discover downloads.

Return 'ignore' to skip the whole package. Do not emit extra objects or plain
progress strings from GetLatest: they would become part of its return value.
Use Write-Verbose or Write-Information for progress.

**GetLatest function:** this illustrates ignoring an optional release when it has no
Windows installer. The addresses are placeholders
for the application's real release API:

~~~powershell
function au_GetLatest {
    param([Parameter()] $Context)
    $release = Invoke-RestMethod -Uri 'https://example.com/api/latest' -ErrorAction Stop
    if (-not $release.windowsDownload) {
        Write-Information 'Skipping release: no Windows installer.'
        return 'ignore'
    }
    @{
        Version = $release.version
        URL64 = $release.windowsDownload
    }
}
~~~

This does not hide request errors: a failed request still stops the update.

### SearchReplace return value

Return a dictionary whose keys are files relative to the package folder.
For ordinary installer variables, map the variable name (without $) to its new
string value. AU locates the assignment and handles quoting:

~~~powershell
function au_SearchReplace {
    param([Parameter()] $Context)
    @{
        'tools\chocolateyInstall.ps1' = @{
            url64      = $Context.Latest.URL64
            checksum64 = $Context.Latest.Checksum64
        }
    }
}
~~~

This is a hook function, not a complete script. Variable names contain letters,
numbers, and underscores, and must start with a letter or underscore.
Variable updates work only in .ps1 files with exactly one matching, unscoped
assignment. It must be on its own line and have a single-line quoted-string
value, such as $url64 = 'old-address'. Indentation and trailing comments are
preserved. Names match without regard to case. New values must be strings with
no line breaks or null characters; dollar signs and apostrophes are handled
literally. Missing, duplicate, or complex assignments fail rather than guessing.
The target script is parsed, never executed.

For instance, url64 = $Context.Latest.URL64 changes the value in
$url64 = 'old-address'. It does not rename the variable or change other lines
that use $url64. You do not write extra quote characters around the new value.

For advanced text changes, prefix a regex key with regex:, for example:

~~~powershell
function au_SearchReplace {
    param([Parameter()] $Context)
    @{
        'tools\chocolateyInstall.ps1' = @{
            url64 = $Context.Latest.URL64
        }
        'README.md' = @{
            'regex:Version: \S+' = 'Version: ' + $Context.Latest.Version
        }
    }
}
~~~

**Hook function:** this combines a variable update with a text-pattern replacement.
It expects README.md to contain text such as Version: 1.0.0. In that pattern,
\S+ means "one or more characters that are not spaces." The regex: prefix tells
AU this is a pattern, not a variable name.

Non-identifier keys containing regex punctuation also retain their regex behavior.
Use regex: for a plain-word pattern so it is not interpreted as a variable name.
Alternatively, RegexSearchReplace makes **every** key a regex, without removing
prefixes. Migrated scripts enable this compatibility mode to preserve existing
patterns; to adopt variable-name entries, remove that switch and explicitly mark
any remaining plain-word patterns with regex:.

Regex matching uses multiline mode. Every pattern must match; replacement text
uses .NET syntax ($1 for a capture group, $$ for a literal dollar sign).
Paths must stay inside the package folder. Use an ordered dictionary when
replacements depend on order. Missing files or failed replacements stop the update.

An empty dictionary is valid when no file replacements are needed. AU still
updates the .nuspec id/version; you do not need a replacement rule for them.

## Update information: Context

New-AUContext creates the information shared by the hooks for one update:

~~~powershell
$context = New-AUContext -Path $PSScriptRoot -Options $AUOptions
~~~

| Property | Contents |
| --- | --- |
| Path | Full path to the existing package folder. The default is the current folder. |
| Options | Hashtable of package settings; defaults to empty. |
| Latest | Hashtable of release information; defaults to empty. |

You may seed release information with New-AUContext -Latest. GetLatest's returned
fields override matching seed fields. For streams, each stream's fields then
override the common fields.

Options and Latest dictionaries and arrays are copied when the context is
created. AU does not store them as global variables.

While a stream runs, Context.Latest refers to that stream's combined release
information, including calculated checksums and its Stream name. Configure
update settings **before** calling Update-AUPackage; changing options inside
GetLatest is not a way to reconfigure the current call.

The package folder must contain exactly one .nuspec. A missing folder, malformed
.nuspec, or multiple .nuspec files prevents the update.

### Pass your own information to hooks

Instead of making a global variable, add a value to Latest when creating the
context. **In-script setup:** replace your New-AUContext line with:

~~~powershell
$context = New-AUContext -Path $PSScriptRoot -Options $AUOptions -Latest @{
    ReleaseApi = 'https://api.github.com/repos/Devolutions/jiffshot/releases/latest'
}
~~~

Then, inside GetLatest, read it explicitly:

~~~powershell
$release = Invoke-RestMethod -Uri $Context.Latest.ReleaseApi -Headers @{
    'User-Agent' = 'Chocolatey-AU-JiffShot'
} -ErrorAction Stop
~~~

This is an example of a callback-based lookup; keep the asset selection and
returned Version/URL64 fields in the hook. Latest is for release data, not
secrets or new AU option names.

## Release streams

Streams let one script maintain several release lines, such as stable and beta.
**GetLatest function:** in a callback-based update script, use this shape with
actual versions and installer addresses for your application:

~~~powershell
function au_GetLatest {
    param([Parameter()] $Context)
    @{
        Streams = [ordered] @{
            stable = @{
                Version = '2.0.0'
                URL64 = 'https://example.com/application-2.0.0.msi'
            }
            previous = @{
                Version = '1.9.0'
                URL64 = 'https://example.com/application-1.9.0.msi'
            }
        }
    }
}
~~~

This illustrates two release lines; it does not discover real releases and is
not a JiffShot-specific example. Keep the existing context, au_SearchReplace,
and final update call. With real URLs, both streams can use the same
variable-name SearchReplace hook because Context.Latest changes for each stream.

- In an ordered dictionary, list the newest stream first. AU processes the list
  in reverse, oldest first.
- With an ordinary hashtable, stream names sort descending and are then processed
  in reverse. This is name sorting, not release-date or version sorting.
- Fields outside Streams are common defaults; a stream's hashtable overrides them.
- Stream versions are stored next to the .nuspec in a JSON file with the same
  base filename, for example jiffshot.json.
- An unrecorded stream compares from 0.0. Invalid stored versions warn and also
  compare from 0.0.
- A stream value of 'ignore', or its saved JSON value being 'ignore', skips it.
  Remove the saved ignore marker when you want to resume that stream.
- Unselected and ignored streams retain their saved versions.

To select one stream:

~~~powershell
.\update.ps1 -AUOptions @{ IncludeStream = 'stable' }
~~~

To select several, use @('stable', 'previous') or 'stable,previous'.
Force requires exactly one selected stream. Without IncludeStream, Force selects
the first/newest stream.

Each updated stream is packed separately. The .nuspec and shared installation
files end up containing the last updated stream's values. A later unchanged
stream does not replace the result's summary of the last successful update.

For the example above, a first successful update would save stream versions in
this shape (the actual filename follows your .nuspec filename):

~~~json
{
  "previous": "1.9.0",
  "stable": "2.0.0"
}
~~~

AU manages this file. Keep it with your maintenance files so future runs know
which versions have already been built.

## Package results

Capture a single update's return value:

~~~powershell
$package = .\update.ps1
$package | Select-Object Name, Updated, NuspecVersion, RemoteVersion, Error
~~~

To read the messages or see each processed stream, use these **terminal commands
after the update**:

~~~powershell
$package.Result
$package.Streams.Values | Format-Table Name, Updated, NuspecVersion, RemoteVersion
~~~

An empty stream table is normal for a package that does not use streams.

| Property | Meaning |
| --- | --- |
| Name / Path | Package id and full package-folder path. |
| Updated | True if at least one version was successfully updated and packed. |
| Pushed | True when a batch push succeeded. A normal single-package update does not push. |
| NuspecVersion | Version before the selected update, not necessarily the current .nuspec contents. |
| RemoteVersion | Version selected from the release information, including any forced revision. |
| Latest | Release information available to hooks, including calculated checksums. For multiple streams, do not assume it describes the summary stream; use Streams for per-stream versions. |
| Result | Ordered list of update and packing log messages. |
| Error | Error text captured by batch processing; empty on a successful normal update. |
| Ignored / IgnoreMessage | Whether the whole package was skipped and the reason. Ignored individual streams do not mark the entire package ignored. |
| Streams | Per-processed-stream records with Name, Path, Updated, NuspecVersion, and RemoteVersion. Ignored streams have no processed record. |
| StreamVersions / StreamsPath | Saved stream-version dictionary and its JSON path. |
| NuspecPath / NuspecXml | .nuspec path and loaded XML document. |

With multiple streams, the summary versions identify the last updated stream
when at least one update succeeded. Preview returns an unmodified package result,
not a simulated successful update. A single Update-AUPackage failure throws rather
than returning a success-shaped result.

Batch failures may produce a reduced result without Latest, NuspecXml,
NuspecPath, StreamVersions, or StreamsPath. Check Error before using those fields.

## Batch settings

Invoke-AUPackageBatch checks immediate child folders of Path that contain update.ps1.
Folders starting with an underscore are excluded. Name accepts wildcard patterns;
it matches folder names, not ids read from .nuspec files.
The legacy names Update-AUPackages and updateall remain available as aliases;
Update-AUPackages is now an alias rather than a function.

| Parameter | Default | Meaning |
| --- | --- | --- |
| Path | Current folder | Parent containing the package folders. |
| Name | * | Folder-name patterns to include. |
| Options | Empty ordered dictionary | Package defaults, batch settings, and plugin entries. |
| NoPlugins | False | Skip plugins only. Updates, callbacks, and configured package pushes still run. |
| PassThruInfo | False | Return the complete batch information rather than individual package results. |
| WhatIf | False | Skip package jobs, batch callbacks, pushes, and plugins. Also accepted inside Options. |

The [package update settings](#package-update-settings) can appear directly inside
Options as defaults for all packages. Each update.ps1 must accept AUOptions and
return a package result, as shown in the maintainer guides.

**Complete terminal example:** check only package folders beginning with jiffshot.
This runs their update scripts; it does not publish packages or enable plugins:

~~~powershell
$options = [ordered] @{
    Timeout = 180
    Threads = 2
    UpdateTimeout = 1200
    RepeatOn = @('temporarily unavailable', 'timed out')
    RepeatCount = 2
    RepeatSleep = 10
}
$batchParameters = @{ Path = 'C:\packages'; Name = 'jiffshot*'; Options = $options; PassThruInfo = $true }
$info = Invoke-AUPackageBatch @batchParameters
~~~

Here Timeout allows three minutes per AU-managed request; UpdateTimeout allows
20 minutes for a whole package job. The retry settings allow up to three attempts
in total, only when an error contains one of the selected messages.
Choose error text you actually encounter; do not retry every failure or ignore
checksum mismatches. Requests written inside hooks need their own timeout.
See the [plugin guide](guides/plugins.md#2-create-your-first-report) to add reports.

| Options entry | Default | Meaning |
| --- | --- | --- |
| Threads | 10 | Maximum concurrent package jobs; positive integer. |
| UpdateTimeout | 1200 seconds | Total time allowed per package job, including startup; positive integer. |
| Push | False | Push newly updated packages to a Chocolatey feed. This publishes packages. |
| PushAll | False | With Push, publish all local .nupkg files in each updated package folder, not only the newest. |
| PushSource | https://push.chocolatey.org | Destination passed to Push-Package. |
| PluginPath | Not set | Directory for custom plugin scripts. Bundled plugins take precedence. |
| RepeatOn | Not set | Error-text patterns that trigger retries; matched as PowerShell wildcard patterns surrounded by *. |
| RepeatCount | 1 | Additional attempts for matching failures; zero disables retries. |
| RepeatSleep | Not set | Delay in seconds between matching retries. |
| IgnoreOn | Not set | Error-text patterns to turn into ignored package results after retry handling. Uses the same matching as RepeatOn. |
| BeforeEach | Not set | Code run before each package script: receives folder name, then batch options. |
| AfterEach | Not set | Code run after a package script returns: receives folder name, then batch options. Not a finally hook for failed scripts. |
| Script | Not set | Batch hook called with 'START', package directories; then 'END', run information. |
| Plugin name | Not set | Dictionary of parameters for that plugin. Plugins run in insertion order when Options is ordered. |

BeforeEach and AfterEach run in background jobs; their scriptblocks must be
self-contained and cannot capture caller-local variables. Script runs in the
parent process. Retry rules apply to execution of the package update script,
not to the whole job, plugin failures, or feed-push failures.

Use NoPlugins to skip plugins, not an invented Enabled setting inside a plugin's
parameters. For examples and per-plugin settings, see the
[plugin guide](guides/plugins.md).

## Batch results and plugins

With PassThruInfo, Invoke-AUPackageBatch returns:

**Terminal commands after a batch:** look at successful updates, package failures,
and plugin failures separately:

~~~powershell
$info.result.updated | Select-Object Name, RemoteVersion
$info.result.errors | Select-Object Name, Error
$info.plugin_errors
~~~

An empty package-error list does not prove that every plugin succeeded.

| Property | Meaning |
| --- | --- |
| result.all | Every package result. |
| result.errors | Packages with nonempty Error. |
| result.ok | Packages without errors that were not ignored; includes unchanged packages. |
| result.updated / pushed / ignored | Package subsets for those statuses; updated and error subsets may overlap after a push failure. |
| error_count.total / update / push | Package-error counts. Does not include plugin failures. |
| error_info | Package names and error messages as strings. |
| packages | Package-folder paths, not package objects. |
| startTime / minutes | Start time and elapsed minutes, with minutes represented as text. |
| updated / pushed / ignored | Counts of packages in those categories. |
| stats | Human-readable summary lines. |
| options | Batch configuration. May contain secrets; do not publish raw run information. |
| plugin_results | Plugin name to list of returned values, such as report paths or URLs. |
| plugin_errors | Failed plugin names and error messages. |

Plugins receive this object as Info. Their own settings must not replace Info.
Invoke-AUPlugin can also run a named plugin against existing run information:
Name and Info are required; Parameters defaults to an empty dictionary;
PluginPath optionally supplies a custom-plugin directory.

RunInfo masks common secret fields when exporting a copy, but arbitrary secrets
embedded in log text are not reliably identifiable. Plugin results saved by
RunInfo reflect only the plugins completed before it.

## Failures and file recovery

| Situation | Behavior |
| --- | --- |
| Invalid remote version, wrong hook output type, invalid setting, or unsafe replacement path | Single update throws; batch processing captures the package failure and warns. |
| Download, supplied-checksum mismatch, or non-404 gallery error | Stops the affected update. These are not treated as "no new version." |
| Invalid stored .nuspec/stream version | Warns and compares from 0.0. |
| Replacement, hook, or packing failure after a stream snapshot | Restores that stream's pre-update package files, removes newly created files, and rethrows. |
| Batch job exceeds UpdateTimeout | Stops that owned job and records an UpdateTimeout error. |
| Feed push fails | Keeps Updated true if packing succeeded, records Error, and leaves Pushed false. |
| Plugin fails | Emits an error, records plugin_errors, and attempts later plugins. Package counts do not include this failure. |

A snapshot is taken for each updating stream before checksum downloads and
BeforeUpdate. Earlier successful streams are not rolled back when a later one
fails. GetLatest runs before these snapshots; changes it makes are not protected.

File recovery does not undo external actions, environment changes, uploads,
emails, empty directories, permissions, or timestamps. Abrupt process termination
or a timed-out job may prevent cleanup; do not assume those cases rolled back.
Keep source control or backups and review the folder before retrying.

WhatIf skips AU-managed operations; it is not a sandbox for top-level code in
your script or a simulation of hook/plugin behavior.

### What to inspect after a failure

For a single script, PowerShell displays the error instead of returning a normal
package result. Start by reading the message and checking the named file.
Do not inspect a $package variable left over from an earlier successful run as
though it were the failed run's result.

For a batch that returned $info, inspect its captured failures:

~~~powershell
$info.result.errors | Format-List Name, Path, Error, Result
$info.plugin_errors
~~~

For example, "Expected exactly one assignment to variable 'url64'; found 0"
means AU could not find a supported $url64 assignment in the target script.
Check the spelling and use $url64 = 'old-address' on its own line. Do not disable
checksum or download checks to fix an assignment error.

## Other commands

Use Get-Help followed by a command name and -Full for its syntax.

| Command | Inputs and defaults | Output or effect |
| --- | --- | --- |
| New-AUContext | Path defaults to current folder; Options and Latest default to empty hashtables. | Creates the context described above. |
| New-AUUpdateRunner | Dot-source its returned scriptblock inside an update script. | Creates a script-local update command that discovers local hooks. |
| Get-LatestVersion | Supply an existing Latest hashtable, Version and Url32/Url64, or a GitHub Repository and Asset32/Asset64 wildcard. | Returns a hashtable with version, selected URLs and calculated checksums. Existing checksums are verified. ChecksumFor defaults to all; none skips downloads. |
| Update-AUPackage | Supply Latest and Replacements, with optional Path and Options; or supply Context, GetLatest, and SearchReplace callbacks. | Checks version and URLs, verifies checksums, updates files with rollback, and packs. Supports WhatIf. Streams and update hooks require callbacks. |
| Update-Package | Context, GetLatest, and SearchReplace callbacks are required. | Compatibility entry point for callback-based updates; use Update-AUPackage for new scripts. |
| Get-AUPackages | Path defaults to current folder; Name defaults to *. | Returns eligible package directories without running updates. |
| Get-Version | Required Version text, optionally piped in; optional Delimiter character array. | Extracts a normalized version string or throws for invalid input. |
| Get-RemoteChecksum | Required Url; Algorithm SHA256, Headers empty, Timeout 100 seconds. | Returns a lowercase hash; temporary download removed afterward. Accepts an existing local file. |
| Get-RemoteFiles | Required Context; Algorithm SHA256, FileNameSkip 0; optional FileNameBase, NoSuffix, Purge. | Downloads URL32/URL64 into tools and sets Latest.FileName32/64, Checksum32/64, and ChecksumType32/64. Normally adds _x32/_x64. Purge removes existing tools files with the same extension. Supports WhatIf. |
| Set-DescriptionFromReadme | Required Package; ReadmePath README.md; SkipFirst and SkipLast 0. | Writes selected README lines into the .nuspec description. Supports WhatIf. |
| Push-Package | Path current folder; Source https://push.chocolatey.org; optional All, ApiKey, Force. | Pushes newest .nupkg by modification time, or all with All. Supports WhatIf. |
| Test-Package | Nu current folder or a .nuspec/.nupkg; optional Install, Uninstall, Parameters, Vagrant settings. | Packs if necessary and **installs by default** when neither Install nor Uninstall is set. Supports WhatIf and confirmation. Use a disposable test environment. |
| ConvertTo-AUUpdateScript | Required Path; optional OutputPath, Force. | Writes update.migrated.ps1 by default; returns Success, Written, SourcePath, OutputPath, Diagnostics, Script. Supports WhatIf. Never overwrites the source. |

Get-RemoteFiles uses Context.Options.Timeout and Latest.Options.Headers.
FileNameSkip selects an earlier URL path component for the filename.
Use NoSuffix carefully: two architectures can otherwise select the same filename.

Get-LatestVersion's ApiHeaders are sent only to the GitHub API. Headers are
used for installer downloads and retained in Latest.Options for subsequent URL
and checksum checks. Protect credentials passed through either parameter. The
lookup and checksum downloads occur when Get-LatestVersion is called, even if a
later Update-AUPackage call is previewed with WhatIf. Update-AUPackage normally
downloads the installer again to verify the supplied checksum.

Push-Package looks for credentials in this order: explicit ApiKey, an api_key file
in the package folder, one in its parent, then the api_key environment variable.
If none is supplied, Chocolatey may use its own configured credentials.
Do not commit credential files or include secrets in logs.

## Compatibility with older scripts

| Older script feature | Current equivalent |
| --- | --- |
| au_GetLatest, au_SearchReplace | Release and replacement data passed to Get-LatestVersion and Update-AUPackage for supported scripts. |
| au_BeforeUpdate, au_AfterUpdate | Manual migration to the callback-based Update-AUPackage parameter set when their timing is needed. |
| Shared Latest variable | The release hashtable, or Context.Latest in callback-based scripts. |
| Shared au_ options | AUOptions or explicit update command parameters. |
| au_root | Path on Get-AUPackages or Invoke-AUPackageBatch. |
| au_Result / Result parameter | Capture the returned package object. |
| AUVersion class | Normalized version strings; no public replacement comparison class. |
| Installer execution to discover URLs/checksums | Explicit URL32/URL64 and direct downloads. |
| Changing options during GetLatest | Configure the options before invoking Update-AUPackage. |

The converter handles conventional single-version top-level hooks that can be
expressed as release and replacement data, and retains ordinary top-level helper
functions. It reports streams, before/after
hooks, unsupported state, and other cases that require manual migration.
It reports constructs it cannot safely translate, such as dynamic invocation,
dot-sourcing, free caller variables, and unsupported scoped state. A successful
conversion means the script was translated, not that its behavior is verified.
See the [migration guide](guides/migrate-update-script.md) for testing and rollback.
