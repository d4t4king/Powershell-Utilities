<#
.SYNOPSIS
Downloads a file with diagnostics suitable for unattended monitoring.

.DESCRIPTION
Performs an HTTP/HTTPS GET on every run, even if the destination already exists.
Downloads to a temporary file beside the destination, then replaces the destination
only after a successful transfer. Parent directories must already exist.
Outputs one result object per input and optionally appends results as JSON lines.
Exit codes: 0 = success, 1 = download/configuration/logging failure,
2 = download succeeded but success email failed. Code 1 takes precedence.
Run as a script, not by dot-sourcing. Use -NonInteractive in Scheduled Tasks.

.PARAMETER Url
HTTP or HTTPS URL. Accepts pipeline strings or an object's Url property.

.PARAMETER Path
Destination filename. Accepts an object's Path property. Use absolute paths in tasks.

.PARAMETER TimeoutSeconds
Request timeout in seconds. DNS resolution can exceed short timeouts on Windows
PowerShell. This is the Invoke-WebRequest timeout, not a strict whole-run deadline.

.PARAMETER LogPath
Optional JSON-lines log. Its parent directory must already exist.
URLs in diagnostics omit user information, query strings and fragments; server
error messages may still contain sensitive information. Protect logs accordingly.

.PARAMETER Credential
Optional HTTP PSCredential. No credentials are requested interactively by this script.

.PARAMETER SendSuccessEmail
Emails a notification after each successful download, not just the first success.

.PARAMETER SmtpServer
SMTP relay hostname. Required with SendSuccessEmail, along with MailFrom and MailTo.

.PARAMETER SmtpPort
SMTP port (default 25). For STARTTLS relays, typically use 587 with SmtpUseSsl.

.PARAMETER SmtpUseSsl
Requires STARTTLS. Implicit TLS on port 465 is not supported by SmtpClient.

.PARAMETER SmtpCredential
Optional SMTP PSCredential. Otherwise uses anonymous relay access, not default credentials.

.PARAMETER MailFrom
Sender email address.

.PARAMETER MailTo
One or more recipient email addresses.

.PARAMETER SmtpTimeoutSeconds
SMTP send timeout in seconds (default 30).

.INPUTS
System.String or objects with Url and Path properties.

.OUTPUTS
PSCustomObject with timestamps, download/email status, HTTP status, size and errors.

.EXAMPLE
.\Download-File.ps1 -Url 'https://example.org/report.csv' -Path 'C:\Monitoring\report.csv' -LogPath 'C:\Monitoring\downloads.jsonl'

.EXAMPLE
.\Download-File.ps1 -Url 'https://example.org/report.csv' -Path 'C:\Monitoring\report.csv' -SendSuccessEmail -SmtpServer 'smtp.example.org' -SmtpPort 587 -SmtpUseSsl -MailFrom 'monitor@example.org' -MailTo 'user@example.org' -SmtpCredential (Import-Clixml 'C:\Monitoring\smtp-credential.xml')
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $Url,

    [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $Path,

    [ValidateRange(1, 2147483647)]
    [int] $TimeoutSeconds = 60,

    [string] $LogPath,
    [PSCredential] $Credential,
    [switch] $SendSuccessEmail,
    [string] $SmtpServer,
    [ValidateRange(1, 65535)]
    [int] $SmtpPort = 25,
    [switch] $SmtpUseSsl,
    [PSCredential] $SmtpCredential,
    [string] $MailFrom,
    [string[]] $MailTo,
    [ValidateRange(1, 2147483)]
    [int] $SmtpTimeoutSeconds = 30
)

