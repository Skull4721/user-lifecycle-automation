function ConvertTo-AsciiName {
    <#
    .SYNOPSIS
    Strips accents and anything that isn't A-Z, for use in usernames.
    Accented letters lose their accent, "O'Brien" -> 'OBrien', 'Smith-Jones' -> 'SmithJones'.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Text
    )

    $decomposed = $Text.Normalize([Text.NormalizationForm]::FormD)
    $builder = New-Object -TypeName System.Text.StringBuilder
    foreach ($ch in $decomposed.ToCharArray()) {
        $category = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch)
        if ($category -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$builder.Append($ch)
        }
    }
    return ($builder.ToString() -replace '[^A-Za-z]', '')
}

function Get-UniqueUserName {
    <#
    .SYNOPSIS
    Builds a sAMAccountName like 'jgarcia', adding 2, 3, ... until it is free.

    .DESCRIPTION
    $IsTaken is a scriptblock that returns $true if a name is already used in
    the directory. $Reserved holds names already given out earlier in the same
    run, so two new hires named John Smith on the same day get jsmith and jsmith2.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$FirstName,
        [Parameter(Mandatory)][string]$LastName,
        [Parameter(Mandatory)][scriptblock]$IsTaken,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Reserved,
        [ValidateRange(4, 20)][int]$MaxLength = 20
    )

    $first = ConvertTo-AsciiName -Text $FirstName
    $last = ConvertTo-AsciiName -Text $LastName
    if (-not $first -or -not $last) {
        throw "Can't build a username from '$FirstName $LastName' (no A-Z letters left after removing accents and symbols)."
    }

    $base = ($first.Substring(0, 1) + $last).ToLowerInvariant()
    for ($n = 1; $n -lt 1000; $n++) {
        $suffix = if ($n -eq 1) { '' } else { [string]$n }
        $room = $MaxLength - $suffix.Length
        $candidate = $base.Substring(0, [Math]::Min($base.Length, $room)) + $suffix
        if (-not $Reserved.Contains($candidate) -and -not (& $IsTaken $candidate)) {
            [void]$Reserved.Add($candidate)
            return $candidate
        }
    }
    throw "No free username found for '$FirstName $LastName'."
}

function Get-RandomPassword {
    <#
    .SYNOPSIS
    A cryptographically random password as a SecureString. It never exists as a
    plain string in this module, so it can't end up in logs or transcripts.
    #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param([ValidateRange(14, 128)][int]$Length = 20)

    $sets = @(
        'ABCDEFGHJKLMNPQRSTUVWXYZ',
        'abcdefghijkmnopqrstuvwxyz',
        '23456789',
        '!#$%&*+-=?@^_'
    )
    $all = -join $sets
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        # Unbiased index in [0, max) by rejection sampling.
        $pick = {
            param([int]$Max)
            $buffer = New-Object -TypeName byte[] -ArgumentList 4
            $limit = [uint32]::MaxValue - ([uint32]::MaxValue % [uint32]$Max)
            do {
                $rng.GetBytes($buffer)
                $value = [BitConverter]::ToUInt32($buffer, 0)
            } while ($value -ge $limit)
            return [int]($value % [uint32]$Max)
        }

        $chars = New-Object -TypeName System.Collections.Generic.List[char]
        foreach ($set in $sets) { $chars.Add($set[(& $pick $set.Length)]) }  # one of each kind
        while ($chars.Count -lt $Length) { $chars.Add($all[(& $pick $all.Length)]) }

        # Fisher-Yates shuffle so the guaranteed characters aren't always first.
        for ($i = $chars.Count - 1; $i -gt 0; $i--) {
            $j = & $pick ($i + 1)
            $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
        }

        $secure = New-Object -TypeName System.Security.SecureString
        foreach ($c in $chars) { $secure.AppendChar($c) }
        $secure.MakeReadOnly()
        return $secure
    }
    finally {
        $rng.Dispose()
    }
}
