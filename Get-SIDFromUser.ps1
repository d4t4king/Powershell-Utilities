<#
    .SYNOPSIS   
        Gets the SID for the designated user.

    .DESCRIPTION
        Resolves the SID for a user, supporting three lookup modes via parameter sets: a domain
        user (default), a local user/built-in account (-Local), or an Entra ID user (-Entra).

    .PARAMETER Username
        [string] The username to look up. Mandatory in all parameter sets.

    .PARAMETER CanonicalName
        [string] The canonical name for the user to lookup. Optional. Valid in the "Domain" and "Entra" parameter sets.

    .PARAMETER SamAccountName
        [string] The samAccountName for the user to lookup. Optional. Valid in the "Domain" parameter set.

    .PARAMETER UserDomain
        [string] The domain of the username. Optional, defaults to "TESTDOMAIN". Valid in the "Domain" parameter set.

    .PARAMETER Local
        [switch] Use this switch for local users (like BUILT-IN/Administrator). Valid in the "Local" parameter set.

    .PARAMETER Entra
        [switch] Use this switch to force a connection to Microsoft Graph (if needed) to collect data
        from Entra ID, instead of an on-premises directory service. Valid in the "Entra" parameter set.

    .INPUTS
        None. This script does not accept pipeline input.

    .OUTPUTS
        System.String
        The resolved SID value for the specified user.

    .EXAMPLE
        PS> .\Get-SIDFromUser.ps1 -Username jdoe -UserDomain CONTOSO

        Resolves the SID for the domain user CONTOSO\jdoe.

    .EXAMPLE
        PS> .\Get-SIDFromUser.ps1 -Username Administrator -Local

        Resolves the SID for the local built-in Administrator account.

    .EXAMPLE
        N/A - This script does not accept pipeline input by default (-Username is not bound from the
        pipeline). The workaround below splats a piped hashtable onto the parameters, but this is not
        native pipeline support and may produce unpredictable results.

        PS> @{Username='jdoe'} | ForEach-Object { .\Get-SIDFromUser.ps1 @_ -Entra }
#>

[CmdletBinding(DefaultParameterSetName = "Entra")]
Param(
    [parameter(Mandatory = $True, 
        HelpMessage = "The username to look up.",
        ParameterSetName = "Domain")]
    [parameter(Mandatory = $True,
        ParameterSetName = "Local")]
    [parameter(Mandatory = $True,
        ParameterSetName = "Entra")]
    [String] $Username,

    [parameter(Mandatory = $False,
        HelpMessage = "The canonical name for the user to lookup.",
        ParameterSetName = "Domain")]
    [parameter(Mandatory = $False,
        ParameterSetName = "Entra")]
    [string] $CanonicalName,

    [parameter(Mandatory = $False,
        HelpMessage = "The samAccountName for the user to lookup.",
        ParameterSetName = "Domain")]
    [string] $SamAccountName,

    [parameter(Mandatory=$False, 
        HelpMessage = "The domain of the username.  Defaults to `"TESTDOMAIN`".",
        ParameterSetName = "Domain")]
    [string] $UserDomain = "TESTDOMAIN",
    
    [parameter(Mandatory=$False, 
        HelpMessage="Use this switch for local users (like BUILT-IN/Administrator).",
        ParameterSetName = "Local")]
    [switch] $Local = $false,

    [parameter(Mandatory=$False, 
        ParameterSetName = "Entra",
        HelpMessage = "Use this switch to force a connection to Microsoft Graph (if needed) to collect data from EntraID, instead of an on-premises directory service.")]
    [switch] $Entra = $false
)

function Install-ModuleIfNotInstalled {
    Param(
        [parameter(Mandatory = $true,
            ValueFromPipeline = $false,
            ValueFromPipelineByPropertyName = $false)]
        [string] $moduleName
    )

    if (-not (Get-Module -Name $moduleName -ListAvailable)) {
        Write-Host "Module $moduleName not found.  Attempting to install from PSGallery...."

        # Check for admin rights if installing for all users
        # Impelement this checK?
        # If running with out admin, install with -Scope CurrentUser to avoid permission issues.
        try {
            Install-Module -Name $moduleName -Scope CurrentUser -Force -Verbose
            Write-Host "Successfully installed $moduleName."
        } catch {
            Write-Warning "Failed to install $moduleName in CurrentUser scope.  You may need Administrator priviledges to install it globally."
            Write-Warning $_.Exception.Message
        }
    } else {
        Write-Verbose "Module $moduleName is already installed."
    }

    # Import the module for the current session
    Import-Module -Name $moduleName
}
function Test-HasMgContext {
    # Define the required scopes
    $RequiredScopes = "User.Read.All", "Group.Read.All", "GroupMember.Read.All"

    # Check if a connection exists and has the necessary scopes
    try {

        $Context = Get-MgContext -ErrorAction Stop
        $CurrentScopes = $Context.Scopes

        # Check if all required scopes are present in the current session
        $HasRequiredScopes = $RequiredScopes | ForEach-Object { $_ } | Where-Object { $CurrentScopes -contains $_ }

        if ($null -eq $Context) {
            #Write-Host "Not connected to Microsoft Graph. Connecting now..."
            #Connect-MgGraph -Scopes $RequiredScopes -NoWelcome
            Write-Host "Not connected to Microsoft Graph."
        } elseif ($HasRequiredScopes.Count -ne $RequiredScopes.Count) {
            #Write-Host "Connected, but missing required scopes. Reconnecting with full scopes..."
            #Connect-MgGraph -Scopes $RequiredScopes -NoWelcome
            # Make this a true "Test" (no actual "doing")
            Write-Host "Connected, but missing required scopes."
        } else {
            Write-Verbose "Already connected to Microsoft Graph with the necessary scopes."
        }
    } catch {
        # If Get-MgContext fails (e.g., no connection), connect
        #Write-Host "An error occurred while checking connection (possibly not connected). Connecting now..."
        #Connect-MgGraph -Scopes $RequiredScopes -NoWelcome
        $errorObj = New-Object System.FormatException("There was an unknown error.")
        Throw $errorObj
    }

    # Verify the final connection
    Get-MgContext | Format-List

}

$objUser = ''

# try {
if ($Local) {
    $objUser = New-Object System.Security.Principal.NTAccount($Username)
    Write-Verbose "objUser is of type $($objUser.GetType()) and has a value of $objUser."
} elseif ($Entra) {
    if (-not (Test-HasMgContext)) {
        Connect-MgGraph -Scopes 'User.Read.All' -NoWelcome
    }
} else {
    $objUser = New-Object System.Security.Principal.NTAccount($userDomain, $Username)
    Write-Verbose "objUser is of type $($objUser.GetType()) and has a value of $objUser."
}
$strSID = $objUser.Translate([System.Security.Principal.SecurityIdentifier])
$strSID.Value
# } 
# catch [System.Management.Automation.MethodInvocationException] {
#     # If we get this error, it is likely that the user is an Entra user (instead of an on-prem AD domain user).
#     # Throw an error and move on.  Ask the user to specify the -Entra command line option.
#     Write-Warning "It is likely that this user ($Username) is an Entra user.  Try the '-Entra' command line option.  Error details below."
#     throw [System.Management.Automation.MethodInvocationException]
# }

