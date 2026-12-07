<#
    .SYSNOPSIS
        Checks if the current user is admin on the box.

    .DESCRIPTION
        Checks if the current user is admin on the box.

#>

#[CmdletBinding]
Param()

$id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$p = New-Object System.Security.Principal.WindowsPrincipal($id)
if ($p.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $true
} else {
    $false
}