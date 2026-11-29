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
