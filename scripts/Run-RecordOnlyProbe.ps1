param(
    [string]$RunDir = "",
    [int]$Port = 18098,
    [string]$Worker = "codex-openai",
    [string]$JarPath = "",
    [string]$BaseUrl = "http://127.0.0.1:3688/v1",
    [string]$ApiKey = "",
    [string]$Model = "codex",
    [string]$ReviewModel = "codex",
    [ValidateSet("chat_completions", "responses")]
    [string]$WireApi = "responses",
    [string]$JdkHome = "C:\Program Files\Java\jdk-21.0.9+10",
    [int]$TaskTimeoutSec = 600,
    [int]$HealthTimeoutSec = 120,
    [switch]$KeepHarness
)

# record_only 单任务验收探针。
#
# Why: docs/tiered-degradation-config.md 里 M5 的采样账本只记 token 比值，不记「轮次是否白跑」。
# 2026-12-05 的 M5 批次里 7 个任务有 2 个的完成轮次被误判失败并整轮重跑（自指误报），
# 样本被排除、token 白烧。本脚本把「单任务跑通 + 四个验收点」固化成可复现的一条命令：
#
#   1. 起隔离实例（自己的 DB、端口、record_only 配置），用指定 jar；
#   2. 建 1 个 pin 指定 worker 的短任务（默认 pin codex-openai）；
#   3. 等终态；
#   4. 调 scripts/verify_record_only_probe.py 校验四个验收点：
#      initialize 不超时 / token_usage > 0 / 有 judgment_* / completed 轮未被判 failed。
#
# 默认 prompt 故意让 worker 复述本仓排障记录里的「failed to start codex app-server: Stream Closed」，
# 复现自指误报的触发条件：若修复失效，完成轮次会被判失败并重跑，校验器第 4 项即 FAIL。

$ErrorActionPreference = "Stop"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-Success {
    param([string]$Message)
    Write-Host "[OK]   $Message" -ForegroundColor Green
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
            return Invoke-RestMethod -Uri "http://localhost:$PortNumber/api/v1/health" -TimeoutSec 5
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
        [string]$Title,
        [string]$Intent,
        [string]$Goal,
        [string]$PreferredWorker
    )

    $body = @{
        title      = $Title
        task_type  = "chat"
        source     = "user"
        priority   = "low"
        intent     = $Intent
        goal       = $Goal
        metadata   = @{
            preferred_worker = $PreferredWorker
            write_scope      = "none"
            task_type        = "chat"
            source           = "user"
            intent           = $Intent
            auto_start       = $true
        }
    }
    $json = $body | ConvertTo-Json -Depth 6 -Compress
    $response = Invoke-RestMethod -Method Post -Uri "http://localhost:$PortNumber/api/v1/tasks" `
        -ContentType "application/json; charset=utf-8" -Body $json -TimeoutSec 30
    # harness 的响应统一包在 ApiResponse.ok(data) 里，真实字段在 .data。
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
    $RunDir = Join-Path $repoRoot ".tmp\record-only-probe-$stamp"
}
if (-not [System.IO.Path]::IsPathRooted($RunDir)) {
    $RunDir = Join-Path $repoRoot $RunDir
}
New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
$dbPath = Join-Path $RunDir "harness.db"
$configPath = Join-Path $RunDir "harness-config.yml"
$outLog = Join-Path $RunDir "harness.out.log"
$errLog = Join-Path $RunDir "harness.err.log"

$resolvedApiKey = Resolve-ApiKey -Explicit $ApiKey
if ([string]::IsNullOrWhiteSpace($resolvedApiKey)) {
    Write-Fail "No API key resolved (pass -ApiKey or set OPENAI_API_KEY)."
    exit 2
}

if ([string]::IsNullOrWhiteSpace($JarPath)) {
    $JarPath = Join-Path $repoRoot "target\agent-cloud-harness-0.1.0-SNAPSHOT-shaded.jar"
}
if (-not (Test-Path -LiteralPath $JarPath)) {
    Write-Fail "jar not found: $JarPath (build it with scripts/Build-WithJava21.ps1 -SkipTests)"
    exit 2
}
$JarPath = (Resolve-Path -LiteralPath $JarPath).Path

# 复现自指误报的触发条件：worker 会复述本仓排障记录里的失败字面量。
$prompt = "用不超过 120 字的一段话，说明本仓 agent-cloud-harness 已知问题「failed to start codex app-server: Stream Closed」的根因与修法。"
$goal = "Read the repository docs, summarize the root cause and the fix of that known issue in one short paragraph, then stop."

$config = @"
judgment:
  shadow:
    enabled: true
    profile: record_only
    policy_version: record-only-probe-$(Get-Date -Format 'yyyyMMdd')
    router:
      enabled: true
      provider: heuristic-shadow-v1
      path: "$($RunDir -replace '\\', '/')/logs/judgment/router-shadow.jsonl"
"@
[System.IO.File]::WriteAllText($configPath, $config, [System.Text.UTF8Encoding]::new($false))

Write-Info "run dir : $RunDir"
Write-Info "jar     : $JarPath"
Write-Info "worker  : $Worker (pinned)"
Write-Info "db      : $dbPath"
Write-Host "  OPENAI_BASE_URL=$BaseUrl" -ForegroundColor Gray
Write-Host "  OPENAI_MODEL=$Model / OPENAI_REVIEW_MODEL=$ReviewModel / OPENAI_WIRE_API=$WireApi" -ForegroundColor Gray
Write-Host "  OPENAI_API_KEY=[set]" -ForegroundColor Gray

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
& $runner -JdkHome $JdkHome -Port $Port -Background -AutoStop:$false -JarPath $JarPath `
    -StdOutPath $outLog -StdErrPath $errLog -JavaArgs $javaArgs | Out-Null

$health = Wait-ForHealth -PortNumber $Port -TimeoutSec $HealthTimeoutSec
if (-not $health) {
    Write-Fail "Harness health check did not pass within $HealthTimeoutSec s."
    $owner = Get-PortOwner -PortNumber $Port
    if ($owner) { Stop-Process -Id $owner -Force -ErrorAction SilentlyContinue }
    exit 1
}
$startedPid = Get-PortOwner -PortNumber $Port
Write-Success "harness is up (pid=$startedPid)"

$taskId = New-Task -PortNumber $Port -Title "record-only probe" -Intent $prompt -Goal $goal -PreferredWorker $Worker
Write-Info "task created: $taskId"

$terminal = @("done", "failed", "cancelled", "abandoned")
$deadline = (Get-Date).AddSeconds($TaskTimeoutSec)
$status = "pending"
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 3
    $status = Get-TaskStatus -PortNumber $Port -TaskId $taskId
    if ($terminal -contains $status) { break }
}
Write-Info "task status: $status"

if (-not $KeepHarness) {
    $owner = Get-PortOwner -PortNumber $Port
    if ($owner) {
        Stop-Process -Id $owner -Force -ErrorAction SilentlyContinue
        Write-Success "harness stopped (pid=$owner)"
    }
}

Write-Info "verifying four acceptance points ..."
$verifier = Join-Path $PSScriptRoot "verify_record_only_probe.py"
& python $verifier --db $dbPath --task-id $taskId --log $outLog --worker $Worker
$verifyExit = $LASTEXITCODE

if ($verifyExit -ne 0) {
    Write-Fail "probe verification failed (exit=$verifyExit); see $outLog"
    exit $verifyExit
}
Write-Success "probe passed: initialize ok / token_usage>0 / judgment_* present / completed round not judged failed"
exit 0
