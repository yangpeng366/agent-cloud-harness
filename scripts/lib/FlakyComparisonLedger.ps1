# FlakyComparisonLedger.ps1
#
# Durable, git-tracked evidence ledger for the FEAT-05 flaky rate comparison
# (docs/FEAT-05_FLAKY_RATE_COMPARISON_DESIGN.md §2.3).
#
# Why this exists: Run-FlakyComparison.ps1 writes its reports under .tmp/, which is
# gitignored and pruned after 7 days, so every measured pass_rate / p50 / p95 for the
# short / medium / long buckets disappeared from disk within a week and survived only
# as prose in docs/INITIATIVES/FEAT-05.md. This ledger appends one compact JSON line per
# (stamp, bucket, pass) into docs/evaluation/runs/flaky-comparison-ledger.jsonl so the numbers
# stay queryable and diffable.
#
# Contract:
#   - one JSON object per line, LF separators, UTF-8 without BOM
#   - upsert key = <bucket>|<pass_name>|<stamp>  (re-running a pass replaces its line)
#   - reader throws on malformed JSON so a corrupt evidence file cannot pass silently

# Self-contained: the bucket derivation reuses the comma-arg normaliser, which lives in
# the args library. Dot-sourcing it twice is a no-op.
. (Join-Path $PSScriptRoot 'FlakyComparisonArgs.ps1')

function Get-FlakyComparisonBucket {
    param([string[]]$CaseKeys)
    $keys = @(Expand-FlakyComparisonArgValues -Values $CaseKeys)
    if ($keys.Count -eq 0) { return 'unknown' }
    $prefixes = @($keys | ForEach-Object {
        $value = [string]$_
        $index = $value.IndexOf('-')
        if ($index -gt 0) { $value.Substring(0, $index) } else { $value }
    } | Sort-Object -Unique)
    if ($prefixes.Count -eq 1) { return [string]$prefixes[0] }
    return 'mixed'
}

function Get-FlakyComparisonLedgerKey {
    param([object]$Record)
    if (-not $Record) { return $null }
    return '{0}|{1}|{2}' -f [string]$Record.bucket, [string]$Record.pass_name, [string]$Record.stamp
}

function ConvertTo-FlakyComparisonLegRecord {
    param([object]$Leg)
    if (-not $Leg) {
        return [ordered]@{
            pass_count = $null; fail_count = $null; pass_rate = $null
            comparable_count = $null; comparable_pass_rate = $null
            duration_p50_ms = $null; duration_p95_ms = $null; exit_code = $null
        }
    }
    return [ordered]@{
        pass_count            = if ($null -ne $Leg.pass_count) { [int]$Leg.pass_count } else { $null }
        fail_count            = if ($null -ne $Leg.fail_count) { [int]$Leg.fail_count } else { $null }
        pass_rate             = if ($null -ne $Leg.pass_rate) { [double]$Leg.pass_rate } else { $null }
        comparable_count      = if ($null -ne $Leg.comparable_count) { [int]$Leg.comparable_count } else { $null }
        comparable_pass_rate  = if ($null -ne $Leg.comparable_pass_rate) { [double]$Leg.comparable_pass_rate } else { $null }
        duration_p50_ms       = if ($null -ne $Leg.duration_p50_ms) { [int]$Leg.duration_p50_ms } else { $null }
        duration_p95_ms       = if ($null -ne $Leg.duration_p95_ms) { [int]$Leg.duration_p95_ms } else { $null }
        exit_code             = if ($null -ne $Leg.exit_code) { [int]$Leg.exit_code } else { $null }
    }
}

function ConvertTo-FlakyComparisonLedgerRecord {
    param(
        [object]$Summary,
        [string]$PassName = 'compare',
        [string]$Bucket = '',
        [string]$Source = 'run',
        [string]$Note = '',
        [switch]$NoTimestamp
    )
    if (-not $Summary) { return $null }
    $caseKeys = @(Expand-FlakyComparisonArgValues -Values @($Summary.case_keys))
    if ([string]::IsNullOrWhiteSpace($Bucket)) { $Bucket = Get-FlakyComparisonBucket -CaseKeys $caseKeys }
    $record = [ordered]@{
        schema_version = 1
        recorded_at    = if ($NoTimestamp) { $null } else { [DateTime]::UtcNow.ToString('o') }
        stamp          = [string]$Summary.stamp
        bucket         = $Bucket
        pass_name      = $PassName
        case_keys      = $caseKeys
        modes          = @($Summary.modes)
        diff           = ConvertTo-FlakyComparisonLegRecord -Leg $Summary.diff
        structured     = ConvertTo-FlakyComparisonLegRecord -Leg $Summary.structured
        pass_rate_lift = if ($null -ne $Summary.pass_rate_lift) { [double]$Summary.pass_rate_lift } else { $null }
        source         = $Source
        note           = $Note
        summary_path   = if ($Summary.overall) { [string]$Summary.overall.summary_path } else { $null }
    }
    return $record
}

