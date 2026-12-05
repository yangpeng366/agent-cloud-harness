# Evaluation Progress

## 当前状态

- `evaluation/` 已正式升级为 `README.md + PROGRESS.md` 的轻量工作区，并已启用 `runs/README.md` 作为 dated execution evidence 聚合入口。
- 当前活跃推进主要集中在四条线：产品视角评估与 capability gap、工程优先级与路线图、多轮任务包与测试驱动执行链、matrix/dated execution evidence 汇总。
- 现阶段仍不启用 `tasks/`、`archive/`；`runs/README.md` 只负责聚合 root-level dated 执行证据入口，不搬动文档本体，`PROGRESS.md` 则继续负责把当前活跃主线串起来。

## 已完成
- 2026-10-24: 本地 `awesome-jev` 同步 `7d8405c -> ddbda70`（ff-only，18 commits，改走 `ssh.github.com:443`；`github.com:443` 本机不通）；目录 640 → 656 条，34 tests / audit 0 notice / README 零漂移；周快照更正 jev-ultrafast 星标为 23546★/1778 fork（原行内 13.6k/838 已过期）；只读记录 `choice404` 三 PR 批量投递簇 #387/#388/#389 与 opencode-jev-safe-compact 绝对阈值漂移证据，后者挂到 FEAT-03 plan §11 第 4 条（不改门槛语义）。证据：`runs/2026-10-24-awesome-jev-ecosystem-watch.md`。
- 2026-10-10: 远端 `awesome-jev` 18 commits ahead（`7fce0f1` -> `39ac115`），新增 `scripts/maintainer/merge-prs.sh` 132 行 + jev-curation SKILL 更新（README-only 条目回流标准流程），`dsh-jev-plugin` 落地（dsh 第 4 独立样本），`RSI-Jev v6.1-VL 4B/27B` 升级。本地 `git fetch` 因 `github.com:443` 21s 超时两次未能 advance，本轮基于 API diff 落痕。证据：`runs/2026-10-10-awesome-jev-ecosystem-watch.md`。
uns/2026-10-10-awesome-jev-ecosystem-watch.md。
- 2026-10-08: 本地 `awesome-jev` 同步 `bece57c -> 0839b92`（ff-only，101 commits ahead）；PR `#305 Jev Deep Research` 与 `#307 TetraJev` 已 MERGED；`tags.json` 新增 `openclaw` 词表 + 2 条 openclaw 类目条目；`scripts/tests` 由 26 → 34 全绿；README 重建零漂移。证据：`runs/2026-10-08-awesome-jev-ecosystem-watch.md`。
- 2026-09-29: 完成 `yibie/awesome-jev` 只读生态复查（本地 `bece57c` 对远端 `fd4df757` 共 48 commits）；确认 dsh / robotics 无新独立样本、catalog 评论工作流仅在失败时发言，记录 TetraJev 与 Jev Deep Research 为未采纳候选。证据：`runs/2026-09-29-awesome-jev-ecosystem-watch.md`。
- 2026-09-22: Jev × patrol completed a real Bitable read + fake/dry-run round (43/43 sidecars, 0 errors). Hit rate was 0.9070, but the set had no negative labels/TN, so active routing stays disabled. Added read-only Phase 6 cascade and heatmap prototypes; evidence is in `runs/2026-09-22-jev-bitable-fake-round-and-phase6-prototypes.md`.
- 2026-07-22: P2 端到端集成验证全部 PASS。CCX precheck（health + 30 models + completion）通过；harness 启动后创建 auto_start task，codex worker 通过 CCX 路由到 glm-4-flash 完成执行，loop judge -> decide 输出 `status=done`，goal progress auto-update 生效（`1/1 subgoals done`），`last_loop_tick` 写入 metadata。证据沉淀到 `../P2_E2E_INTEGRATION_SMOKE_EXECUTION_RECORD_2026-07-22.md` 和 `../CCX_INTEGRATION_PRECHECK_EXECUTION_RECORD_2026-07-22.md`。
- 2026-07-22：P2 baseline matrix follow-up 复跑完成。新增 P2_BASELINE_MATRIX_REAL_WORKER_SMOKE_FOLLOWUP_EXECUTION_RECORD_2026-07-22.md，确认 codex app-server --listen stdio:// 已能完成 JSON-RPC initialize 交互，不再被 --no-alt-screen 参数错误阻断；本轮仍未拿到 accepted/completed 样本，剩余瓶颈转为本机 provider auth / LLM 可用性与 recovery budget。
- O03 acceptance gate 已补最小代码闭环：`ExperimentRunService` 现在把 `acceptance_gate_result`、`artifact_quality_gate_status`、`cost_gate_status`、`cost_gate_threshold_units` 写入 run metadata；`ExperimentMatrixService` 为 baseline case 增加长度桶成本阈值，并在 mode summary 中聚合 `acceptanceGateResultCounts`、`artifactQualityGateStatusCounts`、`costGateStatusCounts`、`runsWithFailureReason` / `failureReasonCounts`。`ExperimentMatrixServiceTest` 与 `ExperimentRunServiceTest` 已覆盖这些字段。
- O03 HTTP gate 已收口到脚本与文档合同。`Run-BaselineMatrixGateProbe.ps1` 现在校验每个 mode 的 `acceptance_gate_result_counts / artifact_quality_gate_status_counts / cost_gate_status_counts / runs_with_failure_reason`，并把 `mode_gate_rollup` 写入 report；同日补了“重复 experiment_name 直接失败”的前置校验。`TaskHandlerExperimentSummaryHttpTest` 已断言三种 mode 的 gate counts，`docs/API_CONTRACTS.md`、`docs/SPEC.md`、`TEST_DRIVEN_MULTI_ROUND_TASK_PLAN.md`、`MULTI_ROUND_TASK_EXECUTION_RUNBOOK.md` 已同步当前口径。真实脚本验证报告写入 `.tmp\baseline-matrix-gate-20260721.json`，三种 mode 均为 `not_evaluated=3`、`within_threshold=3`、`runs_with_failure_reason=0`，并已沉淀成 `docs/O03_ACCEPTANCE_GATE_HTTP_EXECUTION_RECORD_2026-07-21.md`。
- 2026-07-21：P2 baseline matrix 已拿到第一份 provider-backed real worker smoke 证据。`Run-BaselineMatrixRealWorkerSmoke.ps1` 在 `http://localhost:18082` 上创建了 `short-001 x 3 mode` 的真实 run，report 写入 `.tmp\baseline-matrix-real-worker-smoke-20260721.json`。三种 mode 都满足 `terminal_run_count` / `evaluated_run_count` 最低门槛，并留下 `live_flow / judgment_trace / tool_trace / harness_trace` 证据；但最终全部停在 `waiting_human / human_gate`，`acceptance_result=rejected`，共同 unfinished item 为 `initialize: timed out waiting for response`。该轮结果已沉淀成 `docs/P2_BASELINE_MATRIX_REAL_WORKER_SMOKE_EXECUTION_RECORD_2026-07-21.md`。
- 同日继续复盘 real worker smoke 的 provider run 证据，确认 `initialize` 超时根因是 `codex app-server --no-alt-screen --listen stdio://` 在 Codex CLI `0.144.4` 下直接报 `unexpected argument '--no-alt-screen' found`。当前已把 `CodexAppServerWorkerExecutor` 的 app-server plan 收成 `codex app-server --listen stdio://`，exec-json 仍保留 `--no-alt-screen`；focused suite `CodexAppServerWorkerExecutorTest,AgentProviderSupportTest,ApiErrorContractHttpTest` 已通过。
- P1 验收标准 3、4 contract test 已落地：ControlNodeGraphOrchestrationFlowTest.orchestratedLoopDecisionTraceDistinguishesPlannerFailureFromExecutorFailure。该测试验证 execution_judgment 携带 `execution_role` + `selected_model_tier`，completion_judgment 携带 `evaluator_role` + `evaluator_model_tier` + `orchestration_closed_loop_observed`，task metadata 区分 `planner_worker` + `executor_worker`。这些字段是区分"规划失败"与"执行失败"的最小可追溯链。

