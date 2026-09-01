<#
.SYNOPSIS
    Consolidates and deduplicates Axonius software export CSV records by Host Name.

.DESCRIPTION
    Imports an Axonius CSV export file, extracts key columns (Host Name, Software Name,
    Preferred Age (Days), ServerOwner_FullString, and Tags), strips version numbers
    from software names, and consolidates records into one row per Host Name with
    accumulated pipe-delimited lists.

.PARAMETER InputFile
    Path to the input Axonius CSV file. Supports pipeline input.

.PARAMETER OutputFile
    Optional path to the output CSV file (alias -ToCsv).

.INPUTS
    System.String
    You can pipe an input file path (or an object with a Path/InputPath/FilePath-mapped property) to this script.

.OUTPUTS
    None. If -OutputFile is specified, writes a consolidated CSV file to disk; otherwise produces no pipeline output.

.EXAMPLE
    .\Convert-AxoniusSoftwareCsv.ps1 -InputFile "ax_export_sf_software_bigfix.csv" -OutputFile "consolidated_output.csv" -Verbose

.EXAMPLE
    Get-Item "ax_export_sf_software_bigfix.csv" | .\Convert-AxoniusSoftwareCsv.ps1 -ToCsv "output.csv"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true, HelpMessage = "Path to the Axonius CSV input file.")]
    [Alias("Path", "InputPath", "FilePath")]
    [ValidateNotNullOrEmpty()]
    [string]$InputFile,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, HelpMessage = "Path for the consolidated output CSV file.")]
    [Alias("ToCsv", "OutputPath")]
    [string]$OutputFile
)

begin {
    Write-Verbose "Initializing Axonius CSV consolidation process."

    # Internal helper function to split pipe-delimited values and deduplicate items case-insensitively
    function Add-UniqueItems {
        param(
            [System.Collections.Generic.Dictionary[string, string]]$DestinationDictionary,
            [string]$RawValue,
            [switch]$StripVersion
        )

        if ([string]::IsNullOrWhiteSpace($RawValue)) {
            return
        }

        # Split on pipe '|' delimiter commonly used in Axonius multi-value fields
        $splitItems = $RawValue -split '\|'
        foreach ($item in $splitItems) {
            $trimmedItem = $item.Trim()
            if ([string]::IsNullOrWhiteSpace($trimmedItem)) {
                continue
            }

            if ($StripVersion) {
                # Strip trailing version numbers (e.g. 'Git 2.43.0' -> 'Git', 'Python 3.9.1' -> 'Python')
                $trimmedItem = $trimmedItem -replace '(?i)\s+(?:v|ver|version)?\d+(?:\.\d+)+(?:[a-z0-9._-]*)$', ''
                $trimmedItem = $trimmedItem.Trim()
            }

            if ([string]::IsNullOrWhiteSpace($trimmedItem)) {
                continue
            }

            $lookupKey = $trimmedItem.ToLowerInvariant()
            if (-not $DestinationDictionary.ContainsKey($lookupKey)) {
                $DestinationDictionary.Add($lookupKey, $trimmedItem)
            }
        }
    }

    # Internal helper function to resolve target column names flexible against 'Aggregated: ' prefixes
    function Get-MatchedColumnName {
        param(
            [string[]]$AvailableColumns,
            [string[]]$CandidateNames
        )

        foreach ($candidate in $CandidateNames) {
            foreach ($column in $AvailableColumns) {
                if ($column -eq $candidate -or $column -like "*$candidate") {
                    return $column
                }
            }
        }
        return $null
    }
}

