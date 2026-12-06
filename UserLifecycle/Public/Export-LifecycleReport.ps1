function Export-LifecycleReport {
    <#
    .SYNOPSIS
    Writes a CSV and a readable HTML report of a run, and returns their paths.

    .EXAMPLE
    Export-LifecycleReport -Results $results -FeedErrors $feed.Errors -OutputDirectory .\reports
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Results,
        [AllowEmptyCollection()][object[]]$FeedErrors = @(),
        [Parameter(Mandatory)][string]$OutputDirectory,
        [switch]$WhatIfRun
    )

    if (-not (Test-Path -LiteralPath $OutputDirectory)) {
        New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    }
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $csvPath = Join-Path -Path $OutputDirectory -ChildPath "lifecycle-$stamp.csv"
    $htmlPath = Join-Path -Path $OutputDirectory -ChildPath "lifecycle-$stamp.html"

    $Results | Select-Object Time, Row, EmployeeId, Change, SamAccountName, Action, Detail, Status, Message, Ticket |
        Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8

    $enc = { param($s) [System.Net.WebUtility]::HtmlEncode([string]$s) }
    $count = { param($name) @($Results | Where-Object { $_.Status -eq $name }).Count }
    $people = @($Results | Select-Object -ExpandProperty EmployeeId -Unique).Count

    $rows = foreach ($r in $Results) {
        "<tr class='s-$(& $enc $r.Status)'><td>$(& $enc $r.EmployeeId)</td><td>$(& $enc $r.SamAccountName)</td>" +
        "<td>$(& $enc $r.Change)</td><td>$(& $enc $r.Action)</td><td>$(& $enc $r.Detail)</td>" +
        "<td><span class='badge'>$(& $enc $r.Status)</span></td><td>$(& $enc $r.Message)</td></tr>"
    }
    $errorRows = foreach ($e in $FeedErrors) {
        "<tr><td>$(& $enc $e.Row)</td><td>$(& $enc $e.EmployeeId)</td><td>$(& $enc $e.Reason)</td></tr>"
    }
    $mode = if ($WhatIfRun) { '<p class="whatif">Preview only (-WhatIf): nothing was changed.</p>' } else { '' }
    $errorsBlock = if (@($FeedErrors).Count -gt 0) {
        "<h2>Rows rejected from the HR file ($(@($FeedErrors).Count))</h2><table><tr><th>Row</th><th>EmployeeId</th><th>Reason</th></tr>$($errorRows -join '')</table>"
    }
    else { '' }

    $html = @"
<!doctype html>
<html><head><meta charset="utf-8"><title>User lifecycle run $stamp</title>
<style>
body{font-family:Segoe UI,system-ui,sans-serif;margin:24px;color:#1b2430}
h1{font-size:20px} h2{font-size:16px;margin-top:28px}
.cards{display:flex;gap:10px;flex-wrap:wrap}.card{border:1px solid #dfe4ea;border-radius:8px;padding:10px 14px;min-width:110px}
.card b{display:block;font-size:22px}
table{border-collapse:collapse;width:100%;font-size:13px}th,td{border-bottom:1px solid #e6e9ee;padding:6px 8px;text-align:left;vertical-align:top}
th{color:#66727f;font-weight:600}.badge{padding:1px 8px;border-radius:9px;background:#eef1f5;font-weight:600}
.s-Done .badge{background:#e6f4ea;color:#1d7a43}.s-Failed .badge,.s-Error .badge{background:#fdecea;color:#c0352b}
.s-NeedsReview .badge{background:#fff3e0;color:#b26a00}.s-WhatIf .badge{background:#e8f0fe;color:#2357c6}
.whatif{background:#e8f0fe;padding:8px 12px;border-radius:6px}
</style></head><body>
<h1>User lifecycle run: $stamp</h1>
$mode
<div class="cards">
<div class="card"><b>$people</b>people</div>
<div class="card"><b>$(& $count 'Done')</b>changes made</div>
<div class="card"><b>$(& $count 'WhatIf')</b>previewed</div>
<div class="card"><b>$(& $count 'Skipped')</b>skipped</div>
<div class="card"><b>$(& $count 'NeedsReview')</b>need manual review</div>
<div class="card"><b>$((& $count 'Failed') + (& $count 'Error'))</b>failed / errors</div>
<div class="card"><b>$(@($FeedErrors).Count)</b>rejected rows</div>
</div>
$errorsBlock
<h2>Steps</h2>
<table><tr><th>EmployeeId</th><th>User</th><th>Change</th><th>Action</th><th>Detail</th><th>Status</th><th>Message</th></tr>
$($rows -join "`n")
</table>
<p style="color:#66727f;font-size:12px">Temporary passwords are never included in this report.</p>
</body></html>
"@
    Set-Content -LiteralPath $htmlPath -Value $html -Encoding UTF8
    return [pscustomobject]@{ Csv = $csvPath; Html = $htmlPath }
}