- `evaluation/README.md` 已从单纯专题入口升级为 `README.md -> PROGRESS.md -> 子线文档` 的工作区入口。
- `evaluation/runs/README.md` 已新增，当前 execution evidence 现在有了主题内聚合入口，不再只能从 root-level dated 文档长名单回看。
- 项目评价、优先级、任务包、matrix 与 dated execution record 这几条线已经形成“基线文档 + focused 验证入口 + 执行证据”的可追踪闭环。
- `docs/README.md`、`WAKE.md`、`AGENTS.md`、`DOCS_GOVERNANCE.md` 已同步把 evaluation 标成已启用 `PROGRESS.md` 的业务工作区。

## 活跃子线

- capability gap / project evaluation / engineering priorities / roadmap
- goal-oriented eval / scenarios / product-goal fit
- benchmark / borrowing / go-to-market / productization
- project evolution multi-round task pack / test-driven plan / execution records

## 下一步

- 重新构建 harness 产物后复跑 `short-001` real worker smoke，确认 app-server 不再因 `--no-alt-screen` 启动参数失败。
- 在收掉 `short-001` 初始化超时后，把 smoke 扩到 `medium-001 / long-001`，再推进完整 `3+3+3` baseline release gate。
- 如果 evaluation 主题开始并行推进两条以上实施线，再考虑补 `tasks/` 做子线拆分。
- 如果评估 execution/precheck/matrix 证据继续密集新增，先维护 `runs/README.md` 分组与回收口径；只有分组膨胀时才补更细的二级 README。
- 如果 `runs/README.md` 后续继续膨胀到需要分批次索引，再在 `runs/` 下面补更细的二级 README，而不是直接把 root-level dated 文档物理迁走。
- 每轮优先级、评测方案或任务包收口后，至少同步一个稳定基线文档，再把跨主题摘要写回 `STATE.md`。