function Read-FlakyComparisonLedger {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $records = New-Object System.Collections.Generic.List[object]
    $lineNumber = 0
    $pending = New-Object System.Collections.Generic.Queue[object]
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        $lineNumber++
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        # Contract: one flat JSON object per line. ConvertFrom-Json enumerates arrays, so a
        # single-element nested line (["{"...}"]) would silently collapse into a valid
        # object; reject the bracket form before parsing instead of relying on shape checks.
        if ($line.TrimStart().StartsWith('[')) {
            throw ("FlakyComparisonLedger: nested array record at {0}:{1} - rewrite this ledger line as a single JSON object" -f $Path, $lineNumber)
        }
        try {
            $parsed = $line | ConvertFrom-Json
        }
        catch {
            throw ("FlakyComparisonLedger: malformed JSON at {0}:{1} - {2}" -f $Path, $lineNumber, $_.Exception.Message)
        }
        # A record is one flat object. An array here means a previous writer nested the
        # line ($kept received a whole array as a single item and re-serialised it), so
        # fail loudly instead of quietly carrying a growing [[[{ ... }]]] blob forward.
        $pending.Enqueue(@{ value = $parsed; line = $lineNumber })
    }
    while ($pending.Count -gt 0) {
        $entry = $pending.Dequeue()
        $value = $entry.value
        if ($value -is [System.Array]) {
            throw ("FlakyComparisonLedger: nested array record at {0}:{1} - rewrite this ledger line as a single JSON object" -f $Path, $entry.line)
        }
        if ([string]::IsNullOrWhiteSpace([string]$value.stamp) -or [string]::IsNullOrWhiteSpace([string]$value.bucket)) {
            throw ("FlakyComparisonLedger: record at {0}:{1} is missing stamp/bucket" -f $Path, $entry.line)
        }
        $records.Add($value)
    }
    # No `,` wrapper: callers use @(...) and a stray single-element array would be
    # persisted as a nested array by Add-FlakyComparisonLedgerRecord.
    return $records.ToArray()
}

function Add-FlakyComparisonLedgerRecord {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][object]$Record
    )
    $key = Get-FlakyComparisonLedgerKey -Record $Record
    if ($null -eq $key) { throw 'Add-FlakyComparisonLedgerRecord: record has no identity' }

    $existing = @(Read-FlakyComparisonLedger -Path $Path)
    $kept = New-Object System.Collections.Generic.List[object]
    $replaced = $false
    foreach ($item in $existing) {
        # Defensive: never let a non-plain object (e.g. an array) reach ConvertTo-Json,
        # which would nest the whole line one level deeper on every subsequent write.
        if ($item -is [System.Array]) { throw 'Add-FlakyComparisonLedgerRecord: nested array record in ledger; rewrite the line first' }
        if ((Get-FlakyComparisonLedgerKey -Record $item) -eq $key) {
            $replaced = $true
            continue
        }
        $kept.Add($item)
    }
    $kept.Add($Record)

    $directory = Split-Path -Parent $Path
    if ($directory -and -not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }
    $lines = @($kept | ForEach-Object { ($_ | ConvertTo-Json -Depth 8 -Compress) })
    $text = ($lines -join "`n") + "`n"
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.UTF8Encoding]::new($false))
    return [pscustomobject]@{ replaced = $replaced; count = $kept.Count; key = $key }
}

function Format-FlakyComparisonLedger {
    param([object[]]$Records, [switch]$LatestOnly)
    $items = @($Records | Where-Object { $_ })
    if ($LatestOnly) {
        # Newest stamp per bucket+pass; stamps are sortable 'yyyyMMdd-HHmmss'.
        $items = @($items |
            Group-Object { '{0}|{1}' -f $_.bucket, $_.pass_name } |
            ForEach-Object { $_.Group | Sort-Object stamp | Select-Object -Last 1 } |
            Sort-Object bucket, pass_name)
    }
    $fmtDuration = { param($ms) if ($null -eq $ms) { '-' } else { '{0}ms' -f $ms } }
    $fmtRate = { param($rate) if ($null -eq $rate) { '-' } else { '{0:0.0000}' -f [double]$rate } }
    $rows = foreach ($item in $items) {
        [pscustomobject]@{
            stamp         = [string]$item.stamp
            bucket        = [string]$item.bucket
            pass          = [string]$item.pass_name
            cases         = (@($item.case_keys)).Count
            diff_rate     = & $fmtRate $item.diff.pass_rate
            diff_p50      = & $fmtDuration $item.diff.duration_p50_ms
            diff_p95      = & $fmtDuration $item.diff.duration_p95_ms
            struct_rate   = & $fmtRate $item.structured.pass_rate
            struct_p50    = & $fmtDuration $item.structured.duration_p50_ms
            struct_p95    = & $fmtDuration $item.structured.duration_p95_ms
            lift          = & $fmtRate $item.pass_rate_lift
            source        = [string]$item.source
        }
    }
    return @($rows)
}
