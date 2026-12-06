function Import-HrFeed {
    <#
    .SYNOPSIS
    Reads and validates the HR CSV. Bad rows are reported, never half-applied.

    .DESCRIPTION
    Columns: EmployeeId, Action (Hire | Change | Terminate), FirstName, LastName,
    Department, Title, ManagerEmployeeId, EffectiveDate (yyyy-MM-dd), Ticket.

    Returns an object with .Records (valid rows) and .Errors (row, employee, reason).
    A duplicated EmployeeId rejects every copy, because guessing which row is
    right could disable the wrong person.

    .EXAMPLE
    $feed = Import-HrFeed -Path .\samples\hr-feed.csv -Config $config
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$Path,
        [Parameter(Mandatory)][pscustomobject]$Config
    )

    $rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8)
    $required = @('EmployeeId', 'Action', 'FirstName', 'LastName', 'Department', 'Title', 'ManagerEmployeeId', 'EffectiveDate', 'Ticket')
    if ($rows.Count -gt 0) {
        $missing = @($required | Where-Object { $rows[0].PSObject.Properties.Name -notcontains $_ })
        if ($missing.Count -gt 0) { throw "CSV is missing columns: $($missing -join ', ')" }
    }

    $errors = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $records = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $addError = {
        param([int]$Row, [string]$Id, [string]$Reason)
        $errors.Add([pscustomobject]@{ Row = $Row; EmployeeId = $Id; Reason = $Reason })
    }

    # Count each ID first so duplicates can be rejected wholesale.
    $idCounts = @{}
    foreach ($r in $rows) {
        $id = ([string]$r.EmployeeId).Trim()
        if ($id) { $idCounts[$id] = 1 + [int]$idCounts[$id] }
    }

    $namePattern = "^[\p{L}][\p{L} '\-\.]{0,63}$"
    $rowNumber = 1  # header is row 1
    foreach ($r in $rows) {
        $rowNumber++
        $id = ([string]$r.EmployeeId).Trim()
        $action = ([string]$r.Action).Trim()
        $first = ([string]$r.FirstName).Trim()
        $last = ([string]$r.LastName).Trim()
        $dept = ([string]$r.Department).Trim()
        $title = ([string]$r.Title).Trim()
        $managerId = ([string]$r.ManagerEmployeeId).Trim()
        $ticket = ([string]$r.Ticket).Trim()

        if ($id -notmatch '^[A-Za-z0-9-]{1,20}$') { & $addError $rowNumber $id 'EmployeeId must be 1-20 letters, digits or dashes.'; continue }
        if ($idCounts[$id] -gt 1) { & $addError $rowNumber $id 'EmployeeId appears more than once in this file; fix the file and rerun.'; continue }

        $validActions = @('Hire', 'Change', 'Terminate')
        $match = $validActions | Where-Object { $_ -eq $action }
        if (-not $match) { & $addError $rowNumber $id "Action must be Hire, Change or Terminate (got '$action')."; continue }
        $action = [string]$match  # normalize case

        $effective = [datetime]::MinValue
        $okDate = [datetime]::TryParseExact(([string]$r.EffectiveDate).Trim(), 'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$effective)
        if (-not $okDate) { & $addError $rowNumber $id 'EffectiveDate must look like 2026-12-31.'; continue }

        if ($action -eq 'Hire') {
            if ($first -notmatch $namePattern -or $last -notmatch $namePattern) {
                & $addError $rowNumber $id 'FirstName and LastName are required (letters, spaces, apostrophes, dashes).'; continue
            }
            if (-not $dept -or -not $title) { & $addError $rowNumber $id 'Hire needs Department and Title.'; continue }
        }
        if ($dept -and -not $Config.DepartmentOus.ContainsKey($dept)) {
            & $addError $rowNumber $id "Unknown department '$dept'. Add it to the config first."; continue
        }
        if ($managerId -and $managerId -notmatch '^[A-Za-z0-9-]{1,20}$') { & $addError $rowNumber $id 'ManagerEmployeeId is not valid.'; continue }
        if ($managerId -eq $id) { & $addError $rowNumber $id "An employee can't be their own manager."; continue }
        if ($action -eq 'Terminate' -and -not $ticket) {
            & $addError $rowNumber $id 'Terminations need a Ticket number for the audit trail.'; continue
        }

        $records.Add([pscustomobject]@{
                Row               = $rowNumber
                EmployeeId        = $id
                Action            = $action
                FirstName         = $first
                LastName          = $last
                Department        = $dept
                Title             = $title
                ManagerEmployeeId = $managerId
                EffectiveDate     = $effective.Date
                Ticket            = $ticket
            })
    }

    return [pscustomobject]@{
        Records = $records.ToArray()
        Errors  = $errors.ToArray()
    }
}
