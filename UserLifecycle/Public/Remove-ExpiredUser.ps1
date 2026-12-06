function Remove-ExpiredUser {
    <#
    .SYNOPSIS
    Deletes offboarded accounts once the retention period has passed.

    .DESCRIPTION
    Only touches disabled accounts in the Disabled OU whose description starts
    with "Offboarded yyyy-MM-dd" (written by the offboarding step). Anything
    without a readable date is left alone and reported: the tool never deletes
    an account it can't prove is old enough. High confirm impact, so it asks
    before each delete unless you pass -Confirm:$false.

    .EXAMPLE
    Remove-ExpiredUser -Config $config -Directory $dir -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)][pscustomobject]$Config,
        [Parameter(Mandatory)][pscustomobject]$Directory,
        [datetime]$AsOf = (Get-Date).Date
    )

    $results = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $cutoff = $AsOf.Date.AddDays(-$Config.RetentionDays)

    foreach ($user in @($Directory.GetUsersInOu($Config.DisabledOu))) {
        $status = 'Kept'
        $reason = ''
        $offboarded = [datetime]::MinValue
        $hasDate = $false
        if ([string]$user.Description -match '^Offboarded (\d{4}-\d{2}-\d{2})') {
            $hasDate = [datetime]::TryParseExact($Matches[1], 'yyyy-MM-dd',
                [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$offboarded)
        }

        if ($user.Enabled) {
            $reason = 'Account is enabled; left alone.'
        }
        elseif (-not $hasDate) {
            $reason = 'No offboarding date in the description; review by hand.'
        }
        elseif ($offboarded -gt $cutoff) {
            $reason = "Within retention until $($offboarded.AddDays($Config.RetentionDays).ToString('yyyy-MM-dd'))."
        }
        elseif ($PSCmdlet.ShouldProcess($user.SamAccountName, "Delete account offboarded $($offboarded.ToString('yyyy-MM-dd'))")) {
            try {
                $Directory.RemoveUser($user.SamAccountName)
                $status = 'Deleted'
            }
            catch {
                $status = 'Failed'
                $reason = $_.Exception.Message
            }
        }
        else {
            $status = 'WhatIf'
        }

        $results.Add([pscustomobject]@{
                SamAccountName = $user.SamAccountName
                EmployeeId     = $user.EmployeeId
                Offboarded     = if ($hasDate) { $offboarded.ToString('yyyy-MM-dd') } else { '' }
                Status         = $status
                Reason         = $reason
            })
    }
    return , $results.ToArray()
}
