# judgment.shadow 配置说明（B 向：运行时分级降级降本）

> 状态：M1 旁路观察（record_only）已在 Main 接通；enforce 未实现。
> 相关代码：`HarnessConfigLoader` / `JudgmentShadowConfig` / `RouterShadowHookFactory` / `Main.wireRouterShadowHook`。

## 用途

把 Router 判断作为**旁路观察**接入执行链：每轮 worker execution 追加一条 DecisionEvent（JSONL）用于后续
M4 Calibration 与 M1 降本度量，但**不改变** WorkerRouter 的 worker 选择，也不改变 WorkerExecutor 的执行路径。
默认关闭，关闭时整套 shadow 通道不装配（`routerShadowHook == null`）。

## 关键配置项（`harness-config.yml` 根级 `judgment.shadow`）

| 配置项 | 默认值 | 说明 |
|---|---|---|
| `enabled` | `false` | 总开关；false 时不装配任何 shadow 组件 |
| `profile` | `record_only` | `record_only` 只写账；`enforce` 未实现落点，按 record_only 运行并打 WARN |
| `policy_version` | `default` | 透传到 DecisionEvent 的策略版本标记 |
| `router.enabled` | `true` | Router 分项开关；与 `enabled` 是 AND 关系 |
| `router.provider` | `heuristic-shadow-v1` | 未知值回退 heuristic 并告警，不阻断启动 |
| `router.path` | `logs/judgment/router-shadow.jsonl` | DecisionEvent JSONL 追加路径（相对启动目录，父目录自动创建） |
| `tool_gate.*` / `verifier.*` | 各 `enabled=false` | M2/M3 占位，当前不装配 |
| `stats.*` | `enabled=false` | M4 回放 CLI 命令模板，当前不调度 |

## 生效环境

- 本地/单机：在启动目录的 `harness-config.yml` 加 `judgment.shadow.enabled: true` 即生效。
- 已上线环境：`harness-config.yml` 未写 `judgment.shadow` → 关闭态，行为与旧版本完全一致。
- 生效证据（冒烟）：`RouterShadowWiringSmokeTest` 断言注入前后 `execution_id`（含 workerId）、
  `executionStatus()`、`summary()` 不变，且 JSONL 每轮 1 行、`shadowMode=record_only`。

## 回滚方式

1. 把 `judgment.shadow.enabled` 置回 `false`（或删掉整段）后重启；
2. 无需回滚数据：`router.path` 指向的 JSONL 为 append-only 旁路账本，删除不影响主链路；
3. 紧急情况下退出码不变：hook 在 provider 异常时降级为 `balanced` + `degraded=true`，不抛异常。

## 实跑验证（2026-11-20，record_only 真链路）

启动方式（隔离 DB + 端口 + 独立配置，不碰仓库内 `harness-config.yml`）：

```powershell
java -Ddb.path=.tmp\shadow-record-only-run\harness.db -Dserver.port=18099 -jar target\agent-cloud-harness-0.1.0-SNAPSHOT-shaded.jar
# 配置：.tmp\shadow-record-only-run\harness-config.yml（仓库配置 + judgment.shadow record_only，policy_version=patrol-20261120-v1）
# 任务：POST /api/v1/tasks（chat / low / write_scope=none）
```

结果：

| 观测点 | 实测 |
|---|---|
| JSONL 落账 | 每轮 execution 追加 1 行，`kind=router`、`shadowMode=record_only` |
| workerId 不变 | `execution_id=task_9114afcb6bf644ae:codex-main:1795134422730`，与 WorkerRouter「selected by model tier preference (strong)」选择一致 |
| 路由不被改写 | live_flow 只在 envelope 追加 `routing_decision_id / routing_tier / routing_provider / routing_scores / routing_degraded`，`worker_id`、dispatch 结果不变 |
| CLI 回放 | `DecisionEventStatsCli --pretty --reasons` 输出 `totalEvents=1 / actionsByKind{router:fast:1} / degradedCount=0 / skippedLines=0` |

### 本轮修掉的缺陷：policy_version 未落账

修复前实跑：配置 `policy_version=patrol-20261120-v1`，日志也打印该值，但 JSONL 里 `policyVersion="shadow-default"`——
`RouterShadowService` 把 `decision.thresholdSetId()` 同时写进了 `policyVersion` 与 `thresholdSetId`，配置值被丢弃。
M4 Calibration 需要按策略版本分组，这条不修就只能看到默认版本。

修复点：`RouterShadowService` 增加 policyVersion 维度（空值回落 `shadow-default`）→ `RouterShadowHookFactory.createIfEnabled(..., policyVersion)` →
`Main.wireRouterShadowHook` 透传 `JudgmentShadowConfig.policyVersion()`。修复后重跑，`policyVersion=patrol-20261120-v1` 落账。

### 已修缺陷①：`failed to start codex app-server: Stream Closed`（2026-11-22）