process {
    # Resolve input file path
    try {
        $resolvedInputFilePath = Convert-Path -Path $InputFile -ErrorAction Stop
    }
    catch {
        Write-Error "Failed to resolve input file path '$InputFile': $_"
        return
    }

    Write-Verbose "Reading CSV data from: $resolvedInputFilePath"

    try {
        $csvRecords = Import-Csv -Path $resolvedInputFilePath -ErrorAction Stop
    }
    catch {
        Write-Error "Failed to import CSV file from '$resolvedInputFilePath': $_"
        return
    }

    if ($null -eq $csvRecords -or $csvRecords.Count -eq 0) {
        Write-Warning "No records found in CSV file '$resolvedInputFilePath'."
        return
    }

    # Inspect CSV header columns to match required fields
    $availableColumns = $csvRecords[0].PSObject.Properties.Name

    $hostNameColumn = Get-MatchedColumnName -AvailableColumns $availableColumns -CandidateNames @("Aggregated: Preferred Host Name", "Preferred Host Name", "Host Name", "HostName")
    $softwareNameColumn = Get-MatchedColumnName -AvailableColumns $availableColumns -CandidateNames @("Aggregated: Software Name", "Software Name", "Software")
    $preferredAgeDaysColumn = Get-MatchedColumnName -AvailableColumns $availableColumns -CandidateNames @("Aggregated: Preferred Age (Days)", "Preferred Age (Days)", "Preferred Age", "Age (Days)")
    $serverOwnerColumn = Get-MatchedColumnName -AvailableColumns $availableColumns -CandidateNames @("Aggregated: ServerOwner_FullString", "ServerOwner_FullString", "ServerOwner", "Server Owner")
    $tagsColumn = Get-MatchedColumnName -AvailableColumns $availableColumns -CandidateNames @("Aggregated: Tags", "Tags")

    if ([string]::IsNullOrWhiteSpace($hostNameColumn)) {
        Write-Error "Could not locate Host Name column in CSV file '$resolvedInputFilePath'."
        return
    }

    Write-Verbose "Column mapping resolved:"
    Write-Verbose "  Host Name: '$hostNameColumn'"
    Write-Verbose "  Software Name: '$softwareNameColumn'"
    Write-Verbose "  Preferred Age (Days): '$preferredAgeDaysColumn'"
    Write-Verbose "  ServerOwner_FullString: '$serverOwnerColumn'"
    Write-Verbose "  Tags: '$tagsColumn'"

    # Dictionary to maintain grouped host data keyed by lowercase host name
    $hostAccumulators = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)

    # Process each CSV row
    foreach ($csvRecord in $csvRecords) {
        $rawHostName = $csvRecord.$hostNameColumn
        if ([string]::IsNullOrWhiteSpace($rawHostName)) {
            continue
        }

        $hostNameKey = $rawHostName.Trim()

        if (-not $hostAccumulators.ContainsKey($hostNameKey)) {
            $hostAccumulators[$hostNameKey] = @{
                HostName              = $hostNameKey
                SoftwareNames         = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                PreferredAgeDaysList  = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                ServerOwners          = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                TagsList              = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
        }

        $accumulator = $hostAccumulators[$hostNameKey]

        if ($softwareNameColumn -and $null -ne $csvRecord.$softwareNameColumn) {
            Add-UniqueItems -DestinationDictionary $accumulator.SoftwareNames -RawValue $csvRecord.$softwareNameColumn -StripVersion
        }

        if ($preferredAgeDaysColumn -and $null -ne $csvRecord.$preferredAgeDaysColumn) {
            Add-UniqueItems -DestinationDictionary $accumulator.PreferredAgeDaysList -RawValue $csvRecord.$preferredAgeDaysColumn
        }

        if ($serverOwnerColumn -and $null -ne $csvRecord.$serverOwnerColumn) {
            Add-UniqueItems -DestinationDictionary $accumulator.ServerOwners -RawValue $csvRecord.$serverOwnerColumn
        }

        if ($tagsColumn -and $null -ne $csvRecord.$tagsColumn) {
            Add-UniqueItems -DestinationDictionary $accumulator.TagsList -RawValue $csvRecord.$tagsColumn
        }
    }

    Write-Verbose "Consolidated $($csvRecords.Count) rows into $($hostAccumulators.Count) unique host records."

    # Build output records
    $outputRecords = [System.Collections.Generic.List[PSCustomObject]]::new()

    foreach ($accumulator in $hostAccumulators.Values) {
        $recordObject = [PSCustomObject]@{
            'Host Name'              = $accumulator.HostName
            'Software Name'          = ($accumulator.SoftwareNames.Values -join '|')
            'Preferred Age (Days)'   = ($accumulator.PreferredAgeDaysList.Values -join '|')
            'ServerOwner_FullString' = ($accumulator.ServerOwners.Values -join '|')
            'Tags'                   = ($accumulator.TagsList.Values -join '|')
        }
        $outputRecords.Add($recordObject)
    }

    # Export to CSV if OutputFile / ToCsv is provided
    if (-not [string]::IsNullOrWhiteSpace($OutputFile)) {
        try {
            $resolvedOutputFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
            Write-Verbose "Exporting consolidated records to CSV: $resolvedOutputFile"
            $outputRecords | Export-Csv -Path $resolvedOutputFile -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
            Write-Verbose "Successfully exported CSV to '$resolvedOutputFile'."
        }
        catch {
            Write-Error "Failed to export CSV to '$OutputFile': $_"
        }
    }

    # Emit output objects to the pipeline
    Write-Output $outputRecords
}

end {
    Write-Verbose "Axonius CSV consolidation process complete."
}
