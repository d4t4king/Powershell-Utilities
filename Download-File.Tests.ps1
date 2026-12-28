# Runs isolated loopback HTTP/SMTP checks without external services or test modules.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot 'Download-File.ps1'
$testDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ('Download-File.Tests-' + [Guid]::NewGuid())
$jobs = @()
$checkCount = 0

function Assert-Condition {
    param([bool] $Condition, [string] $Description)
    if (-not $Condition) { throw "Assertion failed: $Description" }
}

function Invoke-MonitorCheck {
    param(
        [string] $Runtime,
        [string] $Url,
        [string[]] $ExtraArguments = @(),
        [int] $ExpectedExitCode = 0,
        [switch] $Pipeline,
        [switch] $FailLogging
    )
    $logPath = Join-Path $testDirectory 'results.jsonl'
    if (Test-Path -LiteralPath $logPath) {
        Remove-Item -LiteralPath $logPath
    }
    if ($FailLogging) { $logPath = $testDirectory }
    $arguments = @('-NoProfile', '-NonInteractive')
    if ($Pipeline) {
        $command = "@([pscustomobject]@{ Url='$baseUrl/missing'; Path='$destinationPath' }, [pscustomobject]@{ Url='$baseUrl/ok'; Path='$destinationPath' }) | & '$scriptPath' -LogPath '$logPath'"
        $arguments += @('-Command', $command)
    } else {
        $arguments += @('-File', $scriptPath, '-Url', $Url, '-Path', $destinationPath,
            '-LogPath', $logPath) + $ExtraArguments
    }
    Write-Host "Checking $Runtime : $Url (pipeline=$($Pipeline.IsPresent))"
    # Windows PowerShell represents native stderr as error records; capture it for assertions.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = & $Runtime @arguments 2>&1 | Out-String
        $actualExitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousPreference
    }
    Assert-Condition ($actualExitCode -eq $ExpectedExitCode) "exit $ExpectedExitCode, got $actualExitCode. $output"
    if ($FailLogging) {
        Assert-Condition ($output -match '\[Logging\]' -and $output -match 'LogError') 'logging failure is reported explicitly'
        $script:checkCount++
        return
    }
    Assert-Condition (Test-Path -LiteralPath $logPath) "result log exists for $Url, arguments: $($arguments -join ' '). $output"
    $results = @(Get-Content -LiteralPath $logPath | ForEach-Object { $_ | ConvertFrom-Json })
    Assert-Condition ($results.Count -gt 0) 'at least one structured result'
    foreach ($result in $results) {
        Assert-Condition ($result.StartedAt -and $result.CompletedAt -and $null -ne $result.DurationSeconds) 'timing diagnostics'
    }
    $script:checkCount++
    return $results
}

