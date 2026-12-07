<#
    .SYNOPSIS
    This script is intended to behave like the linux md5sum.  When specified without any additional parameters, 
    will calculate the MD5 hash of the specified file.

    .DESCRIPTION
    This script is intended to behave like the linux md5sum.  When specified without any additional parameters, 
    will calculate the MD5 hash of the specified file.

    When the -Check switch is used along with -SumFile, the script reads a previously generated checksum
    file and compares the expected hash against the calculated hash of -Path, reporting "OK" or "Not OK".

    .PARAMETER Path
    [string] Path to the file whose MD5 hash should be calculated. Mandatory. Accepts pipeline input by
    value or by property name (e.g. objects with a Path or FullName-mapped property).

    .PARAMETER Check
    [switch] When specified, compares the calculated hash of -Path against an expected hash read from
    -SumFile instead of printing the calculated hash. Requires -SumFile to also be specified.

    .PARAMETER SumFile
    [string] Path to a file containing the expected filename and hash, in "filename hash" format (as
    produced by this script's default output). Used only when -Check is specified.

    .INPUTS
    System.String
    You can pipe a file path (or an object with a Path/FullName property) to this script.

    .OUTPUTS
    System.String
    Outputs "<filename> <hash>" by default, or "<filename>: OK"/"<filename>: Not OK" when -Check is used.

    .EXAMPLE
    PS> .\Compare-MD5Sum.ps1 -Path C:\temp\file.txt

    Calculates and displays the MD5 hash of file.txt.

    .EXAMPLE
    PS> .\Compare-MD5Sum.ps1 -Path C:\temp\file.txt -Check -SumFile C:\temp\file.md5

    Compares the calculated MD5 hash of file.txt against the expected hash stored in file.md5.

    .EXAMPLE
    PS> Get-ChildItem C:\temp\*.txt | .\Compare-MD5Sum.ps1

    Pipes each file path from Get-ChildItem into the script, calculating and displaying the MD5 hash
    for each file.

    .EXAMPLE
    PS> "C:\temp\file.txt" | .\Compare-MD5Sum.ps1 -Check -SumFile C:\temp\file.md5

    Pipes a single file path into the script and checks it against the expected hash in file.md5.
#>

Param(
    [parameter(Mandatory=$True,
        ValueFromPipeline=$True,
        ValueFromPipelineByPropertyName=$True)]
    [string] $Path,

    [parameter(Mandatory=$False,
        ValueFromPipeline = $False,
        ValueFromPipelineByPropertyName = $False)]
    [switch] $Check,

    [parameter(Mandatory = $False,
        ValueFromPipeline = $False,
        ValueFromPipelineByPropertyName=$False)]
    [string] $SumFile
)

Write-Verbose "Getting hash of file specified by -Path parameter..."
$calculated = (Get-FileHash -Path $Path -Algorithm MD5).Hash
$baseName = (Get-Item $Path).Name

if ($Check) {
    if ($SumFile) {
        $filename, $expected = (Get-Content -Path $SumFile) -Split " "
        Write-Verbose "$($expected), $($filename)"
        if ($calculated -eq $expected) {
            Write-Host "$($filename): OK"
        } else {
            Write-Host "$($filename): Not OK"
        }
    } else {
        throw Exception("File containing the expected hash should be specified using the -SumFile paramter.")
    }
} else {
    Write-Output "$($baseName) $($calculated)"
}