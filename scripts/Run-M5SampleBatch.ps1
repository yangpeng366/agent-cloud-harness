param(
    [string]$RunDir = "",
    [int]$Port = 18099,
    [string]$BaseUrl = "http://127.0.0.1:3688/v1",
    [string]$ApiKey = "",
    [string]$Model = "codex",
    [string]$ReviewModel = "codex",
    [ValidateSet("chat_completions", "responses")]
    [string]$WireApi = "responses",
    [string]$JdkHome = "C:\Program Files\Java\jdk-21.0.9+10",
    [int]$TaskTimeoutSec = 420,
    [int]$PollIntervalSec = 3,
    [int]$HealthTimeoutSec = 120,
    [switch]$SkipStart,
    [switch]$KeepHarness
)

# M5 sample batch runner.
#
# Why: docs/tiered-degradation-config.md records the M5 blocker as "only n=1 real review
# sample, so the median has no statistical meaning". The missing piece was not tooling but a
# repeatable way to run a batch of representative tasks under judgment.shadow.profile=record_only
# with a real review model, then aggregate both M5 calibers.
#
# This script does exactly that:
#   1. start an isolated harness instance (own DB, own port, own config),
#   2. create a fixed task set whose expected answer size grows (worst case -> best case),
#   3. wait until every task reaches a terminal state,
#   4. aggregate with scripts/measure_judgment_token_share.py (read-only).
#
# Notes:
#   - tasks use write_scope=none so the sample run never writes into the checkout,
#   - the review model must be a real model: stub-review returns constant usage and must
#     never be mixed into the median (see the doc, "stub samples are not valid M5 samples"),
#   - the script never prints the API key.

$ErrorActionPreference = "Stop"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-Success {
    param([string]$Message)
    Write-Host "[OK]   $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "[WARN] $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([string]$Message)
    Write-Host "[FAIL] $Message" -ForegroundColor Red
}

function Resolve-RepoRoot {
    param([string]$ScriptRoot)
    return (Resolve-Path -LiteralPath (Join-Path $ScriptRoot "..")).Path
}

function Resolve-ApiKey {
    param([string]$Explicit)

    if (-not [string]::IsNullOrWhiteSpace($Explicit)) {
        return $Explicit
    }
    if (-not [string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)) {
        return $env:OPENAI_API_KEY
    }
    # Local relay credential used by the Codex CLI provider block; never echoed.
    $codexConfig = Join-Path $env:USERPROFILE ".codex\config.toml"
    if (Test-Path -LiteralPath $codexConfig) {
        $match = Select-String -LiteralPath $codexConfig -Pattern 'experimental_bearer_token\s*=\s*"([^"]+)"' |
            Select-Object -First 1
        if ($match) {
            return $match.Matches[0].Groups[1].Value
        }
    }
    return ""
}

function Get-PortOwner {
    param([int]$PortNumber)

    $listeners = Get-NetTCPConnection -State Listen -LocalPort $PortNumber -ErrorAction SilentlyContinue
    if (-not $listeners) {
        return $null
    }
    return ($listeners | Select-Object -First 1).OwningProcess
}

function Wait-ForHealth {
    param([int]$PortNumber, [int]$TimeoutSec)

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $health = Invoke-RestMethod -Uri "http://localhost:$PortNumber/api/v1/health" -TimeoutSec 5
            return $health
        }
        catch {
            Start-Sleep -Seconds 2
        }
    }
    return $null
}

