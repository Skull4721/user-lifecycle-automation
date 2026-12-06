#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Run: Invoke-Pester ./tests -Output Detailed

BeforeAll {
    $script:root = Split-Path -Path $PSScriptRoot -Parent
    Import-Module -Name (Join-Path -Path $script:root -ChildPath 'UserLifecycle/UserLifecycle.psd1') -Force
    $script:configPath = Join-Path -Path $script:root -ChildPath 'config/lifecycle.config.json'
    $script:config = Get-LifecycleConfig -Path $script:configPath
    $script:asOf = [datetime]::new(2026, 12, 7)

    function script:New-Record {
        param([hashtable]$Fields = @{})
        $base = [ordered]@{
            Row = 2; EmployeeId = 'E9000'; Action = 'Hire'; FirstName = 'Test'; LastName = 'User'
            Department = 'IT'; Title = 'Technician'; ManagerEmployeeId = ''
            EffectiveDate = [datetime]::new(2026, 12, 1); Ticket = 'T-1'
        }
        foreach ($k in $Fields.Keys) { $base[$k] = $Fields[$k] }
        return [pscustomobject]$base
    }

    function script:Invoke-Run {
        param([object[]]$Records, $Directory, [datetime]$AsOf = $script:asOf, [switch]$Preview)
        $plan = Get-LifecyclePlan -Records $Records -Config $script:config -Directory $Directory -AsOf $AsOf
        return Invoke-LifecyclePlan -Plan $plan -Directory $Directory -WhatIf:$Preview
    }

    function script:Get-GroupList {
        param($User)
        return (@($User.Groups) | Sort-Object) -join ','
    }
}

