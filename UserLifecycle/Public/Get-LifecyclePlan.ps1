function New-PlanStep {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Builds an in-memory object; changes nothing.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][pscustomobject]$Record,
        [AllowEmptyString()][string]$SamAccountName = '',
        [Parameter(Mandatory)]
        [ValidateSet('CreateUser', 'EnableUser', 'SetAttributes', 'MoveUser', 'AddToGroup', 'RemoveFromGroup',
            'DisableUser', 'ResetPassword', 'Skip', 'Error', 'ManualReview')]
        [string]$Action,
        [Parameter(Mandatory)][string]$Detail,
        [hashtable]$Params = @{}
    )
    return [pscustomobject]@{
        Row            = $Record.Row
        EmployeeId     = $Record.EmployeeId
        Change         = $Record.Action
        SamAccountName = $SamAccountName
        Action         = $Action
        Detail         = $Detail
        Params         = $Params
        Ticket         = $Record.Ticket
    }
}

function Get-LifecyclePlan {
    <#
    .SYNOPSIS
    Works out every directory change needed for the HR records, without
    changing anything. Review it, then run Invoke-LifecyclePlan.

    .DESCRIPTION
    Hires run first (so a new manager exists before their reports), then
    changes, then terminations. Running the same file twice plans nothing new:
    existing accounts are matched by EmployeeId, not by name.

    Group changes only touch groups listed in the config ("managed" groups).
    Anything an admin granted by hand is left alone, except on termination,
    where all groups are removed. Protected groups (Domain Admins etc.) are
    never changed automatically; they're flagged for manual review.

    .EXAMPLE
    $plan = Get-LifecyclePlan -Records $feed.Records -Config $config -Directory $dir
    $plan | Format-Table EmployeeId, SamAccountName, Action, Detail
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Records,
        [Parameter(Mandatory)][pscustomobject]$Config,
        [Parameter(Mandatory)][pscustomobject]$Directory,
        # "Today", for scheduling. Tests pass a fixed date.
        [datetime]$AsOf = (Get-Date).Date
    )

    $steps = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $reserved = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    $plannedSam = @{}   # EmployeeId -> sAMAccountName for hires in this run
    $today = $AsOf.Date
    $dirRef = $Directory
    # GetNewClosure() captures $dirRef so the check works inside Get-UniqueUserName.
    $isTaken = { param($name) $dirRef.SamExists($name) }.GetNewClosure()

    $resolveManager = {
        param([string]$ManagerId)
        if (-not $ManagerId) { return $null }
        if ($plannedSam.ContainsKey($ManagerId)) { return $plannedSam[$ManagerId] }
        $mgr = $Directory.FindByEmployeeId($ManagerId)
        if ($null -ne $mgr) { return $mgr.SamAccountName }
        return $null
    }

    $order = @{ Hire = 0; Change = 1; Terminate = 2 }
    $sorted = @($Records | Sort-Object -Property @{ Expression = { $order[$_.Action] } }, Row)

    foreach ($r in $sorted) {
        $existing = $Directory.FindByEmployeeId($r.EmployeeId)
        $future = $r.EffectiveDate -gt $today
        $when = $r.EffectiveDate.ToString('yyyy-MM-dd')

        switch ($r.Action) {
            'Hire' {
                $ou = $Config.DepartmentOus[$r.Department]
                $desired = Get-DesiredGroup -Config $Config -Department $r.Department -Title $r.Title

                if ($null -ne $existing) {
                    $sam = $existing.SamAccountName
                    if ($existing.Enabled) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Skip -Detail 'Account already exists and is enabled.'))
                        continue
                    }
                    if ($future) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Skip -Detail "Account is ready; it will be enabled on $when."))
                        continue
                    }
                    # Start date reached, or a rehire of a former employee.
                    if ($existing.Ou -ne $ou) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action MoveUser -Detail "Move to $ou" -Params @{ Ou = $ou }))
                    }
                    $attrs = @{ Department = $r.Department; Title = $r.Title; Description = '' }
                    $mgrSam = & $resolveManager $r.ManagerEmployeeId
                    if ($mgrSam) { $attrs['Manager'] = $mgrSam }
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action SetAttributes -Detail 'Set department, title and manager' -Params @{ Attributes = $attrs }))
                    foreach ($g in $desired) {
                        if (@($existing.Groups) -notcontains $g) {
                            $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action AddToGroup -Detail "Add to $g" -Params @{ Group = $g }))
                        }
                    }
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action ResetPassword -Detail 'Set a new temporary password (must change at next logon)'))
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action EnableUser -Detail "Enable account (start date $when)"))
                    continue
                }

                try {
                    $sam = Get-UniqueUserName -FirstName $r.FirstName -LastName $r.LastName -Reserved $reserved `
                        -IsTaken $isTaken -MaxLength $Config.UsernameMaxLength
                }
                catch {
                    $steps.Add((New-PlanStep -Record $r -Action Error -Detail $_.Exception.Message))
                    continue
                }
                $plannedSam[$r.EmployeeId] = $sam
                $mgrSam = & $resolveManager $r.ManagerEmployeeId
                $spec = @{
                    SamAccountName = $sam
                    EmployeeId     = $r.EmployeeId
                    GivenName      = $r.FirstName
                    Surname        = $r.LastName
                    Department     = $r.Department
                    Title          = $r.Title
                    Manager        = $mgrSam
                    Ou             = $ou
                    Enabled        = (-not $future)
                }
                $state = if ($future) { "disabled until $when" } else { 'enabled' }
                $note = if ($r.ManagerEmployeeId -and -not $mgrSam) { " (manager $($r.ManagerEmployeeId) not found; set it later)" } else { '' }
                $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action CreateUser -Detail "Create $sam in $ou, $state$note" -Params @{ Spec = $spec }))
                foreach ($g in $desired) {
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action AddToGroup -Detail "Add to $g" -Params @{ Group = $g }))
                }
            }

            'Change' {
                if ($null -eq $existing) {
                    $steps.Add((New-PlanStep -Record $r -Action Error -Detail 'No account has this EmployeeId. Was the hire processed?'))
                    continue
                }
                $sam = $existing.SamAccountName
                if (-not $existing.Enabled) {
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Error -Detail 'Account is disabled. Use a Hire row to bring someone back.'))
                    continue
                }
                if ($future) {
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Skip -Detail "Scheduled for $when."))
                    continue
                }

                $newDept = if ($r.Department) { $r.Department } else { $existing.Department }
                $newTitle = if ($r.Title) { $r.Title } else { $existing.Title }
                $attrs = @{}
                if ($newDept -ne $existing.Department) {
                    $attrs['Department'] = $newDept
                    $ou = $Config.DepartmentOus[$newDept]
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action MoveUser -Detail "Move to $ou" -Params @{ Ou = $ou }))
                }
                if ($newTitle -ne $existing.Title) { $attrs['Title'] = $newTitle }
                if ($r.ManagerEmployeeId) {
                    $mgrSam = & $resolveManager $r.ManagerEmployeeId
                    if (-not $mgrSam) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Error -Detail "Manager $($r.ManagerEmployeeId) not found."))
                        continue
                    }
                    if ($mgrSam -ne $existing.Manager) { $attrs['Manager'] = $mgrSam }
                }
                if ($attrs.Count -gt 0) {
                    $what = ($attrs.Keys | Sort-Object | ForEach-Object { "$_ = $($attrs[$_])" }) -join ', '
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action SetAttributes -Detail "Set $what" -Params @{ Attributes = $attrs }))
                }

                $desired = Get-DesiredGroup -Config $Config -Department $newDept -Title $newTitle
                $current = @($existing.Groups)
                foreach ($g in $desired) {
                    if ($current -notcontains $g) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action AddToGroup -Detail "Add to $g" -Params @{ Group = $g }))
                    }
                }
                foreach ($g in $current) {
                    if ($Config.ManagedGroups -contains $g -and $desired -notcontains $g) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action RemoveFromGroup -Detail "Remove from $g" -Params @{ Group = $g }))
                    }
                }
                $planned = @($steps | Where-Object { $_.EmployeeId -eq $r.EmployeeId -and $_.Row -eq $r.Row })
                if ($planned.Count -eq 0) {
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Skip -Detail 'Nothing to change.'))
                }
            }

            'Terminate' {
                if ($null -eq $existing) {
                    $steps.Add((New-PlanStep -Record $r -Action Error -Detail 'No account has this EmployeeId.'))
                    continue
                }
                $sam = $existing.SamAccountName
                if (-not $existing.Enabled -and $existing.Ou -eq $Config.DisabledOu) {
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Skip -Detail 'Already offboarded.'))
                    continue
                }
                if ($future) {
                    $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action Skip -Detail "Scheduled for $when. Access stays on until then."))
                    continue
                }

                # Disable first: if anything later fails, the account is already locked.
                $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action DisableUser -Detail 'Disable account'))
                $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action ResetPassword -Detail 'Reset to a random password nobody knows'))
                $groups = @($existing.Groups)
                $desc = "Offboarded $($today.ToString('yyyy-MM-dd')) | Ticket $($r.Ticket) | Was $($existing.Department), $($existing.Title) | Groups: $($groups -join '; ')"
                if ($desc.Length -gt 1024) { $desc = $desc.Substring(0, 1024) }
                $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action SetAttributes -Detail 'Record offboarding date, ticket and former groups' -Params @{ Attributes = @{ Description = $desc } }))
                foreach ($g in $groups) {
                    if ($Config.ProtectedGroups -contains $g) {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action ManualReview -Detail "Member of protected group '$g'. Remove by hand and review what this account did."))
                    }
                    else {
                        $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action RemoveFromGroup -Detail "Remove from $g" -Params @{ Group = $g }))
                    }
                }
                $steps.Add((New-PlanStep -Record $r -SamAccountName $sam -Action MoveUser -Detail "Move to $($Config.DisabledOu)" -Params @{ Ou = $Config.DisabledOu }))
            }
        }
    }
    return , $steps.ToArray()
}
