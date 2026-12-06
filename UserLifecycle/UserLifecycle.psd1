@{
    RootModule           = 'UserLifecycle.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = '6f1c2a7e-4b8d-4c1e-9a3f-2d5e8b7c9a10'
    Author               = 'Skull4721'
    Description          = 'Automates Active Directory onboarding, role changes and offboarding from an HR CSV, with -WhatIf previews, idempotent runs and HTML/CSV reports.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @(
        'Import-HrFeed',
        'Get-LifecyclePlan',
        'Invoke-LifecyclePlan',
        'Export-LifecycleReport',
        'Remove-ExpiredUser',
        'Get-LifecycleConfig',
        'New-ADDirectory',
        'New-MemoryDirectory'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags = @('ActiveDirectory', 'Onboarding', 'Offboarding', 'Automation', 'IAM')
        }
    }
}