**根因**：`CodexAppServerWorkerExecutor.executeOneRound` 在 `builder.start()` 之后立即
`process.getOutputStream().close()`（注释写的是「prompt 走 CLI 参数，不需要 stdin」，但那是 exec 模式的说法）。
app-server stdio 模式下 stdin 就是 JSON-RPC 通道，`runSession()` 随后要在这个已被关闭的流上写 `initialize`，
第一次写入即抛 `IOException: Stream closed`，因此每次都在 6ms 内失败、`events.jsonl` 只有一行 `harness_send`。

**修复**：删掉这行提前关闭，stdin 交给 `runSession()` 的 try-with-resources 持有，会话结束时随 Writer 关闭（发 EOF，app-server 正常退出）。
`exec_json` 路径本来就是 `redirectInput(NUL)`，不受影响。

**实跑复验**（`.tmp/shadow-record-only-run`，port 18099，record_only 注入）：

| 观测点 | 修复前 | 修复后 |
|---|---|---|
| `provider_error` | `failed to start codex app-server: Stream Closed` | 空 |
| `provider_turn_status` / `exit_code` | 无 / 无 | `completed` / `0` |
| `duration_ms` | 6 | 37018 |
| `events.jsonl` | 258 B（只有 initialize 发送行） | 208 KB（完整 thread/turn 事件流） |
| `last_message.md` | 0 B | 12951 B 真实模型输出 |
| `provider_session_id` | 无 | `01a20030-…`（thread 建立成功） |

### token 账：`provider_token_usage`（2026-11-22 新增）

codex app-server 在每轮里推送 `thread/tokenUsage/updated`（累计 usage 快照）。`JsonRpcSession.handleNotification`
现在解析 `params.tokenUsage.total`，随运行元数据落 `metadata.json`：

- `provider_token_usage.total_tokens / input_tokens / cached_input_tokens / output_tokens / reasoning_output_tokens`
- `provider_total_tokens`（扁平字段，便于直接取数）

数据来源只取 app-server 自报的累计快照（最后一次覆盖），不做本地估算，因此可直接用于 M1 单位有效成本与 M5 判定开销占比的分子。
回归测试：`CodexAppServerWorkerExecutorTest#appServerRecordsTokenUsageLedgerFromUsageNotification`（fake app-server 按
`ThreadTokenUsageUpdatedNotification` 形状回放，断言 1234/1000/200/234/34 全套字段与 `protocol_trace` 含该方法）。

### 已修缺陷②：review 通道 503 `All upstream channels are currently unavailable`（2026-11-27）

**根因**：不是模型缺渠道。同一条 `POST /v1/responses`（相同 model/instructions/input）在 JDK `HttpClient` 默认
`HTTP_2` 下稳定 503，显式 `HTTP_1_1` 即 200。本机 CCX 网关是明文 h2c 场景，JDK 的 HTTP/2 升级请求在网关侧
路由不到上游，被回 `service_unavailable`；`PromptBasedJudgmentService` 吞掉空响应后回退
（`action=continue` / `status=partially_done`），于是判定 token 账看起来「永远缺」。

判据（`.tmp/m5-record-only-run/JdkResponsesProbe.java`，同一 token、同一 body、只改协议版本）：

```
HTTP_2   -> 503 {"error":{"message":"All upstream channels are currently unavailable"}}
HTTP_1_1 -> 200 {"id":"resp_...","model":"deepseek-v4.1-flash", ...}
```

对照排除项：`chat_completions` 本身在 ccx 上是 503 `No Chat upstream configured`（无 chat 上游），所以
wire 只能是 `responses`；请求体大小（2KB/8KB/20KB）、worker 轮次并发占用、model 选择均复现不出 503。

**修复**：`OpenAiCompatibleClient` 固定 `HttpClient.Version.HTTP_1_1`（`DEFAULT_HTTP_VERSION`），
可用 `OPENAI_HTTP_VERSION=2` 显式切回；回归测试 `OpenAiCompatibleClientTest#defaultsToHttp11ForCleartextGateways`。

### M5 首次实测（2026-11-27，record_only 真链路 + 真实 review token）

启动口径：Java 21 + 重建 shaded jar；工作目录 `.tmp/m5-record-only-run`；`judgment.shadow.profile=record_only`、
`policy_version=m5-20261127`；`OPENAI_WIRE_API=responses`、`OPENAI_MODEL=codex`、`OPENAI_REVIEW_MODEL=codex`
（ccx 实际落到 `deepseek-v4.1-flash` 上游）。任务：chat / low / `write_scope=none` / `preferred_worker=codex`。

| 观测点 | 实测 |
|---|---|
| worker 轮次 | `provider_turn_status=completed`、`exit_code=0`、`duration_ms=7674`，真实输出落 `last_message.md` |
| worker token（app-server 自报） | `total=31091`，`input=338`、`cached_input=30720`、`output=33`（含 `reasoning=25`） |
| 判定 token（`judgment_*` 落决策 metadata） | execution `835 in / 196 out`；completion `826 in / 222 out`，合计 **2079** |
| review 调用 503 | **0**（修复前同场景每轮 4 次） |
| M5（总 token 口径，judgment/(judgment+worker)） | **6.27%**（2079 / 33170）≤ 10% 门限 |
| M5（非缓存口径，剔除 `cached_input`） | **84.9%**（2079 / 2450）——单句任务上判定开销压倒执行开销 |

