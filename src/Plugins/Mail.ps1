[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [object] $Info,
    [Parameter(Mandatory)]
    [string] $To,
    [Parameter(Mandatory)]
    [string] $From,
    [Parameter(Mandatory)]
    [string] $Server,
    [pscredential] $Credential,
    [ValidateRange(1, 65535)]
    [int] $Port = 587,
    [string[]] $Attachment,
    [switch] $EnableSsl,
    [string] $UserMessage,
    [switch] $SendAlways
)

if ($Info.error_count.total -eq 0 -and -not $SendAlways) {
    Write-Information 'Mail not sent: no errors.'
    return
}
$message = [Net.Mail.MailMessage]::new($From, $To)
$smtp = [Net.Mail.SmtpClient]::new($Server, $Port)
try {
    $message.Subject = 'AU: {0} errors during update' -f $Info.error_count.total
    $message.Body = (@($UserMessage) + @($Info.stats) + @($Info.error_info)) -join [Environment]::NewLine
    foreach ($file in $Attachment) {
        $message.Attachments.Add([Net.Mail.Attachment]::new((Get-Item -LiteralPath $file -ErrorAction Stop).FullName))
    }
    if ($Credential) {
        $smtp.Credentials = $Credential.GetNetworkCredential()
    }
    $smtp.EnableSsl = [bool] $EnableSsl
    $smtp.Send($message)
}
finally {
    $message.Dispose()
    $smtp.Dispose()
}
'Mail sent to ' + $To
