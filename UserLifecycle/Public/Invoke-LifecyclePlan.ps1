function Invoke-LifecyclePlan {
    <#
    .SYNOPSIS
    Applies a plan from Get-LifecyclePlan. Supports -WhatIf and -Confirm.

    .DESCRIPTION
    Each step reports Done, Failed, WhatIf, Skipped, Error, NeedsReview or
    NotRun. If one step for a person fails, the rest of that person's steps
    are not run (so nobody ends up half-configured), but other people are
    still processed. Temporary passwords are generated as SecureStrings and
    are never written to output, logs or reports.

    .EXAMPLE
    Invoke-LifecyclePlan -Plan $plan -Directory $dir -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    [OutputType([pscustomobject[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Plan,
        [Parameter(Mandatory)][pscustomobject]$Directory
    )

    $results = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $failedPeople = New-Object -TypeName 'System.Collections.Generic.HashSet[string]'
    $passive = @{ Skip = 'Skipped'; Error = 'Error'; ManualReview = 'NeedsReview' }

    foreach ($step in $Plan) {
        $status = $null
        $message = ''

        if ($passive.ContainsKey($step.Action)) {
            $status = $passive[$step.Action]
        }
        elseif ($failedPeople.Contains($step.EmployeeId)) {
            $status = 'NotRun'
            $message = 'An earlier step for this person failed.'
        }
        elseif (-not $PSCmdlet.ShouldProcess($step.SamAccountName, "$($step.Action): $($step.Detail)")) {
            $status = 'WhatIf'
        }
        else {
            try {
                $sam = $step.SamAccountName
                switch ($step.Action) {
                    'CreateUser' {
                        $spec = $step.Params.Spec.Clone()
                        $spec['Password'] = Get-RandomPassword
                        $Directory.CreateUser($spec)
                    }
                    'EnableUser' { $Directory.EnableUser($sam) }
                    'DisableUser' { $Directory.DisableUser($sam) }
                    'ResetPassword' { $Directory.ResetPassword($sam, (Get-RandomPassword)) }
                    'SetAttributes' { $Directory.SetAttributes($sam, $step.Params.Attributes) }
                    'MoveUser' { $Directory.MoveUser($sam, $step.Params.Ou) }
                    'AddToGroup' { $Directory.AddToGroup($sam, $step.Params.Group) }
                    'RemoveFromGroup' { $Directory.RemoveFromGroup($sam, $step.Params.Group) }
                    default { throw "Unknown action '$($step.Action)'." }
                }
                $status = 'Done'
            }
            catch {
                $status = 'Failed'
                $message = $_.Exception.Message
                [void]$failedPeople.Add($step.EmployeeId)
                Write-Warning "$($step.EmployeeId) $($step.SamAccountName): $($step.Action) failed: $message"
            }
        }

        $results.Add([pscustomobject]@{
                Time           = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                Row            = $step.Row
                EmployeeId     = $step.EmployeeId
                Change         = $step.Change
                SamAccountName = $step.SamAccountName
                Action         = $step.Action
                Detail         = $step.Detail
                Status         = $status
                Message        = $message
                Ticket         = $step.Ticket
            })
    }
    return , $results.ToArray()
}