两条口径差别必须一起报：worker 侧的 30720 cached token 是按缓存价计费的，而判定侧的 system prompt 每轮都在变、
几乎不吃缓存。因此 M5「≤ 节省额 10%」只能在**同口径**下判：小任务用非缓存口径会直接否掉整个分级方案，
真实判定应取代表性任务的加权口径，并在 Bitable 里登记口径，禁止混算。

### M5 样本账与聚合工具（2026-11-28）

聚合工具：`scripts/measure_judgment_token_share.py`（只读，不写库）。按 task 配对「判定 token」与「执行侧 provider 自报 token」，
输出逐任务明细 + 中位数 / P25 / P75。

```
python scripts/measure_judgment_token_share.py --db-dir .tmp/m5-record-only-run --markdown
```

截至 2026-11-28，`.tmp/m5-record-only-run` 下 5 个库共 7 个任务，**只有 1 个是可用于 M5 结论的有效样本**：

| 样本 | 来源 | 判定 token | 算不算有效 M5 样本 | 理由 |
|---|---|---|---|---|
| M5 judgment token share probe / probe 2 | `harness.db` | 无 | 否 | review 通道 503（HTTP_2 明文 h2c 升级被网关路由不到），usage 取不到，`judgment_*` 字段压根没落 |
| M5 review-model isolation probe / contention probe | `harness2.db` | 无 | 否 | 同上，review 503 |
| M5 stub-ledger probe | `harness3.db` | 2580 | **否** | `reviewModel=stub-review`，stub 恒返回 `usage.input=1234 / output=56`，与真实 prompt 大小无关，只能验「账本管线通了」，数字是合成的 |
| M5 real review probe | `harness4.db` | 2079 | **是** | 真实 review（`reviewModel=codex`），HTTP_1_1 修复后 200；6.27% / 84.86% |
| probe minimal（退化输入：仅标题、无 goal） | `harness5.db` | 见下 | 是 | 真实 review；退化输入探的是 M5 比值的**最坏情况**（worker 产出最小 → 判定占比最高） |

结论：**「样本不足」的根因不是记账口径缺失，而是 503 修复前的样本没有 token**；503 修好后每次判定都落了 `judgment_*`。
要凑够代表性样本，必须用**真实 review model** 跑；stub 样本不可汇入中位数（stub 的 usage 是常数）。

工具自身修掉的三个缺陷（已实测，均不改变既有样本数值，因历史样本 `judgment_cached_tokens` 皆为 0）：

- `--db` 重复传时 argparse 的 store 语义只保留最后一个，**静默丢库**（样本量本就是结论前提）。改为 `action="extend"` 累加。
- 判定侧合计原本按 `input + output + cached` 累加，但 provider 的 `input_tokens` 已内含 `cached_tokens`，叠加即重复计数；
  改为 `input + output`，与 `ExperimentRunService#judgmentTokenShare` 同口径（cached 仅作信息项回报）。
- 本机 Python 的 stdout 默认 gbk 而控制台代码页为 65001，中文 notes 输出成乱码；统一按 UTF-8 输出。

### 复现环境注意（本机已踩，非代码缺陷）

- `D:\repository` 与 `C:\Users\47037\.m2` 都是指向已不存在目标的**悬空 Junction**，`mvn` 直接报
  `Could not create local repository`；做法：临时 settings 指到真实目录 `D:/_m2repo`
  （`mvn -s .tmp/maven-settings.xml ...`），不要改全局 `conf/settings.xml`。
- PATH 上的 `java`（`javapath`）在本机崩溃（`-1073741819`）；构建/运行统一用
  `C:\Program Files\Java\jdk-21.0.9+10\bin\java.exe`。

### 未完成项（blocker）

- M5 有效样本仍只有 1 个（`harness4.db`，判定 2079 vs 执行 31091）。2026-11-29 用聚合脚本重跑
  `.tmp/m5-record-only-run` 全部 5 个库：8 个任务里只有 2 个能配对（`harness3.db` stub + `harness4.db` 真实 review），
  `total` 口径 median 6.96%（P25 6.61% / P75 7.31%）、`non-cached` 口径 median 85.54%。
  **去掉 stub 后真实样本仍是 n=1**，中位数没有统计意义，不得据此下"判定开销 ≤ 节省额 10%"的结论。
  聚合工具已就位（见上节），缺的是**用真实 review model 跑的一批代表性任务**：
  `judgment.shadow.profile=record_only` + 真实 review model，每跑完一个任务用 `--db-dir .tmp/m5-record-only-run --markdown` 汇一次。
  **stub 样本不得汇入中位数**（usage 是常数）。
- `harness5.db` 的 6 条决策都**没有** `judgment_*` 字段，原因不是记账缺失，而是这些轮次压根没走 LLM 判定：
  两个任务都至少有一轮 worker 失败（`run.failed`），`continueNode` 走的是 `recoveryDirective` 规则分支
  （same-worker retry / handoff），按设计只有实测 usage 才写 `judgment_*`，不写 0 冒充消耗。
  → 「record_only 要产出真实 LLM 输出并落判定 token」的前提是**worker 轮次先跑通**。
