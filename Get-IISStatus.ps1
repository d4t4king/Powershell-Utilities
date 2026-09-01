<#
    .SYNOPSIS
        Retrieves the status of IIS services on the local machine.

    .DESCRIPTION
        Checks the status of the core IIS-related Windows services (W3SVC, IISADMIN, WAS,
        NetTcpPortSharing) along with their service dependencies, printing each with a
        color-coded status (green/yellow running, red stopped). Also lists all IIS websites
        configured on the local machine via the WebAdministration module.

    .INPUTS
        None. This script does not accept pipeline input.

    .OUTPUTS
        Microsoft.IIs.PowerShell.Framework.ConfigurationElement
        Console status messages plus the collection of website objects returned by Get-Website.

    .EXAMPLE
        PS> .\Get-IISStatus.ps1

        Displays the status of IIS services and dependencies, and lists all configured websites.
#>

[CmdletBinding()]
Param()

$iisServices = Get-Service -Name W3SVC,IISADMIN,WAS,NetTcpPortSharing -ErrorAction SilentlyContinue
foreach ($service in $iisServices) {
    foreach ($parentSvc in ($service.ServicesDependedOn | Sort-Object -Property Name)) {
        if ($parentSvc.Status -eq 'Stopped') {
            Write-Host "- $($parentSvc.Name): $($parentSvc.Status)" -ForegroundColor Red
        } else {
            Write-Host "- $($parentSvc.Name): $($parentSvc.Status)" -ForegroundColor Yellow
        }
    }
    if ($service.Status -eq 'Stopped') {
        Write-Host "  \_ $($service.Name): $($service.Status)" -ForegroundColor Red
    } else {
        Write-Host "  \_ $($service.Name): $($service.Status)" -ForegroundColor Green
    }
}

Import-Module WebAdministration #-ErrorAction SilentlyContinue
$websites = Get-Website
$websites
