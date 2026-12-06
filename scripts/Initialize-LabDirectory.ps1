<#
.SYNOPSIS
Creates the OUs and groups from the config in a LAB domain. Safe to rerun:
anything that already exists is skipped.

.DESCRIPTION
Run this once on your lab domain controller (or a machine with RSAT) after
promoting it. See docs/lab-setup.md. Never point it at a production domain.

.EXAMPLE
.\scripts\Initialize-LabDirectory.ps1 -WhatIf
.\scripts\Initialize-LabDirectory.ps1
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath '../config/lifecycle.config.json')
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '../UserLifecycle/UserLifecycle.psd1') -Force
$config = Get-LifecycleConfig -Path $ConfigPath

function Test-OuExist {
    param([string]$DistinguishedName)
    try { [void](Get-ADOrganizationalUnit -Identity $DistinguishedName); return $true }
    catch { return $false }
}

# Every OU path from the config, parents first (shortest DN first).
$ouPaths = @($config.DepartmentOus.Values) + $config.DisabledOu
$allOus = New-Object -TypeName 'System.Collections.Generic.List[string]'
foreach ($dn in $ouPaths) {
    $parts = $dn -split '(?<!\\),'
    $domainParts = @($parts | Where-Object { $_ -like 'DC=*' })
    $ouParts = @($parts | Where-Object { $_ -like 'OU=*' })
    for ($i = $ouParts.Count - 1; $i -ge 0; $i--) {
        $candidate = (@($ouParts[$i..($ouParts.Count - 1)]) + $domainParts) -join ','
        if (-not $allOus.Contains($candidate)) { $allOus.Add($candidate) }
    }
}

foreach ($dn in ($allOus | Sort-Object -Property Length)) {
    if (Test-OuExist -DistinguishedName $dn) { Write-Verbose "OU exists: $dn"; continue }
    $name = ($dn -split '(?<!\\),')[0] -replace '^OU=', ''
    $parent = $dn.Substring($dn.IndexOf(',') + 1)
    if ($PSCmdlet.ShouldProcess($dn, 'Create OU')) {
        New-ADOrganizationalUnit -Name $name -Path $parent -ProtectedFromAccidentalDeletion $true
    }
}

$groupOu = ($config.DisabledOu -replace '^OU=[^,]+,', 'OU=Groups,')
if (-not (Test-OuExist -DistinguishedName $groupOu) -and $PSCmdlet.ShouldProcess($groupOu, 'Create OU')) {
    New-ADOrganizationalUnit -Name 'Groups' -Path ($groupOu.Substring($groupOu.IndexOf(',') + 1))
}

foreach ($group in $config.ManagedGroups) {
    $safe = $group.Replace("'", "''")
    if (Get-ADGroup -Filter "Name -eq '$safe'") { Write-Verbose "Group exists: $group"; continue }
    if ($PSCmdlet.ShouldProcess($group, 'Create security group')) {
        New-ADGroup -Name $group -GroupScope Global -GroupCategory Security -Path $groupOu
    }
}
Write-Information -MessageData 'Lab directory is ready.' -InformationAction Continue
