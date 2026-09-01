<#
    .SYNOPSIS
    Gets the OS version from the kernel32.dll.

    .DESCRIPTION
    Defines and invokes a P/Invoke wrapper around the Win32 GetVersion() function in kernel32.dll
    to determine the major version, minor version, and build number of the operating system, then
    prints that value alongside the equivalent version reported by [environment]::OSVersion and by
    the Win32_OperatingSystem WMI/CIM class for comparison.

    .INPUTS
    None. This script does not accept pipeline input.

    .OUTPUTS
    System.String
    Prints the kernel32-reported version/build, the .NET environment OS version, and the WMI/CIM
    reported version.

    .EXAMPLE
    PS> .\Get-OSVersion.ps1

    Displays the OS version determined via kernel32.dll, [environment]::OSVersion, and WMI/CIM.
#>

function Get-OSVersion
{
    $signature = @"
    [DllImport("kernel32.dll")]
    public static extern uint GetVersion();
"@
Add-Type -MemberDefinition $signature -Name "Win32OSVersion" -Namespace Win32Funtions -PassThru
}

$os = [System.BitConverter]::GetBytes((Get-OSVersion)::GetVersion())
$majorVersion = $os[0]
$minorVersion = $os[1]
$build = [byte]$os[2],[byte]$os[3]
$buildNumber = [System.BitConverter]::ToInt16($build,0)

$osversion = [environment]::OSVersion

"Version is {0}.{1} build {2}" -F $majorVersion,$minorVersion,$buildNumber
Write-Output "Compare to (environment): $osversion"
"OR compare to (WMI): {0}" -F (Get-CimInstance Win32_OperatingSystem).Version