## 风险

- `CURRENT_CAPABILITY_GAP_ASSESSMENT.md`、`PROJECT_EVALUATION_AND_NEXT_PLAN.md`、`NEXT_5_ENGINEERING_PRIORITIES.md`、`PHASE2_ROADMAP.md` 与 `PROGRESS.md` 之间仍可能发生判断口径漂移。
- evaluation 主题虽然已经有 `runs/README.md`，但 dated 文档本体仍在 root-level `docs/`；若后续入口不同步，仍可能回退成“有索引但结论没回收到主线”的状态。

## 2026-07-22 Coding E2E Smoke 执行记录归档

- 2026-07-22：Coding E2E smoke 已拿到一轮端到端闭环证据。`Run-CcxIntegrationPrecheck.ps1` health/models/completion 全 PASS 后，在 harness（`http://localhost:18082`，worker execution timeout 120s）上对真实编码任务跑通 Harness -> CCX -> LLM -> Loop -> Decide 链路。该轮结果已沉淀成 `docs/CODING_E2E_SMOKE_EXECUTION_RECORD_2026-07-22.md`，与 `P2_BASELINE_MATRIX_REAL_WORKER_SMOKE_EXECUTION_RECORD_2026-07-21.md` 同属 evaluation 主题的 real-worker smoke 证据线。

## 2026-07-29 E2 Codex-Free Lane 真机 e2e 冒烟

- 2026-07-29：E2 codex-free lane 真机 e2e 冒烟验证完成。codex-free lane（经本地 CCX 3688 + codex app-server，provider_model_provider=ccx-free）真机执行一轮 reading 任务：codex-free init 超时（worker_runtime_transient） -> same_worker_retry_then_auto_handoff -> advisory handoff codex-free -> codex（strong tier，产出 README 摘要，~27s） -> completion partially_done（planner delegation gate missing_compact_brief）-> human_gate。长任务收口合同字段（decision_rationale / progress_detail / progress_summary）在 task metadata 与 /judgment_trace API 双通道验证 PASS；E1 #1/#2 + 可观测层 + E3 UI 验收 PASS。free_first_routing 默认关闭（codex-free selection_priority=70 < codex 100，config-driven by design）。证据沉淀到 ../E2_CODEX_FREE_E2E_SMOKE_EXECUTION_RECORD_2026-07-29.md。

## 2026-08-08 WorkBuddy Bench 两个 Skill 借鉴类调研

