# A "directory" is an object with the methods below. The lifecycle code only
# talks to this interface, so the same plan logic runs against real Active
# Directory (New-ADDirectory) or an in-memory copy (New-MemoryDirectory) used
# by the tests and the no-lab demo.
#
#   FindByEmployeeId(id)          -> user or $null
#   FindBySam(sam)                -> user or $null
#   SamExists(sam)                -> bool
#   CreateUser(spec)              -> (spec: hashtable, includes Password SecureString)
#   SetAttributes(sam, hashtable)
#   MoveUser(sam, ouDn)
#   AddToGroup(sam, group) / RemoveFromGroup(sam, group)
#   EnableUser(sam) / DisableUser(sam)
#   ResetPassword(sam, secureString)
#   GetUsersInOu(ouDn)            -> users
#   RemoveUser(sam)
#
# A user is a pscustomobject with: SamAccountName, EmployeeId, GivenName,
# Surname, Department, Title, Manager (sam), Enabled, Ou, Groups, Description.

function New-MemoryDirectory {
    <#
    .SYNOPSIS
    An in-memory directory for tests and for trying the tool without a lab.

    .EXAMPLE
    $dir = New-MemoryDirectory -Seed
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Creates an in-memory object; changes nothing.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # Pre-load a few existing employees so changes and departures have someone to act on.
        [switch]$Seed,
        [string]$UsersOu = 'OU=Users,OU=Corp,DC=corp,DC=lab'
    )

    $dir = [pscustomobject]@{
        Users    = @{}   # sam -> user
        Calls    = New-Object -TypeName 'System.Collections.Generic.List[string]'  # what was changed, for tests
        Failures = @{}   # "Method:sam" -> message, to simulate errors in tests
    }

    $dir | Add-Member -MemberType ScriptMethod -Name Fail -Value {
        param([string]$method, [string]$sam)
        $key = "${method}:${sam}"
        if ($this.Failures.ContainsKey($key)) { throw $this.Failures[$key] }
        $this.Calls.Add($key)
    }
    $dir | Add-Member -MemberType ScriptMethod -Name Get -Value {
        param([string]$sam)
        if (-not $this.Users.ContainsKey($sam)) { throw "No such user '$sam'." }
        return $this.Users[$sam]
    }
    $dir | Add-Member -MemberType ScriptMethod -Name FindByEmployeeId -Value {
        param([string]$id)
        foreach ($u in $this.Users.Values) { if ($u.EmployeeId -eq $id) { return $u } }
        return $null
    }
    $dir | Add-Member -MemberType ScriptMethod -Name FindBySam -Value {
        param([string]$sam)
        if ($this.Users.ContainsKey($sam)) { return $this.Users[$sam] }
        return $null
    }
    $dir | Add-Member -MemberType ScriptMethod -Name SamExists -Value {
        param([string]$sam)
        return $this.Users.ContainsKey($sam)
    }
    $dir | Add-Member -MemberType ScriptMethod -Name CreateUser -Value {
        param([hashtable]$spec)
        $this.Fail('CreateUser', $spec.SamAccountName)
        if ($this.Users.ContainsKey($spec.SamAccountName)) { throw "User '$($spec.SamAccountName)' already exists." }
        if ($spec.Password -isnot [securestring]) { throw 'Password must be a SecureString.' }
        $this.Users[$spec.SamAccountName] = [pscustomobject]@{
            SamAccountName = $spec.SamAccountName
            EmployeeId     = $spec.EmployeeId
            GivenName      = $spec.GivenName
            Surname        = $spec.Surname
            Department     = $spec.Department
            Title          = $spec.Title
            Manager        = $spec.Manager
            Enabled        = [bool]$spec.Enabled
            Ou             = $spec.Ou
            Groups         = @()
            Description    = ''
        }
    }
    $dir | Add-Member -MemberType ScriptMethod -Name SetAttributes -Value {
        param([string]$sam, [hashtable]$attributes)
        $this.Fail('SetAttributes', $sam)
        $user = $this.Get($sam)
        foreach ($k in $attributes.Keys) { $user.$k = $attributes[$k] }
    }
    $dir | Add-Member -MemberType ScriptMethod -Name MoveUser -Value {
        param([string]$sam, [string]$ou)
        $this.Fail('MoveUser', $sam)
        $this.Get($sam).Ou = $ou
    }
    $dir | Add-Member -MemberType ScriptMethod -Name AddToGroup -Value {
        param([string]$sam, [string]$group)
        $this.Fail('AddToGroup', $sam)
        $user = $this.Get($sam)
        if ($user.Groups -notcontains $group) { $user.Groups = @($user.Groups) + $group }
    }
    $dir | Add-Member -MemberType ScriptMethod -Name RemoveFromGroup -Value {
        param([string]$sam, [string]$group)
        $this.Fail('RemoveFromGroup', $sam)
        $user = $this.Get($sam)
        $user.Groups = @($user.Groups | Where-Object { $_ -ne $group })
    }
    $dir | Add-Member -MemberType ScriptMethod -Name EnableUser -Value {
        param([string]$sam)
        $this.Fail('EnableUser', $sam)
        $this.Get($sam).Enabled = $true
    }
    $dir | Add-Member -MemberType ScriptMethod -Name DisableUser -Value {
        param([string]$sam)
        $this.Fail('DisableUser', $sam)
        $this.Get($sam).Enabled = $false
    }
    $dir | Add-Member -MemberType ScriptMethod -Name ResetPassword -Value {
        param([string]$sam, [securestring]$password)
        $this.Fail('ResetPassword', $sam)
        [void]$this.Get($sam)
        if ($null -eq $password) { throw 'Password required.' }
    }
    $dir | Add-Member -MemberType ScriptMethod -Name GetUsersInOu -Value {
        param([string]$ou)
        return @($this.Users.Values | Where-Object { $_.Ou -eq $ou })
    }
    $dir | Add-Member -MemberType ScriptMethod -Name RemoveUser -Value {
        param([string]$sam)
        $this.Fail('RemoveUser', $sam)
        [void]$this.Get($sam)
        $this.Users.Remove($sam)
    }

    if ($Seed) {
        $people = @(
            @('E1001', 'Dana', 'Whitaker', 'Veterinary', 'Practice Manager', $null, @('All Staff', 'Vet-Clinical', 'Managers')),
            @('E1002', 'Marcus', 'Bell', 'Front Desk', 'Receptionist', 'dwhitaker', @('All Staff', 'FrontDesk-Staff', 'Printer-FrontDesk')),
            @('E1003', 'Priya', 'Natarajan', 'Billing', 'Billing Specialist', 'dwhitaker', @('All Staff', 'Billing-Staff', 'Finance-Share')),
            @('E1004', 'Tom', 'Reyes', 'Veterinary', 'Veterinary Technician', 'dwhitaker', @('All Staff', 'Vet-Clinical', 'XRay-Workstations')),
            @('E1005', 'John', 'Smith', 'IT', 'IT Support Specialist', 'dwhitaker', @('All Staff', 'IT-Staff', 'IT-Helpdesk-Tier1', 'Domain Admins'))
        )
        foreach ($p in $people) {
            $sam = ($p[1].Substring(0, 1) + $p[2]).ToLowerInvariant()
            $dir.Users[$sam] = [pscustomobject]@{
                SamAccountName = $sam; EmployeeId = $p[0]; GivenName = $p[1]; Surname = $p[2]
                Department = $p[3]; Title = $p[4]; Manager = $p[5]; Enabled = $true
                Ou = $UsersOu.Replace('OU=Users', "OU=$($p[3]),OU=Users"); Groups = $p[6]; Description = ''
            }
        }
    }
    return $dir
}