function New-Task {
    param(
        [int]$PortNumber,
        [hashtable]$Spec
    )

    $body = @{
        title      = $Spec.name
        task_type  = "chat"
        source     = "user"
        priority   = "low"
        intent     = $Spec.intent
        goal       = $Spec.goal
        metadata   = @{
            preferred_worker = "codex"
            write_scope      = "none"
            task_type        = "chat"
            source           = "user"
            intent           = $Spec.intent
            auto_start       = $true
        }
    }
    $json = $body | ConvertTo-Json -Depth 6 -Compress
    $response = Invoke-RestMethod -Method Post -Uri "http://localhost:$PortNumber/api/v1/tasks" `
        -ContentType "application/json; charset=utf-8" -Body $json -TimeoutSec 30
    # harness 的响应统一包在 ApiResponse.ok(data) 里，真实字段在 .data；
    # 早先版本只读 .id/.status，结果拿到 null，任务被创建却跟踪不到（status 恒 unknown）。
    $id = $response.data.id
    if (-not $id) { $id = $response.id }
    if (-not $id -and $response.task) { $id = $response.task.id }
    if (-not $id) {
        throw "task creation returned no id (response keys: $($response.PSObject.Properties.Name -join ','))"
    }
    return $id
}

function Get-TaskStatus {
    param([int]$PortNumber, [string]$TaskId)

    try {
        $task = Invoke-RestMethod -Uri "http://localhost:$PortNumber/api/v1/tasks/$TaskId" -TimeoutSec 15
        # 同 New-Task：状态在 .data 里。
        if ($task.data -and $task.data.status) { return $task.data.status }
        if ($task.status) { return $task.status }
        return "unknown"
    }
    catch {
        return "unknown"
    }
}

$repoRoot = Resolve-RepoRoot -ScriptRoot $PSScriptRoot
Set-Location -LiteralPath $repoRoot

if ([string]::IsNullOrWhiteSpace($RunDir)) {
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $RunDir = Join-Path $repoRoot ".tmp\m5-batch-$stamp"
}
if (-not [System.IO.Path]::IsPathRooted($RunDir)) {
    $RunDir = Join-Path $repoRoot $RunDir
}
New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
$dbPath = Join-Path $RunDir "harness.db"
$configPath = Join-Path $RunDir "harness-config.yml"

$resolvedApiKey = Resolve-ApiKey -Explicit $ApiKey
if ([string]::IsNullOrWhiteSpace($resolvedApiKey)) {
    Write-Fail "No API key resolved (pass -ApiKey or set OPENAI_API_KEY)."
    exit 2
}

# Task set: expected answer size grows from one sentence to a code block, so the judgment /
# execution token ratio covers both the worst case (tiny worker output) and the good case.
$taskSpecs = @(
    @{ name = "m5-batch-s1"; intent = "Reply with exactly one sentence: M5 sample alpha."; goal = "Return a short single-sentence answer and stop." },
    @{ name = "m5-batch-s2"; intent = "Reply with exactly three sentences: M5 sample beta."; goal = "Return three short sentences and stop." },
    @{ name = "m5-batch-s3"; intent = "List exactly five concrete ideas for reducing inference cost in an agent system, one short line each."; goal = "Return five one-line ideas and stop." },
    @{ name = "m5-batch-s4"; intent = "In about 120 words, explain what a token bucket rate limiter is and where it is used."; goal = "Return a single paragraph of about 120 words and stop." },
    @{ name = "m5-batch-s5"; intent = "In about 400 words with three section headings, explain how a layered routing policy for LLM calls should be designed."; goal = "Return a structured explanation of about 400 words and stop." },
    @{ name = "m5-batch-s6"; intent = "Write a short Java snippet of about 25 lines implementing a retry helper with exponential backoff, plus two sentences of explanation."; goal = "Return one code block and two sentences of explanation." },
    @{ name = "m5-batch-s7"; intent = "Summarize in five bullet points the trade-offs between a single-model and a multi-model routing setup for cost control."; goal = "Return five bullet points and stop." }
)

$config = @"
judgment:
  shadow:
    enabled: true
    profile: record_only
    policy_version: m5-batch-$(Get-Date -Format 'yyyyMMdd')
    router:
      enabled: true
      provider: heuristic-shadow-v1
      path: "$($RunDir -replace '\\', '/')/logs/judgment/router-shadow.jsonl"
"@
[System.IO.File]::WriteAllText($configPath, $config, [System.Text.UTF8Encoding]::new($false))

Write-Info "run dir: $RunDir"
Write-Info "db     : $dbPath"
Write-Info "config : $configPath"
Write-Host "  OPENAI_BASE_URL=$BaseUrl" -ForegroundColor Gray
Write-Host "  OPENAI_MODEL=$Model / OPENAI_REVIEW_MODEL=$ReviewModel / OPENAI_WIRE_API=$WireApi" -ForegroundColor Gray
Write-Host "  OPENAI_API_KEY=[set]" -ForegroundColor Gray

$startedPid = $null
if (-not $SkipStart) {
    $existing = Get-PortOwner -PortNumber $Port
    if ($existing) {
        Write-Fail "Port $Port already in use by PID $existing. Stop it or pass another -Port."
        exit 2
    }

    $env:OPENAI_API_KEY = $resolvedApiKey
    $env:OPENAI_BASE_URL = $BaseUrl
    $env:OPENAI_MODEL = $Model
    $env:OPENAI_REVIEW_MODEL = $ReviewModel
    $env:OPENAI_WIRE_API = $WireApi

    $runner = Join-Path $PSScriptRoot "Run-HarnessWithJava21.ps1"
    $javaArgs = @("-Ddb.path=$dbPath", "-Dagentcloud.config.path=$configPath")
    & $runner -JdkHome $JdkHome -Port $Port -Background -AutoStop:$false `
        -StdOutPath (Join-Path $RunDir "harness.out.log") `
        -StdErrPath (Join-Path $RunDir "harness.err.log") `
        -JavaArgs $javaArgs | Out-Null
}

