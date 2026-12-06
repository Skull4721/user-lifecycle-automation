<#
.SYNOPSIS
Runs the whole user lifecycle: read the HR file, plan, apply, report.

.DESCRIPTION
Exit codes (for Task Scheduler or CI):
  0  everything applied (or previewed) cleanly
  1  at least one change failed
  2  no failures, but rows were rejected, had errors, or need manual review

.EXAMPLE
# Try it with no Active Directory at all (in-memory demo directory):
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath .\samples\hr-feed.csv -Demo

.EXAMPLE
# Preview real changes against your lab domain, then apply them:
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath \\hr\exports\today.csv -WhatIf
.\scripts\Invoke-UserLifecycle.ps1 -CsvPath \\hr\exports\today.csv
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$CsvPath,
    [string]$ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath '../config/lifecycle.config.json'),
    [string]$ReportDirectory = (Join-Path -Path $PSScriptRoot -ChildPath '../reports'),
    # Use an in-memory directory with sample employees instead of Active Directory.
    [switch]$Demo,
    # Domain controller to target (optional).
    [string]$Server,
    [datetime]$AsOf = (Get-Date).Date
)

$ErrorActionPreference = 'Stop'
$modulePath = Join-Path -Path $PSScriptRoot -ChildPath '../UserLifecycle/UserLifecycle.psd1'
Import-Module -Name $modulePath -Force

$config = Get-LifecycleConfig -Path $ConfigPath
if ($Demo) {
    $directory = New-MemoryDirectory -Seed
    Write-Information -MessageData 'Demo mode: using an in-memory directory. Nothing touches Active Directory.' -InformationAction Continue
}
else {
    $adParams = @{ UpnSuffix = $config.UpnSuffix }
    if ($Server) { $adParams['Server'] = $Server }
    $directory = New-ADDirectory @adParams
}

$feed = Import-HrFeed -Path $CsvPath -Config $config
$plan = Get-LifecyclePlan -Records $feed.Records -Config $config -Directory $directory -AsOf $AsOf
# Preference variables don't flow into module functions, so pass -WhatIf on explicitly.
$results = Invoke-LifecyclePlan -Plan $plan -Directory $directory -WhatIf:$WhatIfPreference
$report = Export-LifecycleReport -Results $results -FeedErrors $feed.Errors -OutputDirectory $ReportDirectory -WhatIfRun:$WhatIfPreference

$summary = $results | Group-Object -Property Status | Sort-Object -Property Name |
    ForEach-Object { "$($_.Name): $($_.Count)" }
Write-Information -MessageData ("Rows rejected: {0}. Steps: {1}" -f @($feed.Errors).Count, ($summary -join ', ')) -InformationAction Continue
Write-Information -MessageData "Report: $($report.Html)" -InformationAction Continue

$failed = @($results | Where-Object { $_.Status -eq 'Failed' }).Count
$attention = @($results | Where-Object { $_.Status -in @('Error', 'NeedsReview') }).Count + @($feed.Errors).Count
if ($failed -gt 0) { exit 1 }
if ($attention -gt 0) { exit 2 }
exit 0
