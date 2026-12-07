<#
.SYNOPSIS
    Queries endoflife.date for end-of-life and end-of-support dates for a software title.

.DESCRIPTION
    Searches the endoflife.date API (https://endoflife.date/docs/api/v1/) for a product matching
    the given software title and returns end-of-life / end-of-support metadata for its release
    cycles. No authentication is required by the API.

    If the software title does not include a recognizable version (e.g. "Apache Tomcat"), every
    release cycle for the matched product is returned. If a version is embedded in the title
    (e.g. "Microsoft SQL Server 2022") or supplied via -Version, only release cycles whose name,
    label, or codename match that version are returned.

    Results are always printed to the console as a table. Use -OutputFile to additionally write
    the results to disk as JSON (default) or CSV (-Csv).

.PARAMETER SoftwareTitle
    The software title to search for, e.g. "Microsoft SQL Server" or "Microsoft SQL Server 2022".

.PARAMETER Version
    An explicit version/release label to filter on, e.g. "2022". Takes precedence over any
    version embedded in -SoftwareTitle.

.PARAMETER OutputFile
    Path to a file that the results should be written to, in addition to the console table.

.PARAMETER Csv
    Write -OutputFile as CSV instead of the default JSON format.

.EXAMPLE
    ./Get-EndOfLifeInfo.ps1 -SoftwareTitle "Microsoft SQL Server"

.EXAMPLE
    ./Get-EndOfLifeInfo.ps1 -SoftwareTitle "Microsoft SQL Server 2022" -OutputFile .\sql2022.csv -Csv

.EXAMPLE
    "Ubuntu" | ./Get-EndOfLifeInfo.ps1 -Version "20.04"
#>
[CmdletBinding()]
param (
    [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $SoftwareTitle,

    [Parameter(Position = 1)]
    [string] $Version,

    [Parameter()]
    [string] $OutputFile,

    [Parameter()]
    [switch] $Csv
)

begin {
    $apiBaseUrl = 'https://endoflife.date/api/v1'

    # Strips punctuation/casing so titles can be compared loosely, e.g. "SQL-Server" vs "sql server"
    function ConvertTo-NormalizedText {
        param ([string] $Text)
        return ($Text -replace '[^a-zA-Z0-9]+', ' ').Trim().ToLowerInvariant()
    }

    function Test-TextContains {
        param ([string] $Haystack, [string] $Needle)
        if ([string]::IsNullOrWhiteSpace($Haystack) -or [string]::IsNullOrWhiteSpace($Needle)) {
            return $false
        }
        return (ConvertTo-NormalizedText $Haystack) -like "*$(ConvertTo-NormalizedText $Needle)*"
    }

    function Find-EndOfLifeProduct {
        param ([string] $SearchTerm, [object[]] $AllProducts)
        return $AllProducts | Where-Object {
            (Test-TextContains -Haystack $_.label -Needle $SearchTerm) -or
            (Test-TextContains -Haystack $_.name -Needle $SearchTerm) -or
            ($_.aliases | Where-Object { Test-TextContains -Haystack $_ -Needle $SearchTerm })
        }
    }
}

process {
    try {
        $allProducts = (Invoke-RestMethod -Uri "$apiBaseUrl/products" -Method Get -ErrorAction Stop).result
    }
    catch {
        Write-Error "Failed to retrieve product list from endoflife.date: $_"
        return
    }

    $matchedProducts = Find-EndOfLifeProduct -SearchTerm $SoftwareTitle -AllProducts $allProducts
    $effectiveVersion = $Version

    # No direct match: try treating the last word of the title as an embedded version (e.g. "... 2022")
    if (-not $matchedProducts -and $SoftwareTitle -match '^(?<base>.+)\s+(?<ver>\S+)$') {
        $matchedProducts = Find-EndOfLifeProduct -SearchTerm $Matches.base -AllProducts $allProducts
        if ($matchedProducts -and -not $effectiveVersion) {
            $effectiveVersion = $Matches.ver
        }
    }

    if (-not $matchedProducts) {
        Write-Warning "No endoflife.date product found matching '$SoftwareTitle'."
        return
    }

    $results = foreach ($product in $matchedProducts) {
        try {
            $productDetail = (Invoke-RestMethod -Uri "$apiBaseUrl/products/$($product.name)" -Method Get -ErrorAction Stop).result
        }
        catch {
            Write-Error "Failed to retrieve product details for '$($product.name)': $_"
            continue
        }

        $releases = $productDetail.releases
        if ($effectiveVersion) {
            $releases = $releases | Where-Object {
                (Test-TextContains -Haystack $_.name -Needle $effectiveVersion) -or
                (Test-TextContains -Haystack $_.label -Needle $effectiveVersion) -or
                (Test-TextContains -Haystack $_.codename -Needle $effectiveVersion)
            }
        }

        foreach ($release in $releases) {
            [PSCustomObject]@{
                PSTypeName                   = 'EndOfLife.ReleaseInfo'
                Product                      = $productDetail.label
                Version                      = $release.name
                Codename                     = $release.codename
                ReleaseLabel                 = $release.label
                ReleaseDate                  = $release.releaseDate
                IsMaintained                 = $release.isMaintained
                IsEndOfActiveSupport         = $release.isEoas
                EndOfActiveSupportDate       = $release.eoasFrom
                IsEndOfLife                  = $release.isEol
                EndOfLifeDate                = $release.eolFrom
                IsExtendedSecuritySupport    = $release.isEoes
                ExtendedSecuritySupportDate  = $release.eoesFrom
                LatestVersion                = $release.latest.name
                LatestVersionDate            = $release.latest.date
            }
        }
    }

    if (-not $results) {
        Write-Warning "No release cycles found for '$SoftwareTitle' matching version '$effectiveVersion'."
        return
    }

    $results | Format-Table -AutoSize -Wrap | Out-Host

    if ($OutputFile) {
        try {
            if ($Csv) {
                $results | Export-Csv -Path $OutputFile -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
            }
            else {
                $results | ConvertTo-Json -Depth 5 | Out-File -FilePath $OutputFile -Encoding UTF8 -ErrorAction Stop
            }
        }
        catch {
            Write-Error "Failed to write output file '$OutputFile': $_"
        }
    }

    Write-Output $results
}