- `ExperimentRunService` 的 `judgment_token_share` 只在实验跑链路聚合；record_only 旁路账目前只有决策 metadata 一份，
  尚未有判定开销的定期聚合产物（CLI 侧仍是 `DecisionEventStatsCli` 的计数口径，不含 token）。


### worker 超时判定为 "timeout" 但输出全丢：CompletableFuture.cancel(true) 不中断线程（2026-11-28 实测）

**症状**：`harness5.db` 的 `probe minimal`（退化输入，仅标题无 goal）第一轮被判 `worker codex failed: timeout`，
而该轮 run 目录 `events.jsonl` 为 **0 字节**，`last_message.md` / `metadata.json` 完全缺失——超时后没有任何可复盘的现场。

**根因（两层）**：

1. 直接原因：退化输入（无 goal，`next_step_not_yet_clear`）让 worker 转入开放式摸仓，单轮跑了 11 分钟以上，
   超过 strong tier 的 600s 上限。codex 侧证据：`sessions/2026/11/28/rollout-2026-11-28T20-36-42-01a22228-*.jsonl`
   写到最后一条时间戳 `12:48:04.957Z`（= 20:48:04 本地），比 harness 判超时（20:46:39）还晚 85 秒；
   其 reasoning 里已自述 "My round hit a hard 10-minute worker budget (600.025s) and was marked failed"。
2. 真正的缺陷：`ControlNodeGraph#executeOneRoundWithTimeout` 用 `CompletableFuture.supplyAsync` 起 worker，
   超时后调 `future.cancel(true)`——但 **CompletableFuture 的 mayInterruptIfRunning 无效，cancel 不会中断正在执行的线程**。
   线程 dump 实测（`jstack <harness pid>`）：
   `ForkJoinPool.commonPool-worker-1` elapsed=858s 仍停在
   `CodexAppServerWorkerExecutor$JsonRpcSession.nextEnvelope(...:1385)` → `Thread.sleep(10)`。
   连带三害：(a) commonPool 线程被永久占用；(b) executor 的 `finally { process.destroyForcibly(); }` 永不执行，
   codex app-server 子进程变成孤儿（`codex.exe app-server --listen stdio://` 仍存活）；
   (c) `events` 缓冲区永不 flush，整轮输出丢失。

**修法**（已改，见 `ControlNodeGraph.java`）：改用 `ExecutorService.submit` 返回的 `Future`，其 `cancel(true)` 会真正
`Thread.interrupt` 工作线程，于是 executor 的 `InterruptedException` 分支得以走到 `finally`，进程被回收、run files 被 flush。

**验证**：主源码改动已随 `mvn -o -s .tmp\m2-settings2.xml -q -DskipTests package` 整体编译通过（含 shaded jar 重建）；
线程级回归（超时后线程确实退出、app-server 子进程确实被杀）**尚未补单测，待补**。

**对 M5 的含义**：退化输入的代价不只是"worker 产出最小"，它还会把 worker 拖成长时开放式探索，
从而放大触发 600s 超时的概率；而超时判定本身又会吞掉产出，令该样本不可用。

### codex app-server 通道 `-m` / `-p` 不被识别 → 90s「initialize: timed out waiting for response」（2026-11-29 实证）

**症状**：`harness5.db` 的 `codex-openai` 两轮（`arun_6904d99676984440`、`arun_a227debaa695495f`）都在 90s 后失败，
`summary` 恒为 `initialize: timed out waiting for response`，`token_usage=0`，没有任何 LLM 输出。

**根因**：不是 stdio 通道问题（11-22 的提前关 stdin 已修），而是**启动参数形态**。
该轮 provider 事件日志（`.tmp/m5-record-only-run/.tmp/provider-runs/codex/task_29ae4e1b23134838/run-1795870480474-codex-openai/events.jsonl`）只有 4 行：

```
{"direction":"harness_send","line":"{\"method\":\"initialize\",...}"}
{"direction":"provider_recv","line":"error: unexpected argument '-m' found"}
{"direction":"provider_recv","line":"Usage: codex app-server [OPTIONS] [COMMAND]"}
{"direction":"provider_recv","line":"For more information, try '--help'."}
```

`codex-openai` 这个 lane 带 `provider_model_provider=OpenAI` + `provider_model=gpt-5.4`，
`buildPlan` 把 profile 直接拼成 `app-server --listen stdio:// -c model_provider=OpenAI -m gpt-5.4`；
而 codex-cli 0.169.0 的 `app-server` 子命令**只接受 `-c key=value`**，没有 `-m`、`-p`、`--profile`。
进程因参数错误秒退，harness 还在一行行等 initialize 响应，于是表现为"初始化超时"，且被归类成
`provider_runtime_transient`（可重试）——重试多少次都是同样的参数错误。

