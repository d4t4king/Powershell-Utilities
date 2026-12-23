<#
    .SYNOPSIS
    Calculates or verifies a file hash.

    .DESCRIPTION
    This script behaves like the Linux md5sum or shasum utilities. When -Check is not
    specified, it calculates the selected hash for -Path and prints the filename and hash.

    When -Check is specified with -SumFile, the script reads the expected filename and
    hash from the sum file and compares it with the calculated hash of -Path.

    .PARAMETER Path
    [string] Path to the file whose hash should be calculated. Mandatory. Accepts pipeline
    input by value or by property name, including Path and FullName properties.

    .PARAMETER Algorithm
    [string] Hash algorithm to use. Valid values are MD5, SHA1, SHA256, SHA384, and
    SHA512. Defaults to MD5.

    .PARAMETER Check
    [switch] Compares the calculated hash against the expected hash in -SumFile instead
    of printing the calculated hash.

    .PARAMETER SumFile
    [string] Path to a file containing the expected filename and hash in "filename hash"
    format. Used only when -Check is specified.

    .INPUTS
    System.String
    You can pipe a file path or an object with a Path or FullName property to this script.

    .OUTPUTS
    System.String
    Outputs "<filename> <hash>" by default, or "<filename>: OK"/"<filename>: Not OK"
    when -Check is used.

    .EXAMPLE
    PS> .\Compare-Hash.ps1 -Path C:\temp\file.txt

    Calculates and displays the MD5 hash of file.txt.

    .EXAMPLE
    PS> .\Compare-Hash.ps1 -Path C:\temp\file.txt -Algorithm SHA256

    Calculates and displays the SHA256 hash of file.txt.

    .EXAMPLE
    PS> .\Compare-Hash.ps1 -Path C:\temp\file.txt -Algorithm SHA256 -Check -SumFile C:\temp\file.sha256

    Compares the calculated SHA256 hash of file.txt against the expected hash in file.sha256.

    .EXAMPLE
    PS> Get-ChildItem C:\temp\*.txt | .\Compare-Hash.ps1 -Algorithm SHA512

    Pipes each file path from Get-ChildItem into the script and calculates a SHA512 hash
    for each file.

    .EXAMPLE
    PS> "C:\temp\file.txt" | .\Compare-Hash.ps1 -Check -SumFile C:\temp\file.md5

    Pipes a single file path into the script and checks it against the expected hash in
    file.md5.
#>

Param(
    [Parameter(Mandatory=$True,
        ValueFromPipeline=$True,
        ValueFromPipelineByPropertyName=$True)]
    [Alias("FullName")]
    [string] $Path,

    [Parameter(Mandatory=$False,
        ValueFromPipeline=$False,
        ValueFromPipelineByPropertyName=$False)]
    [ValidateSet("MD5", "SHA1", "SHA256", "SHA384", "SHA512")]
    [string] $Algorithm = "MD5",

    [Parameter(Mandatory=$False,
        ValueFromPipeline=$False,
        ValueFromPipelineByPropertyName=$False)]
    [switch] $Check,

    [Parameter(Mandatory=$False,
        ValueFromPipeline=$False,
        ValueFromPipelineByPropertyName=$False)]
    [string] $SumFile
)

Write-Verbose "Getting $Algorithm hash of file specified by -Path parameter..."
$calculated = (Get-FileHash -Path $Path -Algorithm $Algorithm).Hash
$baseName = (Get-Item $Path).Name

if ($Check) {
    if (-not $SumFile) {
        throw "File containing the expected hash should be specified using the -SumFile parameter."
    }

    $sumLine = Get-Content -Path $SumFile -Raw
    $filename, $expected = ($sumLine.Trim() -split '\s+', 2)

    Write-Verbose "$expected, $filename"
    if ($calculated -ieq $expected) {
        Write-Output "${filename}: OK"
    } else {
        Write-Output "${filename}: Not OK"
    }
} else {
    Write-Output "$baseName $calculated"
}
