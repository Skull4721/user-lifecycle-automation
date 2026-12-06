@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @()
    Rules        = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            # Must run on Windows PowerShell 5.1 (where the AD module lives) and PowerShell 7.
            TargetVersions = @('5.1', '7.0')
        }
    }
}