**修法**（`CodexAppServerWorkerExecutor`）：新增 `appendAppServerProfileArgs`，app-server 通道把 profile 翻译成配置覆盖：
`model_provider=<v>`、`model="<v>"`、`profile="<v>"`，`configOverrides` 仍按 `-c k=v` 下发；
`codex exec` 通道（`exec` 支持 `-m/-p`）继续走原 `appendProfileArgs`，互不影响。

**顺带修掉的漏账**：`WorkerExecutionResult.tokenUsage` 之前恒传 `0`，而 `AgentRunService` 用它写
`agent_runs.metadata.token_usage`，导致真实轮次（`arun_7be8c3ea61f74683`，实际 954669 in / 124768 out）
在投影层显示 `token_usage: 0`，只有 `worker_metadata.provider_token_usage` 有真值。
现在改为从 `provider_total_tokens` 取真值（`tokenUsageTotal`）。

**验证（真实 CLI，非 mock）**：

```
# 旧形态：与失败轮次 events.jsonl 完全一致
codex app-server --listen stdio:// -c model_provider=OpenAI -m gpt-5.4 < init.json
→ error: unexpected argument '-m' found        (120 字节，退出码 1)

# 新形态：同一份 initialize 请求能得到响应
codex app-server --listen stdio:// -c model_provider=OpenAI -c model=gpt-5.4 < init.json
→ {"id":1,"result":{"userAgent":"probe/0.169.0 (Windows 10.0.26340; x86_64)","codexHome":"C:\\Users\\47037\\.codex",...}}
```

单元测试：`CodexAppServerWorkerExecutorTest` 25/25 通过（新增 `appServerPlanTranslatesProfileIntoConfigOverridesNotUnsupportedFlags`，
改写 `codexBuildPlanIncludesWorkerProfileArgsAndMetadata` 断言 `-m` 不出现、`model="gpt-5.4"` 出现，
并在 token ledger 用例中断言 `result.tokenUsage()==1234`）。

**尚未闭环**：端到端 record_only 任务重跑（重建 jar + 真实 review model + 落 `judgment_*`）本轮未做；
另外 `harness5.db` 里"round 已完成却按失败走 recovery handoff"的现象（12:54:29 轮次 completed，12:54:39 却判
`Worker round failed with transient runtime/provider error`）仍是未解释项，下一轮要用 run metadata + merge 逻辑定位。

### M5 批量采样（2026-12-05）：真实样本 n=1 → n=5，median 7.72%（门限 10%）

上一节的 blocker 是「M5 有效样本只有 n=1，中位数没有统计意义」。本轮补齐采样能力并实跑：
新增 `scripts/Run-M5SampleBatch.ps1`（起隔离实例 → 建一批产出体量递增的任务 → 等终态 → 汇两口径 → 落账本）；
聚合脚本新增 `--ledger / --sample-kind / --batch / --ledger-summary`，样本按 kind 分组，
stub 样本的 usage 是常数，**永不混入中位数**（`--sample-kind` 由调用方声明，脚本对 `stub` review model 强制打标）。

采样口径：`record_only`（`policy_version=m5-batch-20261205`）+ **真实 review model**（`OPENAI_REVIEW_MODEL=codex`，ccx 中转），
worker = codex（app-server 通道），任务 `write_scope=none` / `task_type=chat` / `priority=low`，
产出体量从「一句话」递增到「25 行代码 + 两句解释」。

| 任务 | 判定 token(in/out) | 执行 token(in/cached/out) | share(total) | share(non-cached) | 备注 |
|---|---|---|---|---|---|
| m5-batch-s1 | 1650/319 | 24344/0/20 | 7.48% | 7.48% | 一句话 |
| m5-batch-s2 | 1938/704 | 24343/0/254 | 9.70% | 9.70% | 三句话 |
| m5-batch-s3 | 0/0 | 393607/0/47266 | n/a | n/a | **被排除**：完成轮次被误判失败，白跑一轮 |
| m5-batch-s4 | 3760/1918 | 73143/0/8563 | 6.50% | 6.50% | 约 120 词 |
| m5-batch-s5 | 42842/2999 | 244924/0/26143 | 14.46% | 14.46% | 约 400 词三节 |
| m5-batch-s6 | 17073/5395 | 244689/0/23921 | 7.72% | 7.72% | 25 行代码 |
| m5-batch-s7 | 0/0 | 541846/0/55027 | n/a | n/a | **被排除**：同上 |

```
total 口径      : n=5 median=7.72%  P25=7.48%  P75=9.70%  min=6.50%  max=14.46%
non-cached 口径 : n=5 median=7.72%  P25=7.48%  P75=9.70%  min=6.50%  max=14.46%
```

本批两口径**完全相同**——执行侧 `cached_input_tokens=0`，两口径分母一致。
（11-27 那条 6.27% / 84.86% 的巨大落差来自旧 lane 的 30720 cached input，不是判定开销本身；见下条口径修正。）

三条可下结论的判断：

1. **中位数成立、最坏情况不成立**：median 7.72% ≤ 10% 门限，但 P75=9.70% 已贴门限、max=14.46% 越门限。
   只能写「中位数口径成立」，不能写「M5 ≤ 10% 已验证」。
