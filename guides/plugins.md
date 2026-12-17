# Using and creating plugins

A plugin is an extra job AU runs after checking your packages. It can write a
report, send a notification, save your changes to Git, or upload files.

You choose which plugins run. You do not need any plugins to update a package.
Start with a local report before adding anything that sends information online.

This guide covers Chocolatey-AU 1.0.0 on Windows PowerShell 5.1 and PowerShell 7.
If you have not installed it yet, follow the [installation instructions](../README.md#install-and-load-the-module).
Your packages must already have working update.ps1 scripts for this release;
see the [new package](new-package.md) or [migration](migrate-update-script.md) guide.

## Find the task you need

- [Write a local report](#2-create-your-first-report)
- [Choose from the eleven included plugins](#3-choose-the-plugins-you-need)
- [Configure a plugin](#4-add-or-change-plugin-settings)
- [Understand the different Force settings](#the-different-meanings-of-force)
- [Supply tokens and passwords](#5-supply-credentials-safely)
- [Read results and troubleshoot](#6-check-results-and-troubleshoot)
- [Create and test your own plugin](#7-write-your-own-plugin)

In this guide, **batch** means checking a collection of package folders in one
run. **Info** means the summary of that run: package outcomes, messages, and plugin
results. It is not the same as the Context used inside a single package script.

## 1. Understand where plugin settings go

Plugins normally run with **Invoke-AUPackageBatch**, the command that checks several
package folders. Running a single package's update.ps1 does not automatically
run these plugins.

For example:

~~~text
C:\packages
    jiffshot
        jiffshot.nuspec
        update.ps1
        tools
    another-package
        another-package.nuspec
        update.ps1
        tools
~~~

You create a separate script outside those package folders to run the batch.
The batch settings control both how packages are checked and which plugins run.

## 2. Create your first report

**Complete script:** save the following as **C:\run-updates.ps1**.
It creates its own output folder. If you cannot write directly under C:\, choose
a writable location and change the paths consistently.

~~~powershell
$ErrorActionPreference = 'Stop'
Import-Module -Name Chocolatey-AU -RequiredVersion 1.0.0

New-Item -Path 'C:\au-reports' -ItemType Directory -Force | Out-Null

$options = [ordered] @{
    Threads = 2
    UpdateTimeout = 1200

    Report = @{
        Type = 'text'
        Path = 'C:\au-reports\updates.txt'
    }

    RunInfo = @{
        Path = 'C:\au-reports\updates.xml'
    }
}

$batchParameters = @{ Path = 'C:\packages'; Options = $options; PassThruInfo = $true }
$info = Invoke-AUPackageBatch @batchParameters
$info.stats
$info.plugin_errors
~~~

Change C:\packages if your packages are somewhere else. Use a test copy of your
packages for your first run.

The settings go **between** $options = [ordered] @{ and its matching closing }.
The Invoke-AUPackageBatch line runs the batch. Do not put that command inside
the settings block.

Here is what the settings mean:

| Setting | Meaning |
| --- | --- |
| ordered | Run the plugins in the order you list them. |
| Threads = 2 | Check up to two packages at once. |
| UpdateTimeout = 1200 | Allow up to 20 minutes per package, including starting its background job. |
| Report | Write a human-readable report. |
| RunInfo | Save structured information that can be reopened in PowerShell. |
| PassThruInfo | Give your script the whole run summary, including plugin results and errors. |

First, preview the batch command in a PowerShell window:

~~~powershell
Import-Module -Name Chocolatey-AU -RequiredVersion 1.0.0
$batchParameters = @{ Path = 'C:\packages'; WhatIf = $true }
Invoke-AUPackageBatch @batchParameters
~~~

This lists the intended operation without running package scripts or plugins.
It does not test the report settings. After reviewing your package scripts, run
the batch script for real:

~~~powershell
C:\run-updates.ps1
~~~

**This runs the package update scripts**, which may download installers, change
maintenance files, and build packages. The two selected plugins only write local
files; they do not publish anything. Your own package hooks may have other effects.

Open C:\au-reports\updates.txt in your editor. It should show package statuses and
update messages, even if no package needed updating. The XML file is for
PowerShell rather than reading directly:

~~~powershell
$savedInfo = Import-Clixml -LiteralPath 'C:\au-reports\updates.xml'
$savedInfo.stats
$savedInfo.result.all | Select-Object Name, Updated, Error
~~~

These output files are replaced on later runs. Copy them elsewhere if you want
to keep a permanent record of each run.

To try one package before checking everything, add **Name = 'jiffshot'** to
$batchParameters in your script. That selects the folder named jiffshot.
Remove that entry when you want to check all eligible package folders.

## 3. Choose the plugins you need

All eleven plugins are included; there is no separate plugin installation.

| Plugin | What it does | Important effects or requirements |
| --- | --- | --- |
| Report | Writes a text or Markdown update report. | Writes a local file; no account needed. |
| RunInfo | Saves the run information as an XML file PowerShell can reopen. | Writes a local file and masks common secret fields. |
| History | Creates a Markdown list of recent AU commits, grouped by date. | Reads local Git history and writes a file; does not make commits. |
| Git | Commits package changes and pushes them to a Git remote. | Changes your repository and sends commits online. |
| GitLab | Commits and pushes package changes, with a configurable push destination. | Like Git; supports a PushURL setting. |
| GitReleases | Creates GitHub releases and uploads built .nupkg files. | Publishes releases and replaces same-named release assets. |
| PullRequest | Opens a GitHub pull request for an existing branch. | Does not create, commit, or push the branch for you. |
| Gist | Creates or updates a GitHub Gist containing selected files. | Uploads file contents; new Gists are public by default. |
| Snippet | Updates a file in an existing GitLab snippet. | Uploads exactly one local file. |
| Mail | Sends an update summary by email. | Sends only when package errors occur unless SendAlways is enabled. |
| Gitter | Sends a summary to a Gitter webhook. | Posts online; can link to an earlier Gist plugin result. |

## 4. Add or change plugin settings

The following examples are **entries to put inside the existing options block**
in C:\run-updates.ps1. They are not complete scripts. Replace example account,
server, branch, and file values with your own.

For example, the Report entry replaces the existing Report = @{ ... } section;
do not add a second Report entry. Mail is a new entry alongside Report and
RunInfo, not nested inside either of them.

**Before enabling online plugins**, follow
[Supply credentials safely](#5-supply-credentials-safely). Variables such as
$githubToken must be set before the options block; they are not built-in AU
settings. Start with one online plugin, check its destination, and verify its
result before adding the next.

Keep dependent plugins in order: Report before Gist or Snippet, and Gist before
Gitter. Use absolute output paths to avoid surprises about where files are saved.
Create output folders beforehand; plugins do not generally create parent folders.

### The different meanings of Force

The location of Force matters:

| Where you set Force | What it does |
| --- | --- |
| Top level of the batch Options, or a package's AUOptions | Rebuild even if a newer version is not available; may select a date revision. |
| Inside Git or GitLab | Include updated packages that were not pushed to a Chocolatey feed. Still commits and pushes; does not force-push history. |
| Inside GitReleases | Include updated local builds, even if not pushed to a feed. Still uploads release assets. |
| On ConvertTo-AUUpdateScript | Allow replacing an existing converted output file, never the source. |

These settings are not interchangeable. In particular, plugin Force does not
rebuild a package that AU left unchanged.

### Report: a report for people to read

Replace the text Report entry with this for a Markdown report:

~~~powershell
Report = @{
    Type = 'markdown'
    Path = 'C:\au-reports\updates.md'
    Params = @{
        Title = 'My package updates'
        UserMessage = 'Automated package check'
    }
}
~~~

Markdown is a text format that GitHub and many editors display with headings
and tables. Use Type = 'text' if you prefer plain text.

### RunInfo: information you can inspect later

~~~powershell
RunInfo = @{
    Path = 'C:\au-reports\updates.xml'
}
~~~

RunInfo masks fields with names such as password, token, secret, credential,
and authorization. It is **not a guarantee that the file is safe to publish**:
secrets in ordinary log messages or free text may remain. Review the file and
keep it private.

RunInfo saves the information available at its position in the plugin order.
It cannot include results from plugins that have not run yet.

### History: recent package-update commits

~~~powershell
History = @{
    Lines = 30
    Github_UserRepo = 'your-account/your-packages'
    Path = 'C:\au-reports\history.md'
}
~~~

Run your batch script from inside your package Git repository. The plugin reads
existing AU commits; it does not create them. Set Github_UserRepo to your own
repository so the generated links do not point to another maintainer's project.

### Git and GitLab: commit and push changes

**These plugins make commits and push them online.** Begin with a test repository
and a checked-out branch intended for automation. Configure Git authentication
with SSH or a credential manager, and check that normal pull and push commands
work for the account running AU.

~~~powershell
Git = @{
    Branch = 'main'
    Force = $true
    AddNew = $false
    CommitStrategy = 'single'
}
~~~

Here, Force means **include updated packages even if they were not pushed to a
Chocolatey feed**. It does not mean force-push Git history.
Without Force, the plugin selects only packages marked as pushed.

The plugin requires the named branch to be checked out, pulls with
fast-forward-only behavior, and refuses to proceed if files are already staged.
Keep unrelated edits out of package folders: changes there may be included in
the commit. AddNew = $false includes changes to tracked files only.

CommitStrategy can be single (one combined commit), atomic (one per package), or
atomictag (one per package plus tags, which are also pushed).

For GitLab, use this **instead of** the Git entry:

~~~powershell
GitLab = @{
    Branch = 'main'
    PushURL = 'origin'
    Force = $true
    AddNew = $false
    CommitStrategy = 'single'
}
~~~

Do not configure both just to publish the same changes twice. Both support an
optional Credential setting containing a PowerShell credential object.

### GitReleases: publish built packages on GitHub

~~~powershell
GitReleases = @{
    ApiToken = $githubToken
    Branch = 'main'
    ReleaseType = 'package'
}
~~~

Run from inside the intended Git repository; AU identifies it from the origin
remote. The token must have permission to write releases there.

By default, this plugin includes only packages successfully pushed to a
Chocolatey feed. If your intention is to publish updated local builds to GitHub
without pushing them to a feed, add Force = $true **inside this plugin entry**.
That still publishes files online; it is not a test mode.

ReleaseType = 'package' creates tags such as package-name-2.0.0.
ReleaseType = 'date' groups uploads under a date tag.
**An existing asset with the same filename is deleted and replaced.**
This does not itself publish packages to a Chocolatey feed.

### PullRequest: ask someone to review a branch

~~~powershell
PullRequest = @{
    Branch = 'automated-updates'
    BaseBranch = 'main'
    ApiKey = $githubToken
}
~~~

The source branch must already exist on GitHub with your changes committed and
pushed. Run from inside the intended repository. The plugin opens a pull request
when packages were updated; it does not check for an existing matching pull
request, so repeat runs can fail if one is already open.

Optional Assignees, Reviewers, and TeamReviewers settings accept lists of GitHub
names. The token needs permission to perform those actions.

### Gist: share a report on GitHub

Put this after the Markdown Report entry:

~~~powershell
Gist = @{
    ApiKey = $githubToken
    Path = @('C:\au-reports\updates.md')
    PublicGist = $false
    Description = 'Package update report'
}
~~~

Use a token with Gist permission. Without Id, each run creates a new Gist.
To update one you already own, add Id = 'your-gist-id'.

PublicGist = $false creates a secret, unlisted Gist, **not an access-controlled
private document**. Anyone with its link can read it. Review reports for private
paths, addresses, and logs before enabling uploads. Changing PublicGist does not
change the visibility of an existing Gist.

### Snippet: share a report on GitLab

~~~powershell
Snippet = @{
    Id = 'your-existing-snippet-id'
    ApiToken = $gitlabToken
    Path = @('C:\au-reports\updates.md')
    FileName = 'updates.md'
    Domain = 'gitlab.com'
}
~~~

Create the snippet first and check its visibility. This updates one file in that
snippet; it does not create a snippet. Path must select exactly one local file.
Use your GitLab host for Domain if it is not gitlab.com, without https://.

### Mail: send an email when updates fail

~~~powershell
Mail = @{
    To = 'maintainer@example.com'
    From = 'automation@example.com'
    Server = 'smtp.example.com'
    Port = 587
    EnableSsl = $true
    Credential = $mailCredential
}
~~~

Ask your mail administrator for the server details and supported authentication.
This plugin uses SMTP username/password credentials; it does not provide an
interactive browser or OAuth sign-in. Some mail services will not support it.
Require an encrypted connection supported by your mail server.

By default it sends only when there are **package errors**, not merely because
another plugin failed. Add SendAlways = $true to send on every run.
Optional Attachment accepts a list of existing file paths; list Report first
if you want to attach its output.

### Gitter: post an update summary

~~~powershell
Gitter = @{
    WebHookUrl = $gitterWebhook
}
~~~

Use the incoming webhook provided for your room. Treat its address as a secret.
If Gist runs earlier, the default message includes its report link.

## 5. Supply credentials safely

The online examples refer to variables rather than containing real credentials.
Set the variables you need **before** the options block.

For a manual run, collect a GitHub token without displaying it as you type:

~~~powershell
$githubCredential = Get-Credential -Message 'Enter your GitHub username and access token as the password'
$githubToken = $githubCredential.GetNetworkCredential().Password
~~~

Use a separate prompt for GitLab if needed:

~~~powershell
$gitlabCredential = Get-Credential -Message 'Enter your GitLab username and access token as the password'
$gitlabToken = $gitlabCredential.GetNetworkCredential().Password
~~~

For email and Gitter:

~~~powershell
$mailCredential = Get-Credential -Message 'Enter the SMTP credentials supplied by your mail administrator'
$gitterCredential = Get-Credential -Message 'Enter Gitter as the username and the webhook address as the password'
$gitterWebhook = $gitterCredential.GetNetworkCredential().Password
~~~

Only prompt for services you actually enable. Token and webhook variables contain
plain text in memory because those plugins require strings. Do not print them,
include them in reports, or save them into your scripts.

Scheduled jobs cannot answer these prompts. Have your automation platform or an
approved secret store supply the values for the job account. Use the smallest
permissions needed, protect the job configuration, and rotate credentials.

## 6. Check results and troubleshoot

With PassThruInfo, the returned info object contains:

| Value | Meaning |
| --- | --- |
| $info.result.all | Every package result. |
| $info.result.updated | Packages updated during this run. |
| $info.result.pushed | Packages successfully pushed to a Chocolatey feed. |
| $info.error_count.total | Number of package errors, not plugin errors. |
| $info.plugin_results | Output returned by each completed plugin. |
| $info.plugin_errors | Plugin names and error messages for failed plugins. |

Plugin failures are displayed as errors and recorded separately. Later plugins
are still attempted; do not assume a report exists just because its uploader ran.

To check packages while temporarily disabling **all** plugins:

~~~powershell
$batchParameters = @{ Path = 'C:\packages'; Options = $options; NoPlugins = $true; PassThruInfo = $true }
$info = Invoke-AUPackageBatch @batchParameters
~~~

This still runs package updates and any configured feed push. It is not a dry run.
Use WhatIf to skip the batch operation entirely.

To regenerate a report from an existing info object without rerunning updates:

Use this in the **same window that holds $info**, or load $savedInfo from RunInfo
as shown earlier and pass -Info $savedInfo instead:

~~~powershell
Invoke-AUPlugin -Name Report -Info $info -Parameters @{
    Type = 'text'
    Path = 'C:\au-reports\second-report.txt'
}
~~~

| Problem | What to check |
| --- | --- |
| Plugin not found | Check spelling and use one of the names in the table, or set PluginPath for your own plugin. |
| Unknown parameter | Check the plugin's parameter names. Settings belong inside that plugin's entry. |
| File or directory not found | Create parent folders and put report generation before uploads or attachments. |
| No packages to commit or release | Git/GitLab/GitReleases normally select pushed packages. Review their Force setting and understand its publishing effects before changing it. |
| Authentication or permission error | Check the job account, token permissions, service endpoint, and expiration. Never paste secrets into a public issue. |
| Git branch or index error | Check out the configured branch and commit or unstage existing work yourself. AU will not reset it for you. |
| Package succeeded but a plugin failed | Check plugin_errors separately from package results. |

For exact parameter lists, use PowerShell help on an installed plugin:

~~~powershell
$module = Get-Module -Name Chocolatey-AU
$pluginFile = Join-Path $module.ModuleBase 'plugins\Report.ps1'
Get-Help -Name $pluginFile -Full
~~~

## 7. Write your own plugin

A custom plugin is an ordinary .ps1 file. It receives the same run information
as the included plugins. You do not need to modify or reinstall AU.

### Create the file

**Run in PowerShell** to create the plugin and output folders:

~~~powershell
New-Item -Path 'C:\au-plugins' -ItemType Directory -Force | Out-Null
New-Item -Path 'C:\au-reports' -ItemType Directory -Force | Out-Null
~~~

**Complete plugin script:** save the following as
**C:\au-plugins\MySummary.ps1**:

~~~powershell
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,

    [string] $Path = 'C:\au-reports\package-summary.txt'
)

$ErrorActionPreference = 'Stop'

$lines = @(
    'Package update summary'
    foreach ($package in $Info.result.all) {
        '{0}: Updated={1}; Error={2}' -f $package.Name, $package.Updated, $package.Error
    }
)

Set-Content -LiteralPath $Path -Value $lines -Encoding UTF8
$Path
~~~

This writes one line per package, including whether it updated and any error.
It does not send anything online.

In the line containing -f, {0}, {1}, and {2} are placeholders filled by the
package name, update status, and error message, respectively. The foreach block
repeats that line for every package.

Info is supplied by AU. Path is your own setting; users can change it without
editing the plugin. Returning Path lets AU record the filename in plugin_results.
Use Write-Verbose or Write-Information for progress messages rather than mixing
them with the values you want to return.

### Try it without updating packages

Create the output folder, then supply a small pretend update result:

~~~powershell
Import-Module -Name Chocolatey-AU -RequiredVersion 1.0.0
New-Item -Path 'C:\au-reports' -ItemType Directory -Force | Out-Null

$sampleInfo = [pscustomobject] @{
    result = [pscustomobject] @{
        all = @(
            [pscustomobject] @{
                Name = 'example-package'
                Updated = $true
                Error = ''
            }
        )
    }
}

Invoke-AUPlugin -Name MySummary -PluginPath 'C:\au-plugins' -Info $sampleInfo -Parameters @{
    Path = 'C:\au-reports\plugin-test.txt'
}

Get-Content -LiteralPath 'C:\au-reports\plugin-test.txt'
~~~

You should see a heading and a line for example-package with Updated=True.
No actual packages are checked or changed by this test.

~~~text
Package update summary
example-package: Updated=True; Error=
~~~

An empty value after Error= means the sample package had no error. To see the
failure format without causing a real failed update, change Error = '' in the
sample data to Error = 'Example download failure' and run the test again.

### Check that failures are visible

In the same window, try a destination folder that does not exist. Change the
example folder name if you already have this one:

~~~powershell
Invoke-AUPlugin -Name MySummary -PluginPath 'C:\au-plugins' -Info $sampleInfo -Parameters @{
    Path = 'C:\au-reports\folder-that-does-not-exist\summary.txt'
}
~~~

This should show a file-writing error, not report success. The plugin deliberately
uses ErrorActionPreference = 'Stop' so write errors propagate to AU.
Use the working output path again after this test.

### Enable it for real runs

Add these entries inside your batch options block:

~~~powershell
PluginPath = 'C:\au-plugins'
MySummary = @{
    Path = 'C:\au-reports\package-summary.txt'
}
~~~

Keep your existing Report and RunInfo entries if you still want them. On the
next batch run, AU looks for MySummary.ps1 in PluginPath, supplies Info and your
Path setting, and records the result.

### Rules for custom plugins

- Match the option name to the filename without .ps1. Start the name with a
  letter and use only letters, numbers, underscores, or hyphens.
- Choose a name different from included plugins and batch settings. Bundled
  plugins take precedence, so an external Report.ps1 will not replace Report.
- Accept a mandatory Info parameter. Do not put Info in the plugin's settings;
  AU supplies it and will reject attempts to replace it.
- Read package details from Info.result.all. Info.packages contains **folder
  paths**, not full package results.
- Receive other inputs as parameters rather than relying on global variables
  or variables in the batch script.
- Return useful values, such as a filename or link. Let failures throw with
  clear messages; do not catch an error and return a success message.
- Treat run information as read-only so later plugins see consistent results.
- Keep secrets out of output and logs.
- Test file writing, then failure handling, before adding any online actions.

Plugins are trusted executable code, not sandboxed extensions. AU cannot undo
an email, upload, commit, or external change a plugin makes. Invoke-AUPlugin
supports WhatIf to skip invoking a plugin; it does not simulate its internals.

Return to the [main guide](../README.md) or consult the
[batch settings reference](../REFERENCE.md#batch-settings).
