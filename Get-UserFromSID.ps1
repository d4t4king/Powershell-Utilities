<#
    .SYNOPSIS
    Gets the username from the SID

    .DESCRIPTION
    Translates a Windows Security Identifier (SID) into its corresponding NT account (username).

    .PARAMETER SID
    [string] The SID to lookup for the username. Mandatory. Accepts pipeline input by value or by property name.

    .INPUTS
    System.String
    You can pipe a SID (or an object with a SID-mapped property) to this script.

    .OUTPUTS
    System.String
    The resolved NT account name (DOMAIN\Username) for the specified SID.

    .EXAMPLE
    PS> .\Get-UserFromSID.ps1 -SID "S-1-5-21-1234567890-1234567890-1234567890-1001"

    Resolves the username for the specified SID.

    .EXAMPLE
    PS> "S-1-5-21-1234567890-1234567890-1234567890-1001" | .\Get-UserFromSID.ps1

    Pipes a SID into the script to resolve the corresponding username.
#>

Param(
    [parameter(Mandatory = $True,
        HelpMessage = "The SID of the user to lookup.",
        ValueFromPipeline = $true,
        ValueFromPipelineByPropertyName = $true)]
    [String] $SID
)

if ($SID -match "S-1-5-\d{2}-\d{8}-\d{10}-\d{10}-\d{8,10}") {
    $objSID = New-Object System.Security.Principal.SecurityIdentifier($SID)
    $objUser = $objSID.Translate([System.Security.Principal.NTAccount])
    $objUser.Value
} else {
    $errorObj = New-Object System.FormatException("SID ($SID) not recognized as a user SID.  Maybe a group GUID?")
    Throw $errorObj
}