2. **占比随产出体量上升，M5 不是尺度无关量**：判定 prompt 携带 worker 产出（mounted context），产出越大判定越贵。
   s1（worker 输出 20 token）判定 1969 → 7.48%；s5（worker 输出 26143 token）判定 45841 → 14.46%。
   即产出超过某体量后，判定开销本身就压过 10%——分级降级方案必须给**产出体量**设上限，而不只是给「是否判定」设开关。
3. **被排除的 2 个样本不是「没记账」，是「轮次白跑」**：两轮 `execution_status=completed` / `provider_turn_status=completed` /
   `exit_code=0` / `run.completed`，却被判 `worker_runtime_transient` 并**重跑了一整轮**
   （125.6s / 440873 token 与 194.6s / 596873 token）；重跑走规则分支（recoveryDirective），按设计不写 `judgment_*`，
   于是样本被排除。也就是说 7 个任务里有 2 个（29%）的 token 是纯浪费。

**根因（本轮定位到源码级，实证）**：`ControlNodeGraph.successfulCurrentRound` 用
`looksLikeTransientWorkerRuntimeFailure(currentOutput)` 判定失败，而 `currentOutput` 是 **worker 的自由文本输出**；
该谓词匹配 `failed to start` / `session expired` / `thread not found` / `provider unavailable` 等字面量。
本批两个被排除任务的输出里恰好出现 `failed to start`——实证：worker 是编码 agent，读了本仓 `MEMORY.md` 与 docs，
引用了本仓自己的排障记录 "failed to start codex app-server: Stream Closed"，
于是 **worker 引用了检测器自己要找的字符串**，完成的轮次被判失败并触发同 worker 重跑（自指误报）。
逐条核对：7 个任务的 `last_message.md` 中只有 s3/s7 命中 `failed to start`，其余 5 个零命中，与被排除集合完全一致。
这也解释了 11-28 记录的「round 已完成却按失败走 recovery handoff」未解释项——它不是偶发，是自指误报。

**修法方向（下一轮）**：失败判定只读 provider 侧字段（`provider_error` / `execution_outcome` / `exit_code`），不扫模型自由文本；
至少在 `execution_status=completed 且 exit_code=0` 时，不得因输出文本命中字面量而触发重跑。

**样本账本**：`docs/m5-sample-ledger.jsonl`（append-only，一行一个配对样本，带 `batch` / `sample_kind`）。
`python scripts/measure_judgment_token_share.py --ledger-summary docs/m5-sample-ledger.jsonl` 按 kind 汇总跨轮次中位数。

**复现**：

```
pwsh -NoProfile -File scripts\Run-M5SampleBatch.ps1 -Port 18099
```

### 已修缺陷③：完成轮次被自指误报判失败，整轮重跑白烧 token（2026-12-05）

上一节那个「修法方向」本轮已落地。**缺陷**：失败判定扫描 worker 的自由文本输出，worker 引用了
本仓排障记录里的失败字面量时，完成的轮次被判 transient 失败并整轮重跑。

**根因（源码级，四处联动）**：

1. `ControlNodeGraph.successfulCurrentRound`（修复前 L4349）用 `looksLikeTransientWorkerRuntimeFailure(currentOutput)`
   判定失败，而 `currentOutput` 是 **worker 的自由文本**；该谓词匹配 `failed to start` / `thread not found` /
   `session expired` / `provider unavailable` 等字面量。
2. `plannerOutputRecoveryReason`（L1764）继承该判定，并因输出超长返回 `oversized_runtime_failure_output`，
   于是 `maybePlanFailureRecovery`（L3662）的「三种情况都为假则不恢复」守卫不成立，恢复流程被触发。
3. `resolveRecoveryFailureText`（L3906）把 `provider_turn_status` 当失败摘要来源。成功轮的 `provider_turn_status`
   是 `completed`，于是拼出无意义摘要 `worker codex failed: completed`。
4. `classifyFailureClass`（L3933）的 `looksLikeEmptyOutputFailure` 只看 `latest_worker_metadata` 白名单内的
   `output_text` / `artifact_content` / `tool_summary`，而这三个键都不在白名单里（白名单见 L3457 `selectLatestWorkerMetadata`），
   于是谓词恒真，失败类别被误归为 `worker_runtime_transient` → 同 worker 重跑。

**修法（provider 侧权威信号优先，自由文本不再参与成功判定）**：

| 落点 | 改动 |
|---|---|
| `ControlNodeGraph.providerSideSuccessSignal`（L4408，新增） | provider 侧权威成功信号：`execution_status` 为成功态 + 无 `provider_error` / `provider_failure_class` + `exit_code` 为 0（或缺省）+ `execution_outcome` 为 `COMPLETED*` + `provider_turn_status` 为成功态 |
| `ControlNodeGraph.successfulCurrentRound`（L4376） | 命中权威成功信号时，自由文本不参与失败判定；仍保留「本地工作区访问拒绝」的例外 |
| `ControlNodeGraph.providerTurnFailureText`（L3938，新增） | `provider_turn_status` 只在表示失败（failed/error/timeout/timed_out/cancelled/interrupted/partial_timeout/aborted）时才作失败摘要来源 |
| `ControlNodeGraph.classifyFailureClass`（L3973） | `looksLikeEmptyOutputFailure` 不再对 provider 侧成功的轮次生效 |
| `ControlNodeGraph.plannerDelegationInvalidReason`（L1837） | `oversized_runtime_failure_output` 自由文本拒绝不再对 provider 侧成功的轮次生效 |
| `ControlNodeGraph.selectLatestWorkerMetadata`（L3511-3512） | 白名单补 `execution_outcome` / `exit_code`，让 provider 侧信号真的能到决策点 |