try {
    $null = New-Item -ItemType Directory -Path $testDirectory
    foreach ($protocol in @('Http', 'Smtp')) {
        $jobs += Start-Job -ArgumentList $protocol, $testDirectory -ScriptBlock {
            param($Protocol, $Directory)
            $ErrorActionPreference = 'Stop'
            $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
            try {
                $listener.Start()
                Set-Content -LiteralPath (Join-Path $Directory "$Protocol.port") -Value $listener.LocalEndpoint.Port
                while ($true) {
                    $connection = $listener.AcceptTcpClientAsync()
                    while (-not $connection.IsCompleted) { Start-Sleep -Milliseconds 50 }
                    $client = $connection.GetAwaiter().GetResult()
                    try {
                        $stream = $client.GetStream()
                        $reader = New-Object System.IO.StreamReader($stream)
                        $writer = New-Object System.IO.StreamWriter($stream)
                        $writer.NewLine = "`r`n"
                        $writer.AutoFlush = $true
                        if ($Protocol -eq 'Http') {
                            $request = $reader.ReadLine()
                            while ($reader.ReadLine()) {}
                            $route = ([Uri] ('http://localhost' + ($request -split ' ')[1])).AbsolutePath
                            $status = '200 OK'
                            $body = 'download fixture'
                            $headers = ''
                            switch ($route) {
                                '/missing' { $status = '404 Not Found'; $body = 'fixture not found' }
                                '/empty' { $body = '' }
                                '/partial' { $status = '206 Partial Content' }
                                '/redirect' { $status = '302 Found'; $headers = "Location: /ok`r`n" }
                                '/slow' { Start-Sleep -Seconds 3 }
                            }
                            $length = $body.Length
                            if ($route -eq '/truncated') { $length += 100 }
                            $writer.Write("HTTP/1.1 $status`r`n${headers}Content-Length: $length`r`nContent-Type: application/octet-stream`r`nConnection: close`r`n`r`n$body")
                        } else {
                            $writer.WriteLine('220 localhost test relay')
                            $receivingBody = $false
                            $messageLines = New-Object 'System.Collections.Generic.List[string]'
                            while ($null -ne ($line = $reader.ReadLine())) {
                                if ($receivingBody) {
                                    if ($line -eq '.') {
                                        Set-Content -LiteralPath (Join-Path $Directory 'message.txt') -Value $messageLines
                                        $receivingBody = $false
                                        $writer.WriteLine('250 accepted')
                                    } else {
                                        $messageLines.Add($line)
                                    }
                                } elseif ($line -eq 'DATA') {
                                    $receivingBody = $true
                                    $writer.WriteLine('354 send message')
                                } elseif ($line -eq 'QUIT') {
                                    $writer.WriteLine('221 goodbye')
                                    break
                                } elseif ($line -like 'MAIL FROM:*reject@example.test*') {
                                    $writer.WriteLine('550 sender rejected by test relay')
                                } else {
                                    $writer.WriteLine('250 OK')
                                }
                            }
                        }
                    } catch {
                        # A timeout intentionally disconnects the HTTP client before the reply.
                        if ($Protocol -ne 'Http' -or $route -ne '/slow') { throw }
                    } finally {
                        $client.Dispose()
                    }
                }
            } finally {
                $listener.Stop()
            }
        }
    }

    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while (-not ((Test-Path (Join-Path $testDirectory 'Http.port')) -and
        (Test-Path (Join-Path $testDirectory 'Smtp.port')))) {
        if ([DateTime]::UtcNow -gt $deadline -or @($jobs | Where-Object State -eq 'Failed').Count) {
            $jobs | Receive-Job
            throw 'Loopback fixtures did not start.'
        }
        Start-Sleep -Milliseconds 100
    }
    $baseUrl = 'http://127.0.0.1:' + (Get-Content (Join-Path $testDirectory 'Http.port'))
    $smtpPort = Get-Content (Join-Path $testDirectory 'Smtp.port')
    $destinationPath = Join-Path $testDirectory 'download.txt'
    $runtimes = @(Get-Command pwsh.exe, powershell.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -Unique)
    Assert-Condition ($runtimes.Count -gt 0) 'a PowerShell runtime is available'

    foreach ($runtime in $runtimes) {
        if (Test-Path -LiteralPath $destinationPath) {
            Remove-Item -LiteralPath $destinationPath
        }
        $result = Invoke-MonitorCheck $runtime "$baseUrl/ok"
        Assert-Condition ($result.DownloadSucceeded -and (Test-Path -LiteralPath $destinationPath)) 'new destination created'
        foreach ($route in @('ok', 'redirect')) {
            Set-Content -LiteralPath $destinationPath -Value 'original'
            $result = Invoke-MonitorCheck $runtime "$baseUrl/$route"
            Assert-Condition ($result.DownloadSucceeded -and $result.HttpStatusCode -eq 200 -and
                $result.BytesDownloaded -eq 16) 'successful transfer diagnostics'
            Assert-Condition ((Get-Content -LiteralPath $destinationPath -Raw) -eq 'download fixture') 'destination replaced with exact content'
        }
        $result = Invoke-MonitorCheck $runtime "$baseUrl/empty"
        Assert-Condition ($result.DownloadSucceeded -and $result.BytesDownloaded -eq 0) 'empty file accepted'

        foreach ($route in @('missing', 'partial', 'truncated')) {
            Set-Content -LiteralPath $destinationPath -Value 'preserve me' -NoNewline
            $result = Invoke-MonitorCheck $runtime "$baseUrl/$route" -ExpectedExitCode 1 -ExtraArguments @('-TimeoutSeconds', '2')
            Assert-Condition (-not $result.DownloadSucceeded -and $result.Error -and
                $result.FailurePhase -eq 'Download') 'informative download failure'
            if ($route -eq 'missing') {
                Assert-Condition ($result.HttpStatusCode -eq 404) '404 recorded'
            }
            Assert-Condition ((Get-Content -LiteralPath $destinationPath -Raw) -eq 'preserve me') 'failed download preserves destination'
        }
        $result = Invoke-MonitorCheck $runtime 'file:///unsupported' -ExpectedExitCode 1
        Assert-Condition ($result.FailurePhase -eq 'Configuration') 'unsupported URL rejected'
        $result = Invoke-MonitorCheck $runtime "$baseUrl/missing?token=private-fixture-token" -ExpectedExitCode 1
        Assert-Condition ($result.Url -eq "$baseUrl/missing") 'structured URL diagnostics omit query secrets'
        $existingDestination = $destinationPath
        try {
            $destinationPath = Join-Path $testDirectory 'missing-parent\file.txt'
            $result = Invoke-MonitorCheck $runtime "$baseUrl/ok" -ExpectedExitCode 1
            Assert-Condition ($result.FailurePhase -eq 'Destination' -and $result.Error -match 'directory does not exist') 'missing parent directory diagnosed'
        } finally {
            $destinationPath = $existingDestination
        }
        Invoke-MonitorCheck $runtime "$baseUrl/ok" -FailLogging -ExpectedExitCode 1
        $result = Invoke-MonitorCheck $runtime "$baseUrl/ok" -ExtraArguments @('-SendSuccessEmail') -ExpectedExitCode 1
        Assert-Condition ($result.FailurePhase -eq 'Configuration' -and -not $result.DownloadSucceeded) 'email configuration validated before transfer'

        $emailArguments = @('-SendSuccessEmail', '-SmtpServer', '127.0.0.1', '-SmtpPort', $smtpPort,
            '-MailFrom', 'monitor@example.test', '-MailTo', 'recipient@example.test')
        $result = Invoke-MonitorCheck $runtime "$baseUrl/ok" -ExtraArguments $emailArguments
        Assert-Condition ($result.DownloadSucceeded -and $result.EmailStatus -eq 'Sent') 'success email delivered to loopback relay'
        Assert-Condition ((Get-Content (Join-Path $testDirectory 'message.txt') -Raw) -match 'Download succeeded') 'email has success subject'
        $result = Invoke-MonitorCheck $runtime "$baseUrl/ok" -ExtraArguments @('-SendSuccessEmail',
            '-SmtpServer', '127.0.0.1', '-SmtpPort', $smtpPort, '-MailFrom', 'reject@example.test',
            '-MailTo', 'recipient@example.test', '-SmtpTimeoutSeconds', '1') -ExpectedExitCode 2
        Assert-Condition ($result.DownloadSucceeded -and $result.EmailStatus -eq 'Failed' -and
            $result.FailurePhase -eq 'SuccessEmail' -and $result.Error -match "Port=$smtpPort") 'email failure distinguished with SMTP connection details'
        $results = Invoke-MonitorCheck $runtime -Pipeline -ExpectedExitCode 1
        Assert-Condition ($results.Count -eq 2 -and -not $results[0].DownloadSucceeded -and
            $results[1].DownloadSucceeded) 'pipeline processes both inputs and retains failure exit code'
        $result = Invoke-MonitorCheck $runtime "$baseUrl/slow" -ExtraArguments @('-TimeoutSeconds', '1') -ExpectedExitCode 1
        Assert-Condition ($result.FailurePhase -eq 'Download') 'timeout diagnosed'
        Start-Sleep -Seconds 3
        Assert-Condition (@(Get-ChildItem $testDirectory -File | Where-Object {
            $_.Name -notin @('Http.port', 'Smtp.port', 'message.txt', 'download.txt', 'results.jsonl')
        }).Count -eq 0) 'no temporary downloads left behind'
        Write-Host "PASS: $runtime"
    }
    Write-Host "Passed $checkCount integration cases."
} finally {
    foreach ($job in $jobs) {
        Stop-Job -Job $job -ErrorAction Continue
        Remove-Job -Job $job -Force -ErrorAction Continue
    }
    if (Test-Path -LiteralPath $testDirectory) {
        Remove-Item -LiteralPath $testDirectory -Recurse -Force
    }
}

exit 0