- 2026-08-08：公众号《刚刚，腾讯 WorkBuddy 开源了 2 个神级 Skill》落地，本仓库本地克隆 wbbench 仓库（深度 1）于 `D:\gitAll\agent-cloud-harness\.tmp\workbuddy-bench\`，拆解两个 skill（`wbbench-run-setup` 7 阶段、`wbbench-report-skills` 三子工作流）。结论：本轮**不落代码、不跑真评测、不引入新模块**；新建 `docs/WBBENCH_BENCH_SKILLS_RESEARCH.md`，立目 5 + 1 design pattern（id 边界辨认 / secrets 分离 / 阶段化+Guardrails / 报告卫生 / local_proxy 通用化 / 阶段化 references/ 目录结构）。三个备查脑洞：(A) `PROJECT_EVALUATION_AND_NEXT_PLAN` 对外叙事文案对标（零成本）、(B) skill design checklist 扩展 `DOCS_GOVERNANCE.md`（待后续 round）、(C) 用 wbbench 数据集做 harness goal-fit reality check（前置：需先在 skill-aware client 里跑通一轮，本轮不跑）。详见 `docs/WBBENCH_BENCH_SKILLS_RESEARCH.md`。`docs/README.md` 任务分流表已新增"外部 skill / framework 设计 pattern 借鉴"行作为索引入口。

## 2026-10-10 Jev × 飞书 NEW 恢复

- Invoke lib-path 修复 + balanced labeling runbook/工具落地；fake-round 43 仍 TN=0。
- 入口：`docs/JEV_PATROL_BALANCED_LABELING_RUNBOOK.md`；decision.enabled 保持 false。

## 2026-10-31 Jev 开源周巡检

- 2026-10-31：`yibie/awesome-jev` 镜像 ddbda70→51906421（35 commits，SSH-over-443 ff-only）。目录 656→679 条（+25，−2：两个 Trio-Spark demo 子条目按上游新“同源只交代一次”规则折入父条目）；34 tests / 0 audit notice / README 零漂移。周快照：awesome-jev 2515★/374 fork、jev-ultrafast 23964★/1836 fork/213 open issues（主干自 2026-09-18 未动）、typesafe-ai/skills 仍 v0.6.2（21 个官方 cookbook 本轮未变）。一手核验 3 个新上游条目（`s1kit` 按问题置信度阈值、`dsh-jev-goal-judge` question/state 分离、`Flide` exact state forking），证据分别落到 `docs/JEV_CONTEXT_SCORING_PLAN.md` §11 与 `docs/JEV_GRAPH_NODES_PLAN.md` §2.4；**未改任何门槛与 checklist 语义**。详见 `docs/evaluation/runs/2026-10-31-awesome-jev-ecosystem-watch.md`。

## 2026-11-01 s1kit 按问题阈值试点

- 2026-11-01：跟进 10-31 的 `[NEXT-FOCUS]`，**离线**拉取 s1kit 0.2.0（`9948b2d`，仅依赖 PyYAML，其自带测试 30 passed）跑通 `s1kit calibrate`：阈值按 **(provider, question)** 粒度输出，无阈值可达目标时为 `null`（永远升级）；同一 provider 下两个问题的覆盖率在相同目标精度下相差 20 倍（100% vs 5%），直接支撑“全局阈值不足以表达逐问题精度”。另发现其 Router 为「任一问不达标即整批升级、链尾 fail-open」，与我方多问一次调用的形状不同，需按问判定而非整批 OR。结论与映射提案落 `docs/evaluation/runs/2026-11-01-s1kit-per-question-cutoff-spike.md` 与 `docs/JEV_CONTEXT_SCORING_PLAN.md` §11（**未改门槛与 checklist 语义，等维护者拍板**）。同期：typesafe-ai/skills 仍 v0.6.2（21 个官方 cookbook 未变）；browser-use/jev-ultrafast 主干新增 1 条**纯文档** commit（`8251e272`，BU Ultrafast GA，`model: "bu-ultrafast"`），代码侧自 2026-09-18 未动，仍无 tag / release。

## 2026-11-04 FEAT-03 §11 第 4 条候选 C 草案 + 周快照

- 2026-11-04：把「按问题拟合阈值」写成可签字的候选条文 + 表结构（人读表 / YAML 形状 / 单问判定→调用级取最严表）+ 待拍板点 D1-D5（推荐值已标注），落 docs/JEV_CONTEXT_SCORING_PLAN.md §11（**待拍板，未改第 4 条现行条文、门槛值与 checklist 语义**）。离线形状实验（无网、无 key）：整批 OR 规则把 80/80 个问题判定全推到强档（cheap=0），按问判定则保住 20/28 个 cheap；D1-A vs D1-B 的成本次序取决于 confirm/strong 权重假设，故 D1 推荐按 fallback 合同而非成本数字定。**纠正上轮前提**：我方代码 JevContextScorer.decideOneHttp 每次调用只发一条问题（question key = item.id()），JevPrefilteredJudgmentService 只构造一条 judgment:<taskId> item，故 s1kit 的整批 OR 病理当前不成立；但官方 parallel_questions cookbook 建议批量（13 问 1 次调用便宜 12.2 倍 / 快 10.0 倍），一旦采纳批量，(d) 条即为必要防线。另校正：第 4 条已随 FEAT-03 于 2026-09-21 签字落地（keepThreshold = 0.5，卡片状态「验收通过」），故候选 C 是**变更提案**而非补签；§1.1 aseUrl 默认值笔误 	ypesafeai.com 已订正为 	ypesafe.ai（与代码 DEFAULT_BASE_URL 一致）。周快照：awesome-jev 2536★/373 fork/1 open PR（#398）/main 未动（目录仍 679 条）、jev-ultrafast 24150★/1853 fork/53 open issues/158 open PRs/仍无 tag 与 release、typesafe-ai/skills 仍 v0.6.2 且无新 commit，但 docs 口径已变（docs.typesafe.ai/llms.txt 列 25 个 cookbook，pinned SKILL.md 只链 11 个，另有 14 个只从索引可达）。镜像 ff-only 同步（SSH-over-443，4.9s，FETCH_HEAD 与 API main sha 一致）；34 tests / 0 audit notice / README 零漂移。详见 docs/evaluation/runs/2026-11-04-jev-feat03-item4-candidate-draft.md。
## 2026-12-05 FEAT-05 短桶 seed 遍真跑（账本首次 source=run）

- 2026-12-05：按方向「下一步」在本机真跑 `scripts/Run-FlakyComparison.ps1 -CaseKeys short-001 -Modes strong_only -BaseUrl http://localhost:18082 -PassName seed -Bucket short`（harness 起在 18082 + `scripts/Start-OpenEyesBaselineTarget.ps1 -TopMost` + 隔离 clone `D:\_ach-featurun-wt-1213`），stamp `20261205-052921`：diff 腿 pass_rate=1.0 / p50=p95=2700ms（`phase_2_seeded_baseline`，comparable=0，baseline PNG 28332B），structured 腿 pass_rate=1.0 / p50=p95=3047ms（17 个 UIA 元素、3 项 check 全 PASS），`pass_rate_lift=0`；账本 `docs/evaluation/runs/flaky-comparison-ledger.jsonl` 首次出现 `source=run` 记录（键 `short|seed|20261205-052921`，此前 7 条皆 `source=doc-backfill`）。
- 关键修正：CCX 在听时 codex worker 单轮 > 240s，超出默认 `-TaskPollTimeoutSec 240` → 两腿 exit=1 源于 `MinimumTerminalRuns` 而非断言失败（UI assertion 在门槛断言之前执行，照常出读数）。腿的 exit code 不再代表断言健康度；下轮比短桶须显式放宽轮询窗（`-TaskPollTimeoutSec 900`）或门槛（`-MinimumTerminalRuns 0 -MinimumEvaluatedRuns 0`），否则 compare 遍拿不到 `phase_2_5_real_comparison` 样本。
- 账本落盘路径由 `docs/evidence/` 迁到 `docs/evaluation/runs/`（`DocsStructureContractTest` 的 `ALLOWED_TOPIC_DIRS = {tasks, runs, archive}` 不含 `evidence`），同步 5 处引用 + `docs/evaluation/runs/README.md` 补「FEAT-05 Flaky Comparison Ledger」聚合入口；`scripts/Run-DocsIndexAudit.ps1` 实测 violations=[]；`Test-FlakyComparisonLedger` 53/0、`Test-RunFlakyComparison` 42/0。
- 口径修正：OpenEyes MCP 现为 24 个 tool（Bitable 描述里的「13 tool」已过期），`eyes-mcp.exe` 在 PATH，HW-13 / FEAT-04 可直接对 MCP 面验证。
- 详见 `docs/INITIATIVES/FEAT-05.md` 的 2026-12-05 段。