**不改变的**：provider 真失败时（`execution_status` 为 failed/timeout/partial_timeout，或带 `provider_error` /
`provider_failure_class`，或 `exit_code` 非 0），原判定路径完全不变，自由文本扫描仍然生效。

**回归保护**：`ControlNodeGraphActionResolutionTest` 新增 5 例（48/0 绿）：

- `successfulCurrentRoundIgnoresSelfReferentialFailureLiteralWhenProviderSucceeded`
- `successfulCurrentRoundStillFailsWhenProviderSignalsFailure`
- `successfulCurrentRoundKeepsTextScanWhenExitCodeNonZero`
- `resolveRecoveryFailureTextIgnoresCompletedTurnStatus`
- `classifyFailureClassDoesNotLabelProviderSucceededRoundAsTransient`

红/绿已实测：把这 5 例跑在 HEAD（修前）源码上，**失败 3 例**（自指误报、空输出误归 transient、completed 摘要）；
跑在修复后源码上 48/0 全绿。

#### 端到端验收（2026-12-05，pin codex-openai 的 record_only 单任务）

新脚本 `scripts/Run-RecordOnlyProbe.ps1`（起隔离实例 → 建 1 个 pin 指定 worker 的短任务 → 等终态 → 校验）：

```powershell
pwsh -NoProfile -File scripts\Run-RecordOnlyProbe.ps1 -Port 18098 -Worker codex-openai
```

校验器 `scripts/verify_record_only_probe.py`（只读）判四个验收点：initialize 不超时 / `token_usage > 0` /
有 `judgment_*` / completed 轮未被判 failed。

默认 prompt 故意让 worker 复述本仓排障记录里的「failed to start codex app-server: Stream Closed」，
即复现自指误报的触发条件；修复失效则第 4 项即 FAIL。

实跑结果（jar：`.tmp/runtime-jars/agent-cloud-harness-0.1.0-SNAPSHOT-shaded-port18098-20261205-130047.jar`，
SHA256 `BDBC9BE266ACCED399870C4946C41F92F4F44BE1BA48864AEAF52DB5F757FCEE`；
run dir `.tmp/record-only-probe-20261205-130047/`）：

| 验收点 | 实测 |
|---|---|
| 路由 | `selected by task-pinned worker: taskType=chat, worker=codex-openai`（两轮调度均是该 lane） |
| initialize 不超时 | `events.jsonl` 中 `initialize_sent=True initialize_answered=True`；app-server 轮次 `status=completed exitCode=0 durationMs=92787` |
| token_usage > 0 | 执行侧 `total=487404`（input=466424 / cached_input=0 / output=20980），app-server 自报 |
| 有 judgment_* | execution 13266/353、completion 13136/4805，`judgment_usage_source=provider`（真实判定，非 0 冒充） |
| completed 轮未被判 failed | `agent_runs=1`（无重跑）；日志 `[Recovery]` 行数 **0**；任务 `failure_class=None`、`auto_same_worker_retry_count=None`、`planner_delegation_gate=accepted`；任务终态 `done` |

这一轮的 worker 输出 40096 字，**同时命中四个失败字面量**（`failed to start` / `thread not found` /
`session expired` / `provider unavailable`），修前必被判失败并重跑，修后一次跑完——即自指误报在真实链路上已消除。

本任务 M5 比值（total 口径）：判定 31560 /（31560 + 487404）= **6.10%**，≤ 10% 门限。

**对 M5 账本的影响**：m5-batch 的 s3 / s7 两个被排除样本仍是历史事实（当时确实白跑了一轮），不回收；
但「完成轮次被误判失败」这个成因已消除，后续批次的样本不会再因这个原因被排除。

### M5 第二批（修后 harness，2026-12-06）：有效样本 5/7 → 7/7，跨批次 n=12

上一节留下的 blocker 是「用修好的 harness 再跑一轮 M5 批量采样，确认样本不再因『完成轮次被自指误报』被排除，
并把真实 review 样本扩到跨批次 n≥10」。本轮把它做完。

跑法与产物：

```powershell
pwsh -NoProfile -File scripts\Run-M5SampleBatch.ps1 -Port 18100
```

- jar：`target\agent-cloud-harness-0.1.0-SNAPSHOT-shaded.jar`（2026-12-06 07:42:20 重建，
  SHA256 `BDB9CBE266ACCED399870C4946C41F92F4F44BE1BA48864AEAF52DB5F757FCEE`，含 75614cc 的自指误报修复）
