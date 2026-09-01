<#
    .SYNOPSIS
    Compares the group membership for the 2 specified users.

    .DESCRIPTION
    Connects to Microsoft Entra ID (using the Microsoft.Entra module) and retrieves the group
    memberships for two users, then compares the two membership lists and reports which groups
    are common to both users and which are unique to each.

    .PARAMETER UserOne
    [string] The first user to compare (UPN or object ID accepted by Get-EntraUserMembership). Mandatory.

    .PARAMETER UserTwo
    [string] The second user to compare (UPN or object ID accepted by Get-EntraUserMembership). Mandatory.

    .INPUTS
    None. This script does not accept pipeline input.

    .OUTPUTS
    Microsoft.Graph.PowerShell.Models comparison objects (from Compare-Object), showing group IDs
    that are equal, or unique to -UserOne (SideIndicator '<=') or -UserTwo (SideIndicator '=>').

    .EXAMPLE
    PS> .\Compare-Groups.ps1 -UserOne alice@contoso.com -UserTwo bob@contoso.com

    Compares the group memberships of alice@contoso.com and bob@contoso.com.

    .EXAMPLE
    N/A - This script does not accept pipeline input by default (-UserOne and -UserTwo are not bound
    from the pipeline). The workaround below splats a piped hashtable onto the parameters, but this
    is not native pipeline support and may produce unpredictable results.

    PS> @{UserOne='alice@contoso.com'; UserTwo='bob@contoso.com'} | ForEach-Object { .\Compare-Groups.ps1 @_ }
#>

Param(
    [parameter(Mandatory=$True,
        ValueFromPipeline=$False,
        ValueFromPipelineByPropertyName=$False,
        HelpMessage="The first user to compare.")]
    [string] $UserOne,
    [parameter(Mandatory=$True,
        ValueFromPipeline=$False,
        ValueFromPipelinebyPropertyName=$False,
        HelpMessage="The second user to compare")]
    [string] $UserTwo
)

If (Get-Module -ListAvailable -Name 'Microsoft.Entra') {
    Write-Host "Microsoft.Entra module installed" -ForegroundColor Green
} else {
    Write-Host "Microsoft.Entra module must be installed prior to running this script." -ForegroundColor Red
    Exit
}

Connect-Entra -Scopes 'User.Read.All' -NoWelcome

$userOneGuids = Get-EntraUserMembership -UserId $UserOne | Select-Object 'Id'
$count1 = ($userOneGuids | Measure-Object).Count
Write-Host "$UserOne has $count1 group memberships."

$userTwoGuids = Get-EntraUserMembership -UserId $UserTwo | Select-Object 'Id'
$count2 = ($userTwoGuids | Measure-Object).Count
Write-Host "$UserTwo has  $count2 group memberships."

Compare-Object -ReferenceObject $userOneGuids -DifferenceObject $userTwoGuids -IncludeEqual
