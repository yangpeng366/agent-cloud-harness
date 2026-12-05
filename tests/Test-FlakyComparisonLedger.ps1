# Test-FlakyComparisonLedger.ps1
#
# Contract test for scripts/lib/FlakyComparisonLedger.ps1 -- the durable, git-tracked
# evidence ledger that keeps FEAT-05 pass_rate / p50 / p95 after .tmp/ is pruned.

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'scripts\lib\FlakyComparisonArgs.ps1')
. (Join-Path $repoRoot 'scripts\lib\FlakyComparisonLedger.ps1')

$pass = 0
$fail = 0
function Assert-Eq {
    param($Expected, $Actual, [string]$Label)
    if ($Expected -eq $Actual) { Write-Host "[OK]  $Label"; $script:pass++ }
    else { Write-Host "[FAIL] $Label expected='$Expected' actual='$Actual'"; $script:fail++ }
}
function Assert-True {
    param([bool]$Condition, [string]$Label)
    if ($Condition) { Write-Host "[OK]  $Label"; $script:pass++ }
    else { Write-Host "[FAIL] $Label"; $script:fail++ }
}
function Assert-Throws {
    param([scriptblock]$Block, [string]$Label)
    try { & $Block; Write-Host "[FAIL] $Label (no exception)"; $script:fail++ }
    catch { Write-Host "[OK]  $Label"; $script:pass++ }
}

# --- bucket derivation -------------------------------------------------------
Assert-Eq 'short' (Get-FlakyComparisonBucket -CaseKeys @('short-001')) 'bucket: single short case'
Assert-Eq 'medium' (Get-FlakyComparisonBucket -CaseKeys @('medium-001', 'medium-002')) 'bucket: same prefix'
Assert-Eq 'mixed' (Get-FlakyComparisonBucket -CaseKeys @('short-001', 'long-001')) 'bucket: mixed prefixes'
Assert-Eq 'medium' (Get-FlakyComparisonBucket -CaseKeys @('medium-001,medium-002')) 'bucket: comma arg expanded'
Assert-Eq 'unknown' (Get-FlakyComparisonBucket -CaseKeys @()) 'bucket: no cases'
Assert-Eq 'nocase' (Get-FlakyComparisonBucket -CaseKeys @('nocase')) 'bucket: dashless case key'

# --- record conversion -------------------------------------------------------
$summary = [ordered]@{
    schema_version  = 1
    stamp           = '20261129-101010'
    case_keys       = @('long-001', 'long-002')
    modes           = @('strong_only')
    diff            = [ordered]@{ pass_count = 3; fail_count = 1; pass_rate = 0.75; comparable_count = 4
                                  comparable_pass_rate = 0.75; duration_p50_ms = 4100; duration_p95_ms = 9000 }
    structured      = [ordered]@{ pass_count = 4; fail_count = 0; pass_rate = 1.0; comparable_count = 0
                                  comparable_pass_rate = $null; duration_p50_ms = 2800; duration_p95_ms = 3100 }
    pass_rate_lift  = 0.25
    overall         = [ordered]@{ summary_path = '.tmp/flaky-comparison/x-flaky-comparison.json' }
}
$record = ConvertTo-FlakyComparisonLedgerRecord -Summary $summary -PassName 'compare' -Bucket 'long'
Assert-Eq '20261129-101010' $record.stamp 'record: stamp carried'
Assert-Eq 'long' $record.bucket 'record: bucket carried'
Assert-Eq 'compare' $record.pass_name 'record: pass name carried'
Assert-Eq 2 (@($record.case_keys).Count) 'record: case keys carried'
Assert-Eq 0.75 ([double]$record.diff.pass_rate) 'record: diff pass_rate'
Assert-Eq 4100 ([int]$record.diff.duration_p50_ms) 'record: diff p50'
Assert-Eq 1.0 ([double]$record.structured.pass_rate) 'record: structured pass_rate'
Assert-Eq 3100 ([int]$record.structured.duration_p95_ms) 'record: structured p95'
Assert-True ($null -eq $record.structured.comparable_pass_rate) 'record: null leg field stays null'
Assert-Eq 0.25 ([double]$record.pass_rate_lift) 'record: lift carried'
Assert-Eq 1 $record.schema_version 'record: schema_version'
Assert-Eq 'run' $record.source 'record: default source'

$nullRecord = ConvertTo-FlakyComparisonLedgerRecord -Summary $null
Assert-True ($null -eq $nullRecord) 'record: null summary returns null'