- 同批回归：`ControlNodeGraphActionResolutionTest` **48/0 绿**（修前同批用例失败 3 例）
- run dir `.tmp/m5-batch-20261206-074241/`；批名 `m5-batch-20261206-074241`；
  账本 `docs/m5-sample-ledger.jsonl` +7 行（append-only）

#### 修复在批次尺度生效：本批 worker 输出恰好又踩进同一个坑

同一套固定任务集、同一套失败字面量，修前修后直接对照：

| 观测点 | 修前（12-05 批） | 修后（12-06 批） |
|---|---|---|
| 有效配对样本 | 5/7（s3、s7 被排除） | **7/7，excluded=0** |
| 任务 metadata | s3/s7 带 `failure_class=worker_runtime_transient`、`failure_summary_readable="worker codex failed: completed"`、`auto_same_worker_retry_count=1`、`recovery_stage=same_worker_retry_scheduled` | **7 个任务均无上述任一字段** |
| `task_recovery_jobs` | — | **0** |
| harness 日志 `[Recovery]` 行 | 4 | **0** |
| `agent_runs` | 7（s3/s7 首轮被判失败后按 fresh_session 重跑，首轮产出被丢弃） | **7（每任务恰好 1 轮）** |
| 终态 | 7 done（s3/s7 靠重跑兜底） | **7 done，`control_node=end`，`waiting_reason=None`** |

触发条件同批复现（修后仍踩坑，但不再误判）：本批 worker 输出里 s3 含 `failed to start`；
s5、s7 同时含 `failed to start` / `thread not found` / `session expired` / `provider unavailable` 四个字面量。
按修前检测器，这三个里至少 s3/s7 必被判失败并整轮重跑；修后 7 个任务全部一次跑完，
`exit_code=0` / `execution_outcome=COMPLETED` / `provider_turn_status=completed` 三项 provider 权威信号齐全，
7 个任务全部落下了真实 `judgment_*`。
**「白跑一轮 → 样本被排除」这条链在批次尺度上断了。**

#### M5 读数（本批 n=7）

| 任务 | 判定 token(in/out) | 执行 token(in/cached/out) | share |
|---|---|---|---|
| m5-batch-s1 | 1648/322 | 24344/0/190 | 7.43% |
| m5-batch-s2 | 1748/713 | 24343/0/204 | 9.11% |
| m5-batch-s3 | 16566/1055 | 146488/0/10671 | 10.08% |
| m5-batch-s4 | 11062/2573 | 195788/0/11788 | 6.16% |
| m5-batch-s5 | 61210/1689 | 392480/0/28147 | 13.01% |
| m5-batch-s6 | 6792/1725 | 146574/0/8095 | 5.22% |
| m5-batch-s7 | 82850/1186 | 616367/0/64977 | 10.98% |

```
total 口径      : n=7 median=9.11%  P25=6.80%  P75=10.53%  min=5.22%  max=13.01%
non-cached 口径 : 同上（本批执行侧 cached_input=0，两口径分母一致）
```

#### 跨批次账本（n=12，2 批）

`python scripts/measure_judgment_token_share.py --ledger-summary docs/m5-sample-ledger.jsonl`

| 口径 | 值 | 对 10% 门限 |
|---|---|---|
| 逐样本中位数 | **8.42%**（P25 7.20% / P75 10.31%） | 成立 |
| token 加权（池化） | **10.33%**（判定 269737 / 执行 2340800；12-05 批为 10.49%） | **不成立** |

两条口径必须一起报（沿用 11-27 定的纪律，禁止混算）：**逐样本中位数成立，池化加权口径仍越门限**。
差在样本分布——大产出样本按 token 权重压过小样本：s5 执行输出 28147 token → 判定 61210 → 13.01%；
s7 执行输出 64977 → 判定 82850 → 10.98%。
这与上轮结论同向且更强：**判定开销随 worker 产出体量近似线性放大，M5 不是尺度无关量**。
分级降级不能只给「是否判定」设开关，还得给**产出体量**设上限，否则在长产出上成本模型失效。

**已解 blocker**：上轮 low「M5 中位数口径仍只覆盖 n=5 的单一批次」——跨两批累计 n=12 real 样本，逐样本中位数已有统计意义。

#### 仍未闭环（本方向后续）

- **M5 口径登记**：逐样本中位数与池化加权结论不同（8.42% vs 10.33%），口径须登记且禁止混算。
  仓库内已登记（本节）；Bitable 侧亦已登记（方向 B 行 reczz28Yx70z8wBv 的「衡量指标」列 append-only 追加，
  2026-12-06，回写后已读回校验）。
- **M1（单位有效成本）**：需配对 A/B + bootstrap CI 下界 >10% 降本；本轮只有 record_only 单侧数据，无对照组，未推进。
- **M4（误升级率 / 漏升级率）**：需负类样本（本轮 12 个样本全是「该判定」场景），且须分母统计，未推进。
- **产出体量阈值**：现仅覆盖执行输出 190 ~ 64977 token、判定占比 5.22% ~ 13.01%；
  「超过多少产出就不再让判定者介入」的阈值尚无实验支撑。