$health = Wait-ForHealth -PortNumber $Port -TimeoutSec $HealthTimeoutSec
if (-not $health) {
    Write-Fail "Harness health check did not pass within $HealthTimeoutSec s."
    if (-not $SkipStart -and -not $KeepHarness) {
        $owner = Get-PortOwner -PortNumber $Port
        if ($owner) { Stop-Process -Id $owner -Force -ErrorAction SilentlyContinue }
    }
    exit 1
}
$startedPid = Get-PortOwner -PortNumber $Port
Write-Success "harness is up (pid=$startedPid, llm.available=$($health.llm.available))"

$created = @()
foreach ($spec in $taskSpecs) {
    $taskId = New-Task -PortNumber $Port -Spec $spec
    Write-Info "created $($spec.name) -> $taskId"
    $created += [pscustomobject]@{ Name = $spec.name; Id = $taskId; Status = "pending" }
}

$terminal = @("done", "failed", "cancelled", "abandoned")
$deadline = (Get-Date).AddSeconds($TaskTimeoutSec)
$pending = $created
while ((Get-Date) -lt $deadline -and ($pending | Where-Object { $terminal -notcontains $_.Status })) {
    Start-Sleep -Seconds $PollIntervalSec
    foreach ($row in $pending) {
        if ($terminal -contains $row.Status) { continue }
        $row.Status = Get-TaskStatus -PortNumber $Port -TaskId $row.Id
    }
    $open = @($pending | Where-Object { $terminal -notcontains $_.Status }).Count
    Write-Host ("  pending: {0}  [{1}]" -f $open, (($pending | ForEach-Object { "$($_.Name)=$($_.Status)" }) -join ", ")) -ForegroundColor DarkGray
}

Write-Info "task status summary:"
foreach ($row in $created) {
    Write-Host ("  {0,-14} {1,-10} {2}" -f $row.Name, $row.Status, $row.Id) -ForegroundColor Gray
}

$timedOut = @($created | Where-Object { $terminal -notcontains $_.Status })
if ($timedOut.Count -gt 0) {
    Write-Warn "$($timedOut.Count) task(s) did not reach a terminal state within $TaskTimeoutSec s."
}

Write-Info "aggregating M5 calibers (read-only) ..."
$aggregator = Join-Path $PSScriptRoot "measure_judgment_token_share.py"
# 账本：git 跟踪、append-only，跨轮次累积 M5 样本（真实样本不足时唯一能救 median 的办法）。
$ledger = Join-Path $repoRoot "docs\m5-sample-ledger.jsonl"
$batchName = Split-Path -Leaf $RunDir
# sample_kind 由调用方声明：stub review model 的 usage 是常数，不得混入中位数。
$sampleKind = if ($ReviewModel -match "stub") { "stub" } else { "real" }
if ($sampleKind -eq "stub") {
    Write-Warn "review model looks like a stub; samples are labelled kind=stub and must not enter the median."
}
& python $aggregator --db-dir $RunDir --markdown --ledger $ledger --sample-kind $sampleKind --batch $batchName
$aggExit = $LASTEXITCODE

if (-not $KeepHarness -and -not $SkipStart) {
    $owner = Get-PortOwner -PortNumber $Port
    if ($owner) {
        Stop-Process -Id $owner -Force -ErrorAction SilentlyContinue
        Write-Success "harness stopped (pid=$owner)"
    }
}

if ($aggExit -ne 0) {
    Write-Fail "aggregation failed with exit code $aggExit"
    exit $aggExit
}
Write-Success "M5 batch finished; db: $dbPath"
exit 0