function New-ADDirectory {
    <#
    .SYNOPSIS
    The real thing: a directory backed by the ActiveDirectory module (RSAT).

    .EXAMPLE
    $dir = New-ADDirectory -UpnSuffix corp.lab
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Returns a wrapper object; changes nothing by itself.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$UpnSuffix,
        [string]$Server
    )

    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'The ActiveDirectory module is not installed. Install RSAT (Settings > Optional features > RSAT: Active Directory) or run on a domain controller.'
    }
    Import-Module ActiveDirectory -ErrorAction Stop

    $common = @{ ErrorAction = 'Stop' }
    if ($Server) { $common['Server'] = $Server }
    $properties = @('employeeID', 'GivenName', 'Surname', 'Department', 'Title', 'Manager', 'Enabled', 'MemberOf', 'Description', 'DistinguishedName')

    $dir = [pscustomobject]@{ UpnSuffix = $UpnSuffix; Common = $common; Properties = $properties }

    $dir | Add-Member -MemberType ScriptMethod -Name Convert -Value {
        param($ad)
        if ($null -eq $ad) { return $null }
        $c = $this.Common
        $managerSam = $null
        if ($ad.Manager) { $managerSam = (Get-ADUser -Identity $ad.Manager @c).SamAccountName }
        return [pscustomobject]@{
            SamAccountName = $ad.SamAccountName
            EmployeeId     = $ad.employeeID
            GivenName      = $ad.GivenName
            Surname        = $ad.Surname
            Department     = $ad.Department
            Title          = $ad.Title
            Manager        = $managerSam
            Enabled        = [bool]$ad.Enabled
            Ou             = ($ad.DistinguishedName -replace '^CN=.+?(?<!\\),', '')
            Groups         = @($ad.MemberOf | ForEach-Object { (Get-ADGroup -Identity $_ @c).Name })
            Description    = [string]$ad.Description
        }
    }
    $dir | Add-Member -MemberType ScriptMethod -Name FindByEmployeeId -Value {
        param([string]$id)
        $safe = $id.Replace("'", "''")  # escape for the -Filter string
        $c = $this.Common
        $found = @(Get-ADUser -Filter "employeeID -eq '$safe'" -Properties $this.Properties @c)
        if ($found.Count -gt 1) { throw "More than one account has employeeID '$id'. Fix this by hand first." }
        if ($found.Count -eq 0) { return $null }
        return $this.Convert($found[0])
    }
    $dir | Add-Member -MemberType ScriptMethod -Name FindBySam -Value {
        param([string]$sam)
        $safe = $sam.Replace("'", "''")
        $c = $this.Common
        return $this.Convert((Get-ADUser -Filter "sAMAccountName -eq '$safe'" -Properties $this.Properties @c | Select-Object -First 1))
    }
    $dir | Add-Member -MemberType ScriptMethod -Name SamExists -Value {
        param([string]$sam)
        $safe = $sam.Replace("'", "''")
        $c = $this.Common
        return [bool](Get-ADUser -Filter "sAMAccountName -eq '$safe'" @c)
    }
    $dir | Add-Member -MemberType ScriptMethod -Name CreateUser -Value {
        param([hashtable]$spec)
        $c = $this.Common
        $params = @{
            Name                  = "$($spec.GivenName) $($spec.Surname)"
            DisplayName           = "$($spec.GivenName) $($spec.Surname)"
            GivenName             = $spec.GivenName
            Surname               = $spec.Surname
            SamAccountName        = $spec.SamAccountName
            UserPrincipalName     = "$($spec.SamAccountName)@$($this.UpnSuffix)"
            EmployeeID            = $spec.EmployeeId
            Department            = $spec.Department
            Title                 = $spec.Title
            Path                  = $spec.Ou
            AccountPassword       = $spec.Password
            Enabled               = [bool]$spec.Enabled
            ChangePasswordAtLogon = $true
        }
        if ($spec.Manager) { $params['Manager'] = $spec.Manager }
        New-ADUser @params @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name SetAttributes -Value {
        param([string]$sam, [hashtable]$attributes)
        $c = $this.Common
        # Set-ADUser rejects empty values; blank attributes are cleared instead.
        $set = @{}
        $clear = New-Object -TypeName 'System.Collections.Generic.List[string]'
        foreach ($k in $attributes.Keys) {
            if ([string]::IsNullOrEmpty([string]$attributes[$k])) { $clear.Add($k.ToLowerInvariant()) }
            else { $set[$k] = $attributes[$k] }
        }
        if ($set.Count -gt 0) { Set-ADUser -Identity $sam @set @c }
        if ($clear.Count -gt 0) { Set-ADUser -Identity $sam -Clear $clear.ToArray() @c }
    }
    $dir | Add-Member -MemberType ScriptMethod -Name MoveUser -Value {
        param([string]$sam, [string]$ou)
        $c = $this.Common
        $dn = (Get-ADUser -Identity $sam @c).DistinguishedName
        Move-ADObject -Identity $dn -TargetPath $ou @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name AddToGroup -Value {
        param([string]$sam, [string]$group)
        $c = $this.Common
        Add-ADGroupMember -Identity $group -Members $sam @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name RemoveFromGroup -Value {
        param([string]$sam, [string]$group)
        $c = $this.Common
        Remove-ADGroupMember -Identity $group -Members $sam -Confirm:$false @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name EnableUser -Value {
        param([string]$sam)
        $c = $this.Common
        Enable-ADAccount -Identity $sam @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name DisableUser -Value {
        param([string]$sam)
        $c = $this.Common
        Disable-ADAccount -Identity $sam @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name ResetPassword -Value {
        param([string]$sam, [securestring]$password)
        $c = $this.Common
        Set-ADAccountPassword -Identity $sam -Reset -NewPassword $password @c
    }
    $dir | Add-Member -MemberType ScriptMethod -Name GetUsersInOu -Value {
        param([string]$ou)
        $c = $this.Common
        $self = $this
        return @(Get-ADUser -Filter * -SearchBase $ou -SearchScope OneLevel -Properties $this.Properties @c |
                ForEach-Object { $self.Convert($_) })
    }
    $dir | Add-Member -MemberType ScriptMethod -Name RemoveUser -Value {
        param([string]$sam)
        $c = $this.Common
        Remove-ADUser -Identity $sam -Confirm:$false @c
    }
    return $dir
}
