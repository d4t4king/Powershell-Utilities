param (
    [Parameter(Mandatory = $true)]
    [string]$Server,

    [Parameter(Mandatory = $false)]
    [int]$Port = 5432
)

$ErrorActionPreference = "Stop"

$tcpClient = $null
$sslStream = $null

try {
    Write-Host "Connecting to ${Server}:${Port}..." -ForegroundColor Cyan

    # Establish TCP connection
    $tcpClient = [System.Net.Sockets.TcpClient]::new()
    $tcpClient.Connect($Server, $Port)

    $networkStream = $tcpClient.GetStream()

    # PostgreSQL SSLRequest packet:
    # Length = 8 bytes
    # SSL request code = 80877103 (0x04D2162F)
    $sslRequest = [byte[]](
        0x00, 0x00, 0x00, 0x08,
        0x04, 0xD2, 0x16, 0x2F
    )

    $networkStream.Write($sslRequest, 0, $sslRequest.Length)
    $networkStream.Flush()

    # PostgreSQL responds with:
    # 'S' = SSL supported
    # 'N' = SSL not supported
    $response = $networkStream.ReadByte()

    if ($response -ne [byte][char]'S') {
        throw "Server did not accept PostgreSQL SSL negotiation."
    }

    Write-Host "PostgreSQL server supports SSL." -ForegroundColor Green

    $validation = [pscustomobject]@{
        Valid        = $false
        PolicyErrors = $null
        ChainStatus  = @()
    }

    $callback = {
        param($sender, $certificate, $chain, $sslPolicyErrors)

        $validation.Valid = ($sslPolicyErrors -eq `
            [System.Net.Security.SslPolicyErrors]::None)

        $validation.PolicyErrors = $sslPolicyErrors.ToString()

        if ($chain) {
            $validation.ChainStatus = @(
                $chain.ChainStatus | ForEach-Object {
                    "$($_.Status): $($_.StatusInformation.Trim())"
                }
            )
        }

        # Return true so the TLS handshake can finish.
        # We report validation separately below.
        return $true
    }

    $sslStream = [System.Net.Security.SslStream]::new(
        $networkStream,
        $false,
        $callback
    )

    # Supplying the hostname is important because it enables
    # certificate name validation.
    $sslStream.AuthenticateAsClient($Server)

    $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
        $sslStream.RemoteCertificate
    )

    Write-Host ""
    Write-Host "Certificate Information" -ForegroundColor Cyan
    Write-Host "-----------------------"
    Write-Host "Subject      : $($cert.Subject)"
    Write-Host "Issuer       : $($cert.Issuer)"
    Write-Host "Thumbprint   : $($cert.Thumbprint)"
    Write-Host "Valid From   : $($cert.NotBefore)"
    Write-Host "Valid Until  : $($cert.NotAfter)"
    Write-Host "TLS Protocol : $($sslStream.SslProtocol)"

    Write-Host ""
    Write-Host "Certificate Validation" -ForegroundColor Cyan
    Write-Host "----------------------"

    if ($validation.Valid) {
        Write-Host "VALID" -ForegroundColor Green
        Write-Host "Certificate chain and hostname validation succeeded."
    }
    else {
        Write-Host "INVALID" -ForegroundColor Red
        Write-Host "Policy Errors: $($validation.PolicyErrors)"

        foreach ($status in $validation.ChainStatus) {
            Write-Host "  $status" -ForegroundColor Yellow
        }
    }
}
catch {
    Write-Host ""
    Write-Host "Connection/SSL check FAILED" -ForegroundColor Red
    Write-Host $_.Exception.Message
}
finally {
    if ($sslStream) {
        $sslStream.Dispose()
    }

    if ($tcpClient) {
        $tcpClient.Dispose()
    }
}