Describe 'Usernames' {
    It 'strips accents, apostrophes and hyphens' {
        InModuleScope UserLifecycle {
            ConvertTo-AsciiName -Text "Jos$([char]0x00E9) Garc$([char]0x00ED)a" | Should -Be 'JoseGarcia'
            ConvertTo-AsciiName -Text "O'Brien-Smith" | Should -Be 'OBrienSmith'
        }
    }

    It 'adds a number for people already in the directory and earlier in the same run' {
        InModuleScope UserLifecycle {
            $reserved = New-Object -TypeName 'System.Collections.Generic.HashSet[string]'
            $taken = { param($n) $n -eq 'jsmith' }
            Get-UniqueUserName -FirstName 'John' -LastName 'Smith' -IsTaken $taken -Reserved $reserved | Should -Be 'jsmith2'
            Get-UniqueUserName -FirstName 'Jane' -LastName 'Smith' -IsTaken $taken -Reserved $reserved | Should -Be 'jsmith3'
        }
    }

    It 'stays within the 20-character sAMAccountName limit, even with a number' {
        InModuleScope UserLifecycle {
            $reserved = New-Object -TypeName 'System.Collections.Generic.HashSet[string]'
            $name = Get-UniqueUserName -FirstName 'Christopher' -LastName 'Vanderbiltsworthington' -Reserved $reserved `
                -IsTaken { param($n) $n -eq 'cvanderbiltsworthing' }
            $name | Should -Be 'cvanderbiltsworthin2'
            $name.Length | Should -Be 20
        }
    }

    It 'refuses names with no usable letters instead of inventing one' {
        InModuleScope UserLifecycle {
            $reserved = New-Object -TypeName 'System.Collections.Generic.HashSet[string]'
            { Get-UniqueUserName -FirstName "$([char]0x674E)" -LastName "$([char]0x738B)" -Reserved $reserved -IsTaken { $false } } |
                Should -Throw '*no A-Z letters*'
        }
    }
}

Describe 'Temporary passwords' {
    It 'are random SecureStrings with every character type' {
        InModuleScope UserLifecycle {
            $a = Get-RandomPassword
            $b = Get-RandomPassword
            $a | Should -BeOfType ([securestring])
            $plainA = (New-Object -TypeName System.Net.NetworkCredential -ArgumentList '', $a).Password
            $plainB = (New-Object -TypeName System.Net.NetworkCredential -ArgumentList '', $b).Password
            $plainA.Length | Should -Be 20
            $plainA | Should -MatchExactly '[A-Z]'
            $plainA | Should -MatchExactly '[a-z]'
            $plainA | Should -Match '[0-9]'
            $plainA | Should -Match '[^A-Za-z0-9]'
            $plainA | Should -Not -Be $plainB
        }
    }
}

Describe 'Config' {
    It 'loads the sample config and collects every managed group' {
        $script:config.ManagedGroups | Should -Contain 'Vet-Clinical'
        $script:config.ManagedGroups | Should -Contain 'Managers'
        $script:config.ManagedGroups | Should -Not -Contain 'Domain Admins'
    }

    It 'refuses a config that would let automation grant Domain Admins' {
        $json = Get-Content -LiteralPath $script:configPath -Raw | ConvertFrom-Json
        $json.DepartmentGroups.IT = @('IT-Staff', 'Domain Admins')
        $bad = Join-Path -Path $TestDrive -ChildPath 'bad.json'
        $json | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $bad
        { Get-LifecycleConfig -Path $bad } | Should -Throw '*protected groups*'
    }

    It 'gives title groups by wildcard' {
        InModuleScope UserLifecycle -Parameters @{ Config = $script:config } {
            param($Config)
            (Get-DesiredGroup -Config $Config -Department 'Billing' -Title 'Billing Manager') -join ',' |
                Should -Be 'All Staff,Billing-Staff,Finance-Share,Managers'
        }
    }
}

Describe 'Import-HrFeed' {
    It 'accepts good rows and explains every rejected one' {
        $feed = Import-HrFeed -Path (Join-Path -Path $script:root -ChildPath 'samples/hr-feed.csv') -Config $script:config
        @($feed.Records).Count | Should -Be 9
        @($feed.Errors).Count | Should -Be 4
        ($feed.Errors | Where-Object EmployeeId -EQ 'E2006').Reason | Should -BeLike '*FirstName and LastName*'
        ($feed.Errors | Where-Object EmployeeId -EQ 'E2007').Reason | Should -BeLike "*Unknown department 'Marketing'*"
        ($feed.Errors | Where-Object EmployeeId -EQ 'E2008').Reason | Should -BeLike '*Action must be*'
        ($feed.Errors | Where-Object EmployeeId -EQ 'E2009').Reason | Should -BeLike '*EffectiveDate*'
    }

    It 'rejects every copy of a duplicated EmployeeId' {
        $csv = Join-Path -Path $TestDrive -ChildPath 'dupes.csv'
        @(
            'EmployeeId,Action,FirstName,LastName,Department,Title,ManagerEmployeeId,EffectiveDate,Ticket',
            'E1,Hire,Ann,Lee,IT,Tech,,2026-12-01,T1',
            'E1,Terminate,,,,,,2026-12-01,T2'
        ) | Set-Content -LiteralPath $csv
        $feed = Import-HrFeed -Path $csv -Config $script:config
        @($feed.Records).Count | Should -Be 0
        @($feed.Errors).Count | Should -Be 2
    }

    It 'requires a ticket number for terminations' {
        $csv = Join-Path -Path $TestDrive -ChildPath 'noticket.csv'
        @(
            'EmployeeId,Action,FirstName,LastName,Department,Title,ManagerEmployeeId,EffectiveDate,Ticket',
            'E1005,Terminate,,,,,,2026-12-01,'
        ) | Set-Content -LiteralPath $csv
        (Import-HrFeed -Path $csv -Config $script:config).Errors[0].Reason | Should -BeLike '*Ticket*'
    }

    It 'fails fast on a file with missing columns' {
        $csv = Join-Path -Path $TestDrive -ChildPath 'cols.csv'
        @('EmployeeId,Action', 'E1,Hire') | Set-Content -LiteralPath $csv
        { Import-HrFeed -Path $csv -Config $script:config } | Should -Throw '*missing columns*'
    }
}

Describe 'Hiring' {
    It 'creates the account in the department OU with the right groups and manager' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E3001'; FirstName = 'Ana'; LastName = 'Lopez'; Department = 'Veterinary'; Title = 'Veterinarian'; ManagerEmployeeId = 'E1001' }
        $results = Invoke-Run -Records @($rec) -Directory $dir
        $user = $dir.FindByEmployeeId('E3001')
        $user.SamAccountName | Should -Be 'alopez'
        $user.Enabled | Should -BeTrue
        $user.Manager | Should -Be 'dwhitaker'
        $user.Ou | Should -Be $script:config.DepartmentOus['Veterinary']
        Get-GroupList $user | Should -Be 'All Staff,Rx-Prescribers,Vet-Clinical,XRay-Workstations'
        @($results | Where-Object Status -NE 'Done').Count | Should -Be 0
    }

    It 'is idempotent: running the same file twice changes nothing the second time' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E3002'; FirstName = 'Kim'; LastName = 'Ito' }
        Invoke-Run -Records @($rec) -Directory $dir | Out-Null
        $calls = $dir.Calls.Count
        $second = Invoke-Run -Records @($rec) -Directory $dir
        (@($second.Status) | Sort-Object -Unique) -join ',' | Should -Be 'Skipped'
        $dir.Calls.Count | Should -Be $calls
    }

    It 'resolves a manager hired earlier in the same file' {
        $dir = New-MemoryDirectory -Seed
        $boss = New-Record @{ Row = 2; EmployeeId = 'E4001'; FirstName = 'Pat'; LastName = 'Quinn'; Title = 'IT Manager' }
        $tech = New-Record @{ Row = 3; EmployeeId = 'E4002'; FirstName = 'Lee'; LastName = 'Wong'; ManagerEmployeeId = 'E4001' }
        Invoke-Run -Records @($tech, $boss) -Directory $dir | Out-Null
        $dir.FindByEmployeeId('E4002').Manager | Should -Be 'pquinn'
    }

    It 'creates future hires disabled, then enables them on their start date' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E3003'; FirstName = 'Avery'; LastName = 'Lee'; EffectiveDate = [datetime]::new(2027, 1, 4) }
        Invoke-Run -Records @($rec) -Directory $dir | Out-Null
        $dir.FindByEmployeeId('E3003').Enabled | Should -BeFalse

        $early = Invoke-Run -Records @($rec) -Directory $dir -AsOf ([datetime]::new(2027, 1, 3))
        $early[0].Detail | Should -BeLike '*enabled on 2027-01-04*'

        $results = Invoke-Run -Records @($rec) -Directory $dir -AsOf ([datetime]::new(2027, 1, 4))
        $results.Action | Should -Contain 'EnableUser'
        $dir.FindByEmployeeId('E3003').Enabled | Should -BeTrue
    }

    It 'reports a name it cannot turn into a username as an error' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E3004'; FirstName = "$([char]0x674E)"; LastName = "$([char]0x738B)" }
        $results = Invoke-Run -Records @($rec) -Directory $dir
        $results[0].Status | Should -Be 'Error'
    }
}

Describe 'Role changes' {
    It 'moves the user and swaps only the groups automation manages' {
        $dir = New-MemoryDirectory -Seed
        $marcus = $dir.FindBySam('mbell')
        $marcus.Groups = @($marcus.Groups) + 'VPN-Users'   # granted by hand earlier
        $rec = New-Record @{ EmployeeId = 'E1002'; Action = 'Change'; FirstName = ''; LastName = ''; Department = 'Billing'; Title = 'Billing Specialist'; ManagerEmployeeId = 'E1003' }
        Invoke-Run -Records @($rec) -Directory $dir | Out-Null
        $marcus = $dir.FindBySam('mbell')
        $marcus.Ou | Should -Be $script:config.DepartmentOus['Billing']
        $marcus.Department | Should -Be 'Billing'
        $marcus.Manager | Should -Be 'pnatarajan'
        Get-GroupList $marcus | Should -Be 'All Staff,Billing-Staff,Finance-Share,VPN-Users'
    }

    It 'plans nothing when nothing changed' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E1004'; Action = 'Change'; FirstName = ''; LastName = ''; Department = 'Veterinary'; Title = 'Veterinary Technician' }
        $results = Invoke-Run -Records @($rec) -Directory $dir
        $results[0].Status | Should -Be 'Skipped'
        $results[0].Detail | Should -Be 'Nothing to change.'
    }

    It 'errors on an unknown employee instead of guessing' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E7777'; Action = 'Change'; Title = 'Boss' }
        (Invoke-Run -Records @($rec) -Directory $dir)[0].Status | Should -Be 'Error'
    }
}

Describe 'Offboarding' {
    It 'disables, records, strips groups and moves the account, but leaves Domain Admins for a human' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E1005'; Action = 'Terminate'; FirstName = ''; LastName = ''; Department = ''; Title = ''; Ticket = 'INC-1' }
        $results = Invoke-Run -Records @($rec) -Directory $dir
        $john = $dir.FindBySam('jsmith')
        $john.Enabled | Should -BeFalse
        $john.Ou | Should -Be $script:config.DisabledOu
        $john.Description | Should -BeLike 'Offboarded 2026-12-07 | Ticket INC-1 | Was IT, IT Support Specialist*'
        Get-GroupList $john | Should -Be 'Domain Admins'
        ($results | Where-Object Status -EQ 'NeedsReview').Detail | Should -BeLike "*protected group 'Domain Admins'*"
        $results[0].Action | Should -Be 'DisableUser'   # locked out before anything else
    }

    It 'skips someone already offboarded' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E1005'; Action = 'Terminate'; Ticket = 'INC-1' }
        Invoke-Run -Records @($rec) -Directory $dir | Out-Null
        (Invoke-Run -Records @($rec) -Directory $dir)[0].Detail | Should -Be 'Already offboarded.'
    }

    It 'keeps access until a future termination date' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E1003'; Action = 'Terminate'; Ticket = 'INC-2'; EffectiveDate = [datetime]::new(2030, 6, 30) }
        (Invoke-Run -Records @($rec) -Directory $dir)[0].Status | Should -Be 'Skipped'
        $dir.FindBySam('pnatarajan').Enabled | Should -BeTrue
    }
}

Describe 'Applying a plan safely' {
    It '-WhatIf previews every step and changes nothing' {
        $dir = New-MemoryDirectory -Seed
        $rec = New-Record @{ EmployeeId = 'E5001'; FirstName = 'Wes'; LastName = 'Hart' }
        $results = Invoke-Run -Records @($rec) -Directory $dir -Preview
        (@($results.Status) | Sort-Object -Unique) -join ',' | Should -Be 'WhatIf'
        $dir.Calls.Count | Should -Be 0
        $dir.FindByEmployeeId('E5001') | Should -BeNullOrEmpty
    }

    It 'stops one person after a failure but keeps going for everyone else' {
        $dir = New-MemoryDirectory -Seed
        $dir.Failures['AddToGroup:awest'] = 'Group not found'
        $a = New-Record @{ Row = 2; EmployeeId = 'E6001'; FirstName = 'Ali'; LastName = 'West' }
        $b = New-Record @{ Row = 3; EmployeeId = 'E6002'; FirstName = 'Bo'; LastName = 'East' }
        $results = Invoke-Run -Records @($a, $b) -Directory $dir 3>$null
        $forA = @($results | Where-Object EmployeeId -EQ 'E6001')
        $forA.Status | Should -Contain 'Failed'
        $forA.Status | Should -Contain 'NotRun'
        (@($results | Where-Object EmployeeId -EQ 'E6002').Status | Sort-Object -Unique) -join ',' | Should -Be 'Done'
    }
}

Describe 'Reports' {
    It 'writes CSV and HTML and HTML-encodes everything' {
        $row = [pscustomobject]@{
            Time = 't'; Row = 2; EmployeeId = 'E1'; Change = 'Hire'; SamAccountName = 'x'; Action = 'Skip'
            Detail = '<script>alert(1)</script>'; Status = 'Skipped'; Message = ''; Ticket = ''
        }
        $err = [pscustomobject]@{ Row = 5; EmployeeId = 'E9'; Reason = 'Bad & broken' }
        $out = Export-LifecycleReport -Results @($row) -FeedErrors @($err) -OutputDirectory (Join-Path -Path $TestDrive -ChildPath 'r')
        Test-Path -LiteralPath $out.Csv | Should -BeTrue
        $html = Get-Content -LiteralPath $out.Html -Raw
        $html | Should -Not -Match '<script>alert'
        $html | Should -Match '&lt;script&gt;'
        $html | Should -Match 'Bad &amp; broken'
    }
}

Describe 'Remove-ExpiredUser' {
    BeforeEach {
        $script:dir = New-MemoryDirectory
        $disabledOu = $script:config.DisabledOu
        $add = {
            param($sam, $enabled, $desc)
            $script:dir.Users[$sam] = [pscustomobject]@{
                SamAccountName = $sam; EmployeeId = $sam; GivenName = 'x'; Surname = 'y'; Department = ''; Title = ''
                Manager = $null; Enabled = $enabled; Ou = $disabledOu; Groups = @(); Description = $desc
            }
        }
        & $add 'old' $false 'Offboarded 2026-10-01 | Ticket INC-1'
        & $add 'recent' $false 'Offboarded 2026-11-30 | Ticket INC-2'
        & $add 'nodate' $false 'Left in a hurry'
        & $add 'stillon' $true 'Offboarded 2026-01-01 | Ticket INC-3'
    }

    It 'deletes only disabled accounts past retention with a provable date' {
        $results = Remove-ExpiredUser -Config $script:config -Directory $script:dir -AsOf $script:asOf -Confirm:$false
        ($results | Where-Object Status -EQ 'Deleted').SamAccountName | Should -Be 'old'
        $script:dir.Users.Keys | Should -Not -Contain 'old'
        $script:dir.Users.Keys | Should -Contain 'recent'
        $script:dir.Users.Keys | Should -Contain 'nodate'
        $script:dir.Users.Keys | Should -Contain 'stillon'
    }

    It 'changes nothing with -WhatIf' {
        $results = Remove-ExpiredUser -Config $script:config -Directory $script:dir -AsOf $script:asOf -WhatIf
        ($results | Where-Object SamAccountName -EQ 'old').Status | Should -Be 'WhatIf'
        $script:dir.Users.Keys | Should -Contain 'old'
    }
}

Describe 'End-to-end demo script' {
    It 'runs the sample HR file in demo mode and exits 2 (rejected rows and a manual review)' {
        $script = Join-Path -Path $script:root -ChildPath 'scripts/Invoke-UserLifecycle.ps1'
        $csv = Join-Path -Path $script:root -ChildPath 'samples/hr-feed.csv'
        & $script -CsvPath $csv -Demo -AsOf $script:asOf -ReportDirectory (Join-Path -Path $TestDrive -ChildPath 'demo') 6>$null 3>$null
        $LASTEXITCODE | Should -Be 2
        @(Get-ChildItem -Path (Join-Path -Path $TestDrive -ChildPath 'demo') -Filter '*.html').Count | Should -Be 1
    }
}
