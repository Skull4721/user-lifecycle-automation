function Get-LifecycleConfig {
    <#
    .SYNOPSIS
    Loads and validates the JSON config (OUs, group rules, retention).

    .DESCRIPTION
    Refuses configs that would let automation grant privileged groups such as
    Domain Admins: those must always be granted by a person.

    .EXAMPLE
    $config = Get-LifecycleConfig -Path .\config\lifecycle.config.json
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$Path
    )

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json

    foreach ($key in @('UpnSuffix', 'DepartmentOus', 'DisabledOu', 'BaseGroups', 'DepartmentGroups', 'TitleGroups', 'ProtectedGroups', 'RetentionDays')) {
        if (-not ($raw.PSObject.Properties.Name -contains $key)) {
            throw "Config '$Path' is missing '$key'."
        }
    }

    $toHashtable = {
        param($object)
        $table = @{}
        foreach ($p in $object.PSObject.Properties) { $table[$p.Name] = @($p.Value) }
        return $table
    }

    $departmentOus = @{}
    foreach ($p in $raw.DepartmentOus.PSObject.Properties) { $departmentOus[$p.Name] = [string]$p.Value }

    $config = [pscustomobject]@{
        UpnSuffix        = [string]$raw.UpnSuffix
        DepartmentOus    = $departmentOus
        DisabledOu       = [string]$raw.DisabledOu
        BaseGroups       = @($raw.BaseGroups)
        DepartmentGroups = & $toHashtable $raw.DepartmentGroups
        TitleGroups      = & $toHashtable $raw.TitleGroups
        ProtectedGroups  = @($raw.ProtectedGroups)
        RetentionDays    = [int]$raw.RetentionDays
        UsernameMaxLength = if ($raw.PSObject.Properties.Name -contains 'UsernameMaxLength') { [int]$raw.UsernameMaxLength } else { 20 }
        ManagedGroups    = @()
    }

    $managed = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    foreach ($g in $config.BaseGroups) { [void]$managed.Add($g) }
    foreach ($list in $config.DepartmentGroups.Values) { foreach ($g in $list) { [void]$managed.Add($g) } }
    foreach ($list in $config.TitleGroups.Values) { foreach ($g in $list) { [void]$managed.Add($g) } }

    $dangerous = @($managed | Where-Object { $config.ProtectedGroups -contains $_ })
    if ($dangerous.Count -gt 0) {
        throw "Config would let automation grant protected groups: $($dangerous -join ', '). Grant these by hand."
    }
    foreach ($dept in $config.DepartmentGroups.Keys) {
        if (-not $config.DepartmentOus.ContainsKey($dept)) {
            throw "DepartmentGroups has '$dept' but DepartmentOus doesn't."
        }
    }
    if ($config.RetentionDays -lt 1) { throw 'RetentionDays must be at least 1.' }

    $config.ManagedGroups = @($managed)
    return $config
}

function Get-DesiredGroup {
    <#
    .SYNOPSIS
    Groups a user should be in, from base + department + title rules.
    Title rules are wildcard patterns, e.g. '*Manager*'.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][pscustomobject]$Config,
        [Parameter(Mandatory)][string]$Department,
        [AllowEmptyString()][string]$Title = ''
    )

    $groups = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($g in $Config.BaseGroups) { if (-not $groups.Contains($g)) { $groups.Add($g) } }
    if ($Config.DepartmentGroups.ContainsKey($Department)) {
        foreach ($g in $Config.DepartmentGroups[$Department]) { if (-not $groups.Contains($g)) { $groups.Add($g) } }
    }
    foreach ($pattern in $Config.TitleGroups.Keys) {
        if ($Title -like $pattern) {
            foreach ($g in $Config.TitleGroups[$pattern]) { if (-not $groups.Contains($g)) { $groups.Add($g) } }
        }
    }
    return , $groups.ToArray()
}
