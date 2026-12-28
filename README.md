# Powershell-Utilities
Basic utilities written in powershell.

### Compare-Groups.ps1
> Compares the group membership for the 2 specified users.

### Compare-MD5Sum.ps1
> Similar to the linux `md5sum` utility, this script gets the MD5 hash of a file and/or compares the hash with the *.asc/.md5 file.

### Compare-Hash.ps1
> Calculates or verifies a file hash using MD5, SHA1, SHA256, SHA384, or SHA512.

### Dump-GroupMembers.ps1
> Dumps the members of the specified EntraID group.  

### Get-OSVersion.ps1
> Gets the OS version for the device on which the script is run. Currently displays the numberical version number.
* TODO: Show the human readable name: Windows 11, Windows Server 2025, etc.

### Get-SIDFromUser.ps1
> Gets the AD SID for a specified user in the specified domain.  (See detailed documentation.)
* TODO: Make it work with EntraID.

### Download-File.ps1
> Attempts a full HTTP/HTTPS download on every run for unattended monitoring. Compatible with Windows PowerShell 5.1 and PowerShell 7+.

```powershell
.\Download-File.ps1 -Url 'https://example.org/report.csv' -Path 'C:\Monitoring\report.csv' -TimeoutSeconds 60 -LogPath 'C:\Monitoring\downloads.jsonl'
```

The destination and log directories must already exist. Successful transfers replace the destination; failed transfers preserve it and remove temporary files. Empty files are valid. This checks HTTP downloadability, not whether the content is the expected file (for example, a login page can return HTTP 200). Results are pipeline objects; `-LogPath` appends timestamped JSON lines, including HTTP status, byte count, failure phase and exception details. Protect logs: server-generated errors may contain sensitive data, although displayed URLs omit credentials, queries and fragments. Request timeouts are not strict whole-run deadlines.

For a Windows Scheduled Task, use:

- **Program/script:** the full path to `powershell.exe` (5.1) or `pwsh.exe` (7+).
- **Arguments:** `-NoProfile -NonInteractive -File "C:\IT\code\scripts\PowerShell\PowerShell-Utilities\Download-File.ps1" -Url "https://example.org/report.csv" -Path "C:\Monitoring\report.csv" -LogPath "C:\Monitoring\downloads.jsonl"`
- Run under an account with network and destination/log write access. Use absolute paths and configure **Do not start a new instance** if the task is already running. Configure a periodic trigger and a task time limit suitable for the request and email timeouts. Follow your organization's script-signing/execution policy.

Task exit codes (Last Run Result): **0** = download and any requested email succeeded; **1** = download, configuration, cleanup or logging failed; **2** = download succeeded but email failed. With pipeline input, code 1 takes precedence over code 2. Invoke as a script, not by dot-sourcing.

Optional success email (sent after **every** successful transfer):

```powershell
.\Download-File.ps1 -Url 'https://example.org/report.csv' -Path 'C:\Monitoring\report.csv' -SendSuccessEmail -SmtpServer 'smtp.example.org' -SmtpPort 587 -SmtpUseSsl -MailFrom 'monitor@example.org' -MailTo 'user@example.org' -SmtpCredential (Import-Clixml 'C:\Monitoring\smtp-credential.xml')
```

`-SmtpUseSsl` requires STARTTLS; implicit TLS on port 465 is unsupported. SMTP uses anonymous access unless `-SmtpCredential` is provided. Relays requiring OAuth are not supported by this built-in SMTP client. HTTP authentication optionally accepts `-Credential`. Do not put passwords in task arguments. For Windows unattended credentials, export a `PSCredential` with `Export-Clixml` **as the task account on the task computer**, restrict the file's ACL, and import it from a small task wrapper script. Windows DPAPI protects that credential only for the same user/computer. Never commit credential files.

Run `.\Download-File.Tests.ps1` for isolated loopback HTTP/SMTP integration tests under each installed Windows PowerShell/PowerShell 7 runtime. No external services or additional modules are required.

### Get-UserFromSID.ps1
> Gets the user name from the specified SID in the specirfied domain.  (See detaied documentation.)
* TODO: Make it work with EntraID.

#### TODO
* [ ] Update the README
* [ ] List groups for which a specified user (ID?) is a member
* [ ] Search a list of groups for a member (name)
* [x] Get User from Entra Object ID