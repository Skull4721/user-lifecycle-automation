Set-StrictMode -Version 3.0

# Load private helpers first, then public commands.
foreach ($folder in @('Private', 'Public')) {
    $path = Join-Path -Path $PSScriptRoot -ChildPath $folder
    foreach ($file in Get-ChildItem -Path $path -Filter '*.ps1' | Sort-Object -Property Name) {
        . $file.FullName
    }
}

Export-ModuleMember -Function @(
    'Import-HrFeed',
    'Get-LifecyclePlan',
    'Invoke-LifecyclePlan',
    'Export-LifecycleReport',
    'Remove-ExpiredUser',
    'Get-LifecycleConfig',
    'New-ADDirectory',
    'New-MemoryDirectory'
)
