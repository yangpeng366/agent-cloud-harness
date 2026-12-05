# Show-FlakyComparisonLedger.ps1
#
# Read-only view over the durable FEAT-05 flaky comparison ledger
# (docs/evaluation/runs/flaky-comparison-ledger.jsonl).
#
# The raw per-run reports live in .tmp/flaky-comparison/ and are pruned after 7 days;
# the ledger keeps the aggregated pass_rate / p50 / p95 per leg so the numbers stay
# answerable without re-running the matrix.
#
# Usage:
#   pwsh -File scripts/Show-FlakyComparisonLedger.ps1
#   pwsh -File scripts/Show-FlakyComparisonLedger.ps1 -Bucket long
#   pwsh -File scripts/Show-FlakyComparisonLedger.ps1 -Latest
#   pwsh -File scripts/Show-FlakyComparisonLedger.ps1 -Json
#
# Exit codes: 0 = ledger read (even if empty), 1 = ledger unreadable/corrupt.

[CmdletBinding()]
param(
    [string]$LedgerPath = '',
    [ValidateSet('', 'short', 'medium', 'long', 'mixed', 'unknown')]
    [string]$Bucket = '',
    [switch]$Latest,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib\FlakyComparisonArgs.ps1')
. (Join-Path $PSScriptRoot 'lib\FlakyComparisonLedger.ps1')

if ([string]::IsNullOrWhiteSpace($LedgerPath)) {
    $LedgerPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\evaluation\runs\flaky-comparison-ledger.jsonl'
}
elseif (-not [System.IO.Path]::IsPathRooted($LedgerPath)) {
    $LedgerPath = Join-Path (Split-Path -Parent $PSScriptRoot) $LedgerPath
}

$records = @(Read-FlakyComparisonLedger -Path $LedgerPath)
if (-not [string]::IsNullOrWhiteSpace($Bucket)) {
    $records = @($records | Where-Object { $_.bucket -eq $Bucket })
}

if ($Json) {
    $records | ConvertTo-Json -Depth 8
    exit 0
}

Write-Host "ledger: $LedgerPath"
Write-Host "records: $($records.Count)"
if ($records.Count -eq 0) { exit 0 }

Write-Host ''
$rows = @(Format-FlakyComparisonLedger -Records $records -LatestOnly:$Latest)
$rows | Format-Table -AutoSize

$latestPerBucket = @($records |
    Group-Object { '{0}|{1}' -f $_.bucket, $_.pass_name } |
    ForEach-Object { $_.Group | Sort-Object stamp | Select-Object -Last 1 })
Write-Host 'latest per bucket/pass:'
foreach ($item in @($latestPerBucket | Sort-Object bucket, pass_name)) {
    Write-Host ('  {0,-6} {1,-8} stamp={2} diff_pass_rate={3} structured_pass_rate={4} lift={5}' -f `
        $item.bucket, $item.pass_name, $item.stamp, $item.diff.pass_rate, $item.structured.pass_rate, $item.pass_rate_lift)
}
exit 0