begin {
    $exitCode = 0
    $processedInput = $false
    $ProgressPreference = 'SilentlyContinue'

    function Get-FailureDetail {
        param([System.Management.Automation.ErrorRecord] $Failure)

        $messages = New-Object 'System.Collections.Generic.List[string]'
        $exception = $Failure.Exception
        while ($null -ne $exception) {
            $messages.Add(('{0}: {1}' -f $exception.GetType().FullName, $exception.Message))
            $exception = $exception.InnerException
        }
        if ($Failure.ErrorDetails -and $Failure.ErrorDetails.Message) {
            $messages.Add($Failure.ErrorDetails.Message)
        }
        return ('{0}; ErrorId={1}; Category={2}' -f ($messages -join ' -> '),
            $Failure.FullyQualifiedErrorId, $Failure.CategoryInfo.Category)
    }
    $downloadAttempt = {
        $startedAt = [DateTimeOffset]::UtcNow
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $temporaryPath = $null
        $phase = 'Configuration'
        $result = [pscustomobject][ordered]@{
            StartedAt = $startedAt.ToString('o')
            CompletedAt = $null
            DurationSeconds = $null
            Url = '<invalid URL>'
            Path = $Path
            DownloadSucceeded = $false
            HttpStatusCode = $null
            BytesDownloaded = $null
            EmailStatus = 'NotRequested'
            FailurePhase = $null
            Error = $null
            CleanupError = $null
            LogError = $null
        }

        try {
            $requestUri = $null
            if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref] $requestUri) -or
                $requestUri.Scheme -notin @('http', 'https')) {
                throw 'Url must be an absolute HTTP or HTTPS URL.'
            }
            $safeUri = New-Object System.UriBuilder($requestUri)
            $safeUri.UserName = ''
            $safeUri.Password = ''
            $safeUri.Query = ''
            $safeUri.Fragment = ''
            $result.Url = $safeUri.Uri.AbsoluteUri
            if ($requestUri.UserInfo) {
                throw 'Credentials embedded in URLs are not supported. Use -Credential instead.'
            }
            if ($SendSuccessEmail) {
                $result.EmailStatus = 'NotSent'
                if ([string]::IsNullOrWhiteSpace($SmtpServer) -or
                    [string]::IsNullOrWhiteSpace($MailFrom) -or -not $MailTo) {
                    throw 'SendSuccessEmail requires SmtpServer, MailFrom and MailTo.'
                }
                # Validate addresses before downloading rather than failing after replacement.
                $null = New-Object System.Net.Mail.MailAddress($MailFrom)
                foreach ($recipient in $MailTo) {
                    $null = New-Object System.Net.Mail.MailAddress($recipient)
                }
            }

            $phase = 'Destination'
            $destinationPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
            $result.Path = $destinationPath
            $parentPath = [System.IO.Path]::GetDirectoryName($destinationPath)
            if (-not [System.IO.Directory]::Exists($parentPath)) {
                throw "Destination directory does not exist: $parentPath"
            }
            if ([System.IO.Directory]::Exists($destinationPath)) {
                throw "Destination is a directory, not a file: $destinationPath"
            }
            $temporaryPath = Join-Path $parentPath ([System.IO.Path]::GetRandomFileName())

            $phase = 'Download'
            $requestParameters = @{
                Uri = $requestUri
                OutFile = $temporaryPath
                PassThru = $true
                UseBasicParsing = $true
                TimeoutSec = $TimeoutSeconds
                ErrorAction = 'Stop'
            }
            if ($Credential) {
                $requestParameters.Credential = $Credential
            }
            $response = Invoke-WebRequest @requestParameters
            $result.HttpStatusCode = [int] $response.StatusCode
            if ($result.HttpStatusCode -lt 200 -or $result.HttpStatusCode -ge 300) {
                throw "Expected a successful HTTP response, received $($result.HttpStatusCode)."
            }
            $downloadedFile = Get-Item -LiteralPath $temporaryPath -ErrorAction Stop
            $result.BytesDownloaded = $downloadedFile.Length
            # Reject incomplete responses, including unsolicited partial-content responses.
            if ($result.HttpStatusCode -eq 206) {
                throw 'Received HTTP 206 Partial Content without requesting a range; the file may be incomplete.'
            }
            $contentLength = $response.Headers['Content-Length']
            $contentEncoding = $response.Headers['Content-Encoding']
            if ($contentLength -and -not $contentEncoding -and
                $downloadedFile.Length -ne [long] ($contentLength | Select-Object -First 1)) {
                throw "Incomplete download: expected $contentLength bytes, received $($downloadedFile.Length)."
            }

            $phase = 'ReplaceDestination'
            if ([System.IO.File]::Exists($destinationPath)) {
                [System.IO.File]::Replace($temporaryPath, $destinationPath, [System.Management.Automation.Language.NullString]::Value)
            } else {
                [System.IO.File]::Move($temporaryPath, $destinationPath)
            }
            $temporaryPath = $null
            $result.DownloadSucceeded = $true

            if ($SendSuccessEmail) {
                $phase = 'SuccessEmail'
                $message = $null
                $smtpClient = $null
                try {
                    $message = New-Object System.Net.Mail.MailMessage
                    $message.From = New-Object System.Net.Mail.MailAddress($MailFrom)
                    foreach ($recipient in $MailTo) {
                        $message.To.Add($recipient)
                    }
                    $message.Subject = "Download succeeded on $([Environment]::MachineName)"
                    $message.Body = "URL: $($result.Url)`r`nFile: $destinationPath`r`nHTTP status: $($result.HttpStatusCode)`r`nBytes: $($result.BytesDownloaded)`r`nStarted (UTC): $($result.StartedAt)"
                    $smtpClient = New-Object System.Net.Mail.SmtpClient($SmtpServer, $SmtpPort)
                    $smtpClient.EnableSsl = $SmtpUseSsl.IsPresent
                    $smtpClient.UseDefaultCredentials = $false
                    $smtpClient.Timeout = $SmtpTimeoutSeconds * 1000
                    if ($SmtpCredential) {
                        $smtpClient.Credentials = $SmtpCredential.GetNetworkCredential()
                    }
                    $smtpClient.Send($message)
                    $result.EmailStatus = 'Sent'
                } finally {
                    if ($message) { $message.Dispose() }
                    if ($smtpClient) { $smtpClient.Dispose() }
                }
            }
        } catch {
            $result.FailurePhase = $phase
            $result.Error = Get-FailureDetail $_
            if ($phase -eq 'Download' -and $_.Exception.Response) {
                $result.HttpStatusCode = [int] $_.Exception.Response.StatusCode
            }
            if ($phase -eq 'SuccessEmail') {
                $result.EmailStatus = 'Failed'
                $result.Error = "SMTP server=$SmtpServer; Port=$SmtpPort; STARTTLS=$($SmtpUseSsl.IsPresent); TimeoutSeconds=$SmtpTimeoutSeconds; $($result.Error)"
                if ($exitCode -eq 0) { $exitCode = 2 }
            } else {
                $exitCode = 1
            }
            Write-Error "[$phase] URL=$($result.Url); Path=$($result.Path); HTTP=$($result.HttpStatusCode); TimeoutSeconds=$TimeoutSeconds; $($result.Error)" -ErrorAction Continue
        } finally {
            if ($temporaryPath -and [System.IO.File]::Exists($temporaryPath)) {
                try {
                    Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction Stop
                } catch {
                    $result.CleanupError = Get-FailureDetail $_
                    $exitCode = 1
                    Write-Error "[Cleanup] Temporary file=$temporaryPath; $($result.CleanupError)" -ErrorAction Continue
                }
            }
            $timer.Stop()
            $result.CompletedAt = [DateTimeOffset]::UtcNow.ToString('o')
            $result.DurationSeconds = [Math]::Round($timer.Elapsed.TotalSeconds, 3)
        }

        if ($LogPath) {
            try {
                $result | ConvertTo-Json -Compress | Add-Content -LiteralPath $LogPath -Encoding UTF8 -ErrorAction Stop
            } catch {
                $result.LogError = Get-FailureDetail $_
                $exitCode = 1
                Write-Error "[Logging] LogPath=$LogPath; $($result.LogError)" -ErrorAction Continue
            }
        }
        Write-Output $result
    }

}

process {
    $processedInput = $true
    . $downloadAttempt
}

end {
    # Windows PowerShell -File skips process when there is no pipeline input.
    # The internal block runs in script scope to retain the aggregate exit code.
    if (-not $processedInput) {
        . $downloadAttempt
    }
    exit $exitCode
}