$partial = ConvertTo-FlakyComparisonLedgerRecord -Summary ([ordered]@{
    stamp = '20261129-101011'; case_keys = @('short-001'); modes = @('strong_only')
    diff = $null; structured = [ordered]@{ pass_rate = 1.0 }; pass_rate_lift = $null
}) -PassName 'seed'
Assert-Eq 'short' $partial.bucket 'record: bucket derived when not supplied'
Assert-True ($null -eq $partial.diff.pass_rate) 'record: absent leg serialises as nulls'
Assert-True ($null -eq $partial.pass_rate_lift) 'record: absent lift stays null'

# --- append / read / upsert roundtrip ---------------------------------------
$sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('flaky-ledger-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $sandbox | Out-Null
$ledgerPath = Join-Path $sandbox 'nested\ledger.jsonl'
try {
    Assert-Eq 0 (@(Read-FlakyComparisonLedger -Path $ledgerPath)).Count 'read: missing file is empty'

    $first = ConvertTo-FlakyComparisonLedgerRecord -Summary $summary -PassName 'compare' -Bucket 'long'
    $r1 = Add-FlakyComparisonLedgerRecord -Path $ledgerPath -Record $first
    Assert-Eq $false $r1.replaced 'append: first write is not a replacement'
    Assert-Eq 1 $r1.count 'append: one record'
    Assert-True (Test-Path -LiteralPath $ledgerPath) 'append: creates missing directory tree'

    $otherSummary = [ordered]@{
        schema_version = 1; stamp = '20261129-111111'; case_keys = @('medium-001'); modes = @('strong_only')
        diff = [ordered]@{ pass_rate = 1.0; duration_p50_ms = 2000; duration_p95_ms = 2100 }
        structured = [ordered]@{ pass_rate = 1.0; duration_p50_ms = 3000; duration_p95_ms = 3100 }
        pass_rate_lift = 0.0
    }
    Add-FlakyComparisonLedgerRecord -Path $ledgerPath -Record (ConvertTo-FlakyComparisonLedgerRecord -Summary $otherSummary -PassName 'seed') | Out-Null
    $lines = @([System.IO.File]::ReadAllLines($ledgerPath))
    Assert-Eq 2 $lines.Count 'append: two lines'
    # Regression: Read-FlakyComparisonLedger used to return `,$array`, so the caller's
    # @() produced a one-element array holding an array; that array was appended as a
    # single item and re-serialised, nesting one '[' per write ([[[{"stamp":...}]]]).
    Assert-True ($lines[0].StartsWith('{"')) 'regression: line 1 stays a flat object'
    Assert-True ($lines[1].StartsWith('{"')) 'regression: line 2 stays a flat object'
    Assert-True ($lines[0].EndsWith('}')) 'regression: line 1 not array-closed'

    $roundtrip = @(Read-FlakyComparisonLedger -Path $ledgerPath)
    Assert-Eq 2 $roundtrip.Count 'read: two records back'
    Assert-Eq 'long' $roundtrip[0].bucket 'read: first record bucket'
    Assert-Eq 4100 ([int]$roundtrip[0].diff.duration_p50_ms) 'read: nested leg values survive JSON'
    Assert-Eq '20261129-111111' $roundtrip[1].stamp 'read: second record stamp'

    # upsert: same bucket+pass+stamp replaces in-place, keeps total count stable
    $reseen = [ordered]@{
        schema_version = 1; stamp = '20261129-101010'; case_keys = @('long-001'); modes = @('strong_only')
        diff = [ordered]@{ pass_rate = 1.0; duration_p50_ms = 1234; duration_p95_ms = 4321 }
        structured = [ordered]@{ pass_rate = 1.0; duration_p50_ms = 1000; duration_p95_ms = 1100 }
        pass_rate_lift = 0.0
    }
    $r3 = Add-FlakyComparisonLedgerRecord -Path $ledgerPath -Record (ConvertTo-FlakyComparisonLedgerRecord -Summary $reseen -PassName 'compare' -Bucket 'long')
    Assert-Eq $true $r3.replaced 'upsert: same identity replaces'
    Assert-Eq 2 $r3.count 'upsert: count stays 2'
    $after = @(Read-FlakyComparisonLedger -Path $ledgerPath)
    Assert-Eq 1234 ([int]($after | Where-Object { $_.stamp -eq '20261129-101010' }).diff.duration_p50_ms) 'upsert: new value visible'
    Assert-Eq 1 (@($after | Where-Object { $_.stamp -eq '20261129-101010' }).Count) 'upsert: no duplicate line'

    # different pass name on the same stamp is a distinct record, not a replacement
    $r4 = Add-FlakyComparisonLedgerRecord -Path $ledgerPath -Record (ConvertTo-FlakyComparisonLedgerRecord -Summary $reseen -PassName 'seed' -Bucket 'long')
    Assert-Eq $false $r4.replaced 'upsert: pass name separates identity'
    Assert-Eq 3 $r4.count 'upsert: seed adds a third record'

    # --- corrupt input is loud, not silently carried forward -----------------
    $nestedPath = Join-Path $sandbox 'nested-array.jsonl'
    [System.IO.File]::WriteAllText($nestedPath, '[{"stamp":"1","bucket":"short"}]' + "`n", [System.Text.UTF8Encoding]::new($false))
    Assert-Throws { Read-FlakyComparisonLedger -Path $nestedPath } 'read: nested array line rejected'

    $noStampPath = Join-Path $sandbox 'no-stamp.jsonl'
    [System.IO.File]::WriteAllText($noStampPath, '{"bucket":"short"}' + "`n", [System.Text.UTF8Encoding]::new($false))
    Assert-Throws { Read-FlakyComparisonLedger -Path $noStampPath } 'read: record without stamp rejected'

    $badJsonPath = Join-Path $sandbox 'bad.jsonl'
    [System.IO.File]::WriteAllText($badJsonPath, '{not json}' + "`n", [System.Text.UTF8Encoding]::new($false))
    Assert-Throws { Read-FlakyComparisonLedger -Path $badJsonPath } 'read: malformed JSON rejected'

    # --- formatting ---------------------------------------------------------
    $all = @(Read-FlakyComparisonLedger -Path $ledgerPath)
    Assert-Eq 3 $all.Count 'format: three records after seed insert'
    $rows = @(Format-FlakyComparisonLedger -Records $all)
    Assert-Eq 3 $rows.Count 'format: one row per record'
    $longRow = @($rows | Where-Object { $_.stamp -eq '20261129-101010' -and $_.pass -eq 'compare' })[0]
    Assert-Eq '1234ms' $longRow.diff_p50 'format: duration rendered with ms'
    Assert-Eq '1.0000' $longRow.diff_rate 'format: pass rate 4dp'

    $latest = @(Format-FlakyComparisonLedger -Records $all -LatestOnly)
    Assert-Eq 3 $latest.Count 'format: latest keeps one row per bucket+pass'

    $dashRow = @(Format-FlakyComparisonLedger -Records @([pscustomobject]@{
        stamp = 'x'; bucket = 'short'; pass_name = 'compare'; case_keys = @('short-001')
        diff = [pscustomobject]@{ pass_rate = $null; duration_p50_ms = $null; duration_p95_ms = $null }
        structured = [pscustomobject]@{ pass_rate = $null; duration_p50_ms = $null; duration_p95_ms = $null }
        pass_rate_lift = $null; source = 'test'
    }))
    Assert-Eq '-' $dashRow[0].struct_p95 'format: null p95 renders dash'
    Assert-Eq '-' $dashRow[0].diff_rate 'format: null rate renders dash'

    # --- tracked ledger in the repo must stay parseable ---------------------
    $trackedLedger = Join-Path $repoRoot 'docs\evaluation\runs\flaky-comparison-ledger.jsonl'
    if (Test-Path -LiteralPath $trackedLedger) {
        $tracked = @(Read-FlakyComparisonLedger -Path $trackedLedger)
        Assert-True ($tracked.Count -ge 1) 'tracked ledger: at least one backfilled record'
        $required = @('stamp', 'bucket', 'pass_name', 'diff', 'structured', 'source')
        $missing = @()
        foreach ($item in $tracked) {
            foreach ($field in $required) {
                if ($null -eq $item.PSObject.Properties[$field]) { $missing += ("{0}:{1}" -f $item.stamp, $field) }
            }
        }
        Assert-Eq 0 $missing.Count 'tracked ledger: every record has the required fields'
        Assert-Eq 0 (@($tracked | Where-Object { $_.bucket -notin @('short', 'medium', 'long', 'mixed', 'unknown') }).Count) 'tracked ledger: buckets are canonical'
    }
    else {
        Write-Host '[SKIP] tracked ledger not present'
    }
}
finally {
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Test-FlakyComparisonLedger summary: pass=$pass fail=$fail ==="
if ($fail -gt 0) { exit 1 } else { exit 0 }
