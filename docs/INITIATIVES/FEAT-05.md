# FEAT-05 - OpenEyes 驱动的 structured UI assertion

> **状态**: 实施中 (in progress)
> **创建**: 2026-09-21
> **维护者**: yangpeng@sobey.com

## 基本信息

| 字段 | 值 |
|---|---|
| 编号 | FEAT-05 |
| 类别 | OpenEyes 借鉴 |
| 优先级 | P2 |
| Phase | Phase 4 |
| 预估工时 | 7 天 |
| 关联文档 | ../OPENEYES_ACCEPTANCE_DEMO_PLAN.md |
| 关联 Bitable 项目方向 | recvvNWh9u3lQZ |

## 状态机

```
候选 (candidate) -- 维护者签字 --> 立项中 -- 开始实施 --> 实施中 -- PR --> 验收中 -- 通过 --> 已关闭
                            |
                            `-- 撤回 --> 已撤销
```

**当前**: 实施中

## 立项门槛 (gating thresholds)

1. scripts/Run-OpenEyesUiAssertion.ps1 生成
2. baseline matrix 新增 ui_assertion_mode=openeyes_structured
3. /console/ 看到 UI assertion 历史

## 当前状态

2026-09-22：FEAT-05 最小切片推进到实施中。新增 `scripts/Run-OpenEyesUiAssertion.ps1`，用 `eyes windows list -> eyes detect -> eyes capture` 生成结构化断言；决策只使用 `name / automation_id / control_type / element_count / visible / enabled`，截图仅作 evidence，不做像素 diff。脚本支持 `OutputJsonPath` 输出 `schema_version=1 / assertion_mode=openeyes_structured / status / checks / capture / duration_ms`。

实测：隔离 PowerShell WinForms 探针（8 个 UIA 元素）正向 PASS，6/6 checks 通过（title、minimum_element_count、element_name_contains、element_automation_id、element_control_type、capture_file），耗时 4.268s，capture 8308 bytes。负向 `MissingAutomationId` 返回 FAIL 且 exit=1，对应 `element_automation_id` check FAIL。2026-09-22：baseline matrix 已接入显式 `UiAssertionMode=none|openeyes_structured`；默认 `none` 不改现有行为。opt-in 模式会在触网前校验 `UiAssertionAppTitleContains` 与 assertion script，按 task 写 `ui_assertion_reports`、计算 `ui_assertion_passed`，断言失败即 baseline fail-fast。

2026-09-22：console 历史透传已落地。`TaskHandler.java` 新增 `GET /api/v1/tasks/{id}/ui_assertion` 只读 endpoint，从 `.tmp/openeyes-ui-assertion/{dir}/{taskId}.json` 读取报告（路径归一化 + 白名单校验防穿越），console `app.js` 加载并渲染 Structured UI Assertion 卡（PASS/FAIL badge、通过/总数 checks、窗口 title）。剩余是补一次真实 harness baseline run 和 flaky 率对照。

2026-09-22：真实 harness baseline run 验收通过。`Run-BaselineMatrixRealWorkerSmoke.ps1` 修复 assertion 调用从数组 positional splat 改为 hashtable named splat（修复 `-WindowIndex` 误吃 title 的 bug）。端到端验证：harness 启动 → 隔离 WinForms 目标窗口（ACH-OpenEyes-Baseline-Target，6 控件 11 UIA 元素）→ 创建 short-001/strong_only task → task 终态后自动执行 structured assertion → 10/10 checks PASS → `ui_assertion_passed=true`。Report: `.tmp/baseline-feat05-single.json`。FEAT-05 三项立项门槛全部满足。

2026-09-22：flaky rate comparison 设计文档落地 `docs/FEAT-05_FLAKY_RATE_COMPARISON_DESIGN.md`。设计同一 baseline matrix 跑 screenshot_diff 与 openeyes_structured 双模式，量化 pass_rate / duration_p50/p95 / false_failure_rate / failure_reason_distribution 四维度。Phase 1 需先给 `Run-BaselineMatrixRealWorkerSmoke.ps1` 加 `screenshot_diff` 分支。

2026-11-19：Phase 2 最小切片首次跑通并落汇总 JSON。`Run-FlakyComparison.ps1 -CaseKeys short-001 -Modes strong_only` 在 `http://localhost:18082` 上两条腿均 exit=0，输出 `.tmp/flaky-comparison/20261118-202007-flaky-comparison.json`（diff pass_rate=1.0 / structured pass_rate=1.0 / lift=0 / structured duration_p50=3258ms）。两条腿的 task 均停在 `waiting_human`（provider CCX `127.0.0.1:3688` 未监听，worker lane 未产出 accepted 结果），UI assertion 本身不受影响。本轮修复 4 处阻断/失真问题：① `Run-FlakyComparison.ps1` 用 `pwsh -File` 转发空 `[string[]]` selector 触发 `Missing an argument for parameter` 导致 structured 腿必失败，改为 in-process splat；② `Run-OpenEyesUiAssertion.ps1` PASS 分支不 `exit 0`，残留 `$LASTEXITCODE` 被 smoke 误判为失败；③ `Run-BaselineMatrixRealWorkerSmoke.ps1` 调用前重置 `$LASTEXITCODE`；④ 聚合函数里 `foreach ($report ...)` 与 `$Report` 参数同名（PowerShell 大小写不敏感）清零 `task_reports_count`/`terminal_run_count`，已抽到 `scripts/lib/FlakyComparisonSummary.ps1` 并被 24 条合同测试覆盖。仍缺：screenshot_diff 的真实像素比较（baseline 以 task_id 命名，新 run 永远 `phase_1_stub`），见设计文档 Phase 2 遗留项。

2026-11-20（auto-patrol）：关闭 Phase 2「baseline 键」遗留项。三处变更：① 新增 `Resolve-ScreenshotDiffKey` / `ConvertTo-ScreenshotDiffFileKey`，baseline 键从 `task_id` 改为 `case_key`（task 每次新建 → 旧键永远命中不到，screenshot_diff 卡在 `phase_1_stub`），`Resolve-BaselinePngPath` 参数改为 `-BaselineKey` 并保留 `-TaskId` 别名兼容旧调用；② 新增 `scripts/lib/UiScreenshotCapture.ps1`（`eyes windows list --json` + `eyes capture`，复用 OpenEyesCli 适配层，不抛异常），补齐 current PNG 实采；③ 把 `Invoke-ScreenshotDiffAssertion` 从 smoke 脚本抽到 `scripts/lib/ScreenshotDiffAssertion.ps1`，首次 run 自动 seeding（`phase_2_seeded_baseline`），次跑起真实比较（`phase_2_5_real_comparison`），捕获失败一律 `phase_0_capture_failed` + FAIL（不再静默 PASS）。报告新增 `baseline_key` / `case_key` / `baseline_seeded` / `capture_mode` / `duration_ms`。

实测：`tests/Test-ScreenshotDiffAssertion.ps1` 41/41；runner 14 套件 / 264 通过 / 0 失败（原 215）。真实 e2e（隔离 WinForms 窗口 + eyes 0.2.0）：run1 `phase_2_seeded_baseline` PASS（capture 76354 bytes / 2651ms），run2/run3 `phase_2_5_real_comparison` similarity=1 matched=true。harness 级 short smoke 连跑两次（`localhost:18082` + `ACH-OpenEyes-Baseline-Target`）：第 1 次 `phase_counts={phase_2_seeded_baseline:1}` / `comparable_count=0`，第 2 次 `phase_counts={phase_2_5_real_comparison:1}` / `comparable_count=1` / `comparable_pass_rate=1.0`。剩余：全量 9 组合 × 2 mode 的 flaky 率采集（单轮 >30min，须拆轮）。

2026-11-21（auto-patrol）：全量采集第 1/3 轮（short 桶 3 组合 × 2 mode）落地。新增 `scripts/Start-OpenEyesBaselineTarget.ps1` + `scripts/lib/OpenEyesBaselineTargetWindow.ps1`，把目标窗口（`ACH-OpenEyes-Baseline-Target`，8 个具名控件）从临时手搓固化为可复现脚本，支持 `-Status` / `-Stop` / `-LifetimeSeconds`。实跑：`Run-FlakyComparison.ps1 -CaseKeys short-001,short-002,short-003 -Modes strong_only`，首跑 diff pass_rate=0.6667（short-001 `size_mismatch`：旧 baseline 76354B vs 新窗口 28985B，证明 baseline 与窗口布局强耦合，换窗口须重新 seeding），次跑 diff pass_rate=1.0 / `comparable_count=2` / `comparable_pass_rate=1.0` / similarity=1，duration_p50=2240ms / p95=2437ms；structured pass_rate=1.0 / p50=2854ms / p95=2875ms；`pass_rate_lift=0`。同轮修 `-CaseKeys a,b,c` 经 `pwsh -File` 不拆逗号导致 HTTP 400 `unknown baseline case` 的调用坑（新增 `scripts/lib/FlakyComparisonArgs.ps1`，合同 test 35/35）。剩余：medium / long 两桶各需「seed + compare」两遍。

2026-11-21（auto-patrol，全量采集第 2/3 轮）：medium 桶（medium-001..003 × strong_only）seed + compare 两遍落地，harness `localhost:18082` + `scripts/Start-OpenEyesBaselineTarget.ps1 -LifetimeSeconds 1800`（8 具名控件目标窗口）。seed 遍 stamp `20261121-142307`：diff 三条全部 `phase_2_seeded_baseline`（comparable_count=0，属预期 seeding），duration_p50=1998ms / p95=2612ms；structured 3/3 PASS，p50=2961ms / p95=3084ms，pass_rate_lift=0。compare 遍 stamp `20261121-142828`：diff 三条全部 `phase_2_5_real_comparison`，comparable_count=3 / comparable_pass_rate=1.0 / similarity 全为 1，p50=2359ms / p95=2519ms；structured 3/3 PASS（逐条 3017 / 2918 / 2805ms），p50=2918ms / p95=3017ms。medium 桶 comparable 样本 3 条已凑够，两腿 pass_rate 均 1.0、lift=0，结构化腿目前无 flaky 改善可测（目标窗口确定性布局，像素腿也未 flake）。同轮修一处口径失真：structured 报告不含 `phase` 字段，聚合时全落进 `unknown` 桶、让健康的结构化腿看起来像数据缺失；`FlakyComparisonSummary.ps1` 改为有 `assertion_mode` 时归为 `structured_assertion`（无 mode 仍 `unknown`），合同测试 42/42 通过，并用已落盘报告复算验证 p50/p95 与 comparable 数值不变（structured p50=2918 / p95=3017，diff comparable=3 / p50=2359 / p95=2519）。剩余：long 桶 seed + compare 两遍。

2026-11-22（auto-patrol，全量采集第 3/3 轮·long 桶未完成）：long 桶 seed 遍首次被两个不同问题挡住，均已在仓内留痕。① `Run-FlakyComparison.ps1` 不暴露 `RequestTimeoutSec`，而 baseline smoke 的 `/continue` POST 默认 30s 客户端超时：cold harness + worker readiness 探测超时时整条腿以 `The request was canceled due to the configured HttpClient.Timeout of 30 seconds elapsing` 直接失败（首跑 stamp `20261122-000100` 两条腿均 exit=1）。落地：新增 `-RequestTimeoutSec`（默认 30，保持原行为）并转发给 diff/structured 两条腿，`tests/Test-RunFlakyComparison.ps1` 42/42 通过。② 提高超时后重跑 seed（stamp `20261122-002053`）在 1750s 内仍跑不完 long 桶：任务元数据实测每个 long case 走「codex 执行失败 → same_worker_retry → auto_handoff」完整重试链，单 case ≈5–6 分钟（`long-001` 08:26:39 落 baseline PNG 20802B；`long-002` 停 `waiting_human`/`worker_budget_exhausted`；`long-003` 仍 `active`）。根因是 provider CCX `127.0.0.1:3688` 现可用但拒 `gpt-4o-mini`：`503 没有 Chat 渠道支持模型 "gpt-4o-mini"`，任务只能耗尽重试预算后落 human gate。结论：long 桶必须按「单腿/单遍」拆轮，或先修 LLM 模型口径。

## blocker

- **low** `POST /api/v1/tasks/{id}/pause` 客户端 10s 超时：本轮 5 个 long 桶 task 的暂停请求全部 HttpClient 超时，服务端是否已落 pause 未确认（需 GET 复核，勿盲目重放）。
- **low** long 桶 task 未终态口径：`-TaskPollTimeoutSec 45` 远小于 long case 真实时长，6 个 task 均 `terminal_run_count=0`，两腿 duration 只含「断言阶段」，不含 agent 执行；与 short/medium 桶口径一致但不等于任务完成态。
- **low** provider CCX 默认模型口径：`gpt-4o-mini` 仍 503，但 `Run-HarnessWithCcx.ps1 -Model codex`（OPENAI_MODEL=codex）下 `/api/v1/health` 报 `llm.available=true, model=codex`，属启动口径问题已绕开。

## sign-off checklist

- [ ] 维护者确认立项门槛全部满足
- [x] 凭据纪律: 本条零外部凭据；OpenEyes CLI 本地工作；TYPESAFE_API_KEY 不适用
- [x] CONTRIBUTING.md 该编号状态已在 INDEX.md 同步 (实施中 baseline run 已通过)
- [x] Bitable 项目方向表 recvvNWh9u3lQZ 状态同步 (2026-09-22 通过 lark-cli base +record-batch-update --as user 同步)
- [ ] 实施 PR 链接记录到本 card (用户未请求 commit/PR)

## 维护约定

- 状态切换改本文件的 当前 字段 + 文末当前状态小节
- INDEX.md 通过本文件路径聚合
- 关联 Bitable 通过软引用 (不建双向 schema 依赖)

## 参考

- 关联文档: ../OPENEYES_ACCEPTANCE_DEMO_PLAN.md
- CLI 环境与 JSON 契约: ../OPENEYES_CLI_CONTRACT.md
- 设计依据: docs/JEV_OPENEYES_INITIATIVE_TABLE_DESIGN.md
- 本地落仓决策依据: 2026-09-21 Codex session (落仓优于新建 Bitable 表, 等 schema 稳定后迁)
2026-09-22：Phase 1 实施：`Run-BaselineMatrixRealWorkerSmoke.ps1` 给 `UiAssertionMode` 加 `[ValidateSet('none','openeyes_structured','screenshot_diff')]` + `UiAssertionBaselineDirectory` 参数 + `Invoke-ScreenshotDiffAssertion` stub 函数。Phase 2 准备工作：`scripts/lib/ScreenshotCompare.ps1` + `BaselineScreenshotStub.ps1` (3 pure functions) + `BaselinePng.ps1` (2 pure functions)。Phase 2.5 wiring 完成：`Invoke-ScreenshotDiffAssertion` 完整三分支（phase_1_stub / phase_2_with_baseline / phase_2_5_real_comparison），加 `UiAssertionCurrentDirectory` 参数。tests/phase25_smoke.ps1 9/9 PASS。9 套件 / 149 总通过 / 0 失败。

2026-11-17（auto-patrol）：发现并修复 eyes CLI 契约漂移，Phase 2 数据采集的前置条件恢复。三处不兼容：① 默认输出已从 JSON 变人类表格，机器解析必须显式 `--json`；② `--json` 现在返回信封 `{ok,count,windows|elements}`，原脚本按裸数组解析会炸；③ zh-CN 控制台 gbk 编码下，窗口标题含非 GBK 字符触发 `UnicodeEncodeError`，整条命令失败；另加旧的 editable 安装映射仍指向已搬走的 `E:\gitAll\openeyes`，直接 `ModuleNotFoundError`。
落地：新增 `scripts/lib/OpenEyesCli.ps1`（CLI 探针 + 失败分类 + 源码根发现 + `PYTHONIOENCODING/PYTHONPATH` 自动兜底 + 容忍信封/裸数组/NDJSON 的 payload 解析 + 带超时的子进程执行）；`Run-OpenEyesUiAssertion.ps1` / `Run-NativeAppAcceptanceProbe.ps1` / `Run-OpenEyesTypeVerified.ps1` 全部改走该适配层，CLI 不可用时 fail-fast 并在报告写 `eyes_cli{status,reason,remediation,version,recovered}`。
实测：`tests/Test-OpenEyesCli.ps1` 26/26；整套 runner `tests/Run-JevPatrolL3Tests.ps1` 14 套件 / 215 通过 / 0 失败。真实 e2e：隔离 WinForms 目标窗口 → `status=PASS`，9 个 UIA 元素 / 5 checks 全 PASS / 3903ms，`eyes_cli.version=0.2.0`、`recovered=true`（自动 PYTHONPATH 兜底）；native app probe（dry-run click）同样 PASS，点击坐标 (115,186)。
环境与契约说明：`docs/OPENEYES_CLI_CONTRACT.md`。

下一步（未做，需环境/时间）：Phase 2 数据采集 9 组合 × 2 mode = 18 baseline run 需 harness + 真实 worker + baseline PNG 库，单轮 >30min，留给专门轮次。

2026-11-23（auto-patrol，long 桶第 4 次尝试·改期隔离）：先复核上一轮两个 blocker。① `POST /v1/chat/completions` model=`gpt-4o-mini` 仍 503（`没有 Chat 渠道支持模型 "gpt-4o-mini"`）；CCX 现挂 39 个模型，含 `codex` / `codex-free`，不含 gpt-4o-mini。② 用 `Run-HarnessWithCcx.ps1 -Port 18082`（OPENAI_MODEL=codex）起 harness 后 `/api/v1/health` 返回 `llm.available=true, model=codex`、`eyes_mcp.status=healthy, tool_count=23` —— 结论修正：503 是**启动口径**问题（默认 `gpt-4o-mini`），不是 CCX 缺模型。③ 用该 harness 跑 `Run-FlakyComparison.ps1 -CaseKeys long-001,long-002,long-003 -Modes strong_only`（stamp `20261123-075217`）暴露新事实：long 桶任务真在跑编码 agent。`long-001`（task_883229594a0b4269）provider 事件出现 `turn/diff/updated`，直接改 `src/main/java/com/agentcloud/engine/ExperimentRunService.java`（该文件本就有其它方向的未提交改动，diff 从 +215 行变 +216 行），并新增未跟踪 `src/test/java/com/agentcloud/engine/ExperimentRunServiceContinuityTest.java`；单 task 累计 token 753k+，12 分钟仍 active，`long-002/003` 卡在 intake。→ 3 case × 2 腿 × 2 遍在单轮 30 分钟内不可能完成，且会污染主工作树。已中止该轮（停 seed 进程、pause 三个 task、停 worker 与 harness，未产出 report）。落地隔离机制：`Run-BaselineMatrixRealWorkerSmoke.ps1 -WorkspaceRoot` → run metadata → task metadata `workspace_root`；`CodexAppServerWorkerExecutor.resolveWorkingDirectory` 原生按该字段取 cwd（未改 Java）；`Run-FlakyComparison.ps1` 同参数透传两腿。实测 `-WorkspaceRoot D:\_ach-baseline-wt` 跑 short-001/strong_only：task metadata `workspace_root` 正确落库，provider metadata `cli_cwd=D:\_ach-baseline-wt`（duration_ms=377358），16:07→16:35 主工作树零新增改动；契约测试 42/42。遗留：主工作树现有 long-001 写入的残留（`ExperimentRunService.java` +216 行、未跟踪 `ExperimentRunServiceContinuityTest.java`），未提交也未删除，需人工确认去留；long 桶采集改到 `.tmp/wt-feat05-long`（已建好、detached HEAD dfd8354）按单 case 拆轮。

2026-11-27（auto-patrol，long 桶 seed + compare 完成，并修掉像素腿的几何门缺陷）：long-001..003 × strong_only 三遍实跑落地，全部 `localhost:18082` + `-WorkspaceRoot D:\_ach-baseline-wt`。

① 先清脏 baseline：旧的 `long-001.png`(20802B)/`long-002.png`(32793B) 属旧窗口布局，移到 `.tmp/openeyes-ui-assertion/baseline-png-backup-20261127/`，用当前窗口重新 seed（31020B ×3）。

② seed 遍 stamp `20261126-200204`：diff 3/3 `phase_2_seeded_baseline`（comparable 0，属预期 seeding），p50=2578ms / p95=2677ms；structured 3/3 PASS，p50=4159ms / p95=4497ms。两腿 exit=1 是 `MinimumTerminalRuns=1` 与 45s 轮询冲突所致，非断言失败。

③ compare 遍 #1 stamp `20261126-201036`：diff 0/3 `size_mismatch`（baseline 31020B vs current 60891B），p50=12123ms / p95=14970ms；structured 3/3 PASS，p50=8242ms / p95=18441ms，lift=+1.0。目视 current PNG 确认抓到的是**覆盖在目标窗口区域上的其它应用**（同 729×599、像素 similarity 0.065）——遮挡类假失败。

④ 加 `-TopMost`（`scripts/Start-OpenEyesBaselineTarget.ps1` + `scripts/lib/OpenEyesBaselineTargetWindow.ps1`，默认关闭不改旧行为）后 compare 遍 #2 stamp `20261126-202744`：diff 仍 0/3 `size_mismatch`（31020 vs 28769/33288/33288），此时 current 已确认为真窗口（目视一致）。暴露真正缺陷：`Compare-ScreenshotSimilarity` 用 **PNG 编码文件字节长度**当几何一致性门，同尺寸但内容不同的截图必然 `size_mismatch`，从未真正比较像素。

⑤ 修复 `scripts/lib/ScreenshotCompare.ps1`：改像素级比较（`System.Drawing` LockBits 24bpp，逐像素 RGB 通道差、容差 32、`similarity = 1 - diff/sampled`、`>= 0.95` 判 PASS；仅宽高不等才 `size_mismatch`，并回传双方宽高）。保留 `bytes_sampled` / `bytes_over_tolerance` 字段名兼容 `ScreenshotDiffAssertion.ps1`，报告 schema 不变。测试：`Test-ScreenshotCompare` 21/21（新增「同尺寸不同内容不再 size_mismatch」回归用例）、`Test-ScreenshotDiffAssertion` 41/41、`Test-RunFlakyComparison` 42/42。

⑥ 修复后 compare 遍 #3 stamp `20261126-203934`（TopMost 窗口）：diff 3/3 PASS，similarity 全 0.98（436671 采样像素 / 7303 差异像素，三 case 完全一致 → 差异来自窗口外圈采集边距，确定性），p50=5354ms / p95=7200ms；structured 3/3 PASS，p50=4900ms / p95=5024ms；lift=0。结论：long 桶两腿 pass_rate 均 1.0，结构化腿 p50 快 454ms、p95 快 2176ms，确定性布局下像素腿也不 flake——「structured 更高 pass_rate」在本口径下无证据支持，其价值在 z-order/遮挡无关与耗时更稳。

2026-11-29（auto-patrol，把读数固化为 git-tracked 账本 + 修一处早就变红的 smoke）：本轮按「下一步」去取 long 桶 seed 遍输出与最新 stamp 的两腿读数，发现**原始证据已全部丢失**——`.tmp/flaky-comparison/` 与 `.tmp/openeyes-ui-assertion/` 均不存在（`.tmp/` 被 gitignore，且 `Run-FlakyComparison.ps1 -Cleanup` 删 7 天前报告），三桶的 pass_rate / p50 / p95 只剩本轮之前的散文记录。三处落地：

① 新增 `scripts/lib/FlakyComparisonLedger.ps1` + `docs/evaluation/runs/flaky-comparison-ledger.jsonl`：`Run-FlakyComparison.ps1` 跑完把聚合结果 upsert 进 git-tracked 账本（键 `<bucket>|<pass>|<stamp>`，新参数 `-LedgerPath/-Bucket/-PassName/-LedgerNote/-NoLedger`）。回填 7 条历史 stamp（含 long 桶 seed 20261126-200204、compare 三次 201036/202744/203934 的失败-定位-修复完整轨迹，`source=doc-backfill`）。

② 新增 `scripts/Show-FlakyComparisonLedger.ps1`（只读）：`-Latest` 按 bucket/pass 取最新、`-Bucket long` 过滤、`-Json` 原始输出。当前 long 桶读数（即本轮「下一步」要求的两腿数字）：**compare 最新 stamp `20261126-203934`：diff pass_rate=1.0 / p50=5354ms / p95=7200ms；structured pass_rate=1.0 / p50=4900ms / p95=5024ms / lift=0**；seed 遍 `20261126-200204`：diff 1.0 / 2578 / 2677ms，structured 1.0 / 4159 / 4497ms。三桶两腿 pass_rate 全 1.0，lift 恒 0。

③ 修掉一处本轮发现的真实缺陷：ledger 的 `Read-FlakyComparisonLedger` 用 `return ,$array`，调用侧 `@()` 得到「单元素数组里套数组」，被当作一条记录回写后每写一次就多一层 `[[[` 嵌套（首版 7 条回填的首行已成 5 层嵌套）。改为返回扁平数组 + 读时拒绝 `[` 开头的行/缺 stamp 的记录，并加回归测试。同时 `tests/phase25_smoke.ps1` 自 11-27 像素化改造后一直红（仍用 1000 个随机字节当 PNG，`Image.FromFile` 抛 invalid input），改为 `System.Drawing` 生成真 PNG；runner 从 16 套件 / 338 通过 / 1 失败 变为 **16 套件 / 339 通过 / 0 失败**。

证据口径：`pwsh -File scripts/Show-FlakyComparisonLedger.ps1 -Latest`。

2026-12-05（auto-patrol，短桶 seed 遍真跑：账本首次出现 source=run 的实测记录）：按「下一步」在本机真跑一次短桶 seed 遍。环境：harness 起在 `http://localhost:18082`（`scripts/Run-HarnessWithCcx.ps1 -Port 18082`，CCX 网关 `127.0.0.1:3688` 在听；`/api/v1/health` 返回 `llm.available=true, model=codex`、`eyes_mcp.status=disabled`（本方向口径：默认 enabled=false）；目标窗口 `scripts/Start-OpenEyesBaselineTarget.ps1 -TopMost -LifetimeSeconds 2400`（hwnd 71024 / 729×599，OpenEyes `windows list` + `detect --max 20` 实测 17 个 UIA 元素）；worker 隔离在 `git clone --local` 出来的 `D:\_ach-featurun-wt-1213`（HEAD f08932d），主工作树零改动。

读数（stamp `20261205-052921`，账本键 `short|seed|20261205-052921`，`source=run`；此前 7 条记录全是 `source=doc-backfill`）：

- diff 腿（screenshot_diff）：pass_rate=1.0 / p50=p95=2700ms；`phase_counts={phase_2_seeded_baseline:1}`、`comparable_count=0`（首次 seeding 属预期），baseline PNG 28332B 落 `.tmp/openeyes-ui-assertion/baseline-png/short-001.png`。
- structured 腿（openeyes_structured）：pass_rate=1.0 / p50=p95=3047ms；`phase_counts={structured_assertion:1}`，17 个元素、3 项 check 全 PASS（window_title_contains / minimum_element_count / capture_file 28329B）。
- `pass_rate_lift=0`；**两腿 exit_code=1**，原因都不是断言失败，而是 `expected at least 1 terminal runs, got 0`。

新事实（修正旧结论）：此前 2026-11 各轮的 task 停在 `waiting_human`——那是终态，故 `terminal_run_count` 能达标；本轮 CCX 在听，codex worker 真跑单轮 > 240s（`/continue` 13:29:39 起、13:33:40 才返回），超出 `Run-FlakyComparison.ps1` 默认 `-TaskPollTimeoutSec 240` 的轮询窗，于是 `MinimumTerminalRuns=1` 断言失败、腿 exit=1；而 UI assertion 照常执行并给出读数（断言在 `MinimumTerminalRuns` 断言之前跑，见 `scripts/Run-BaselineMatrixRealWorkerSmoke.ps1:374/378` vs `:424`）。结论：**腿的 exit code 不再代表断言健康度**；下一轮要比对短桶必须显式放宽轮询窗（`-TaskPollTimeoutSec 900`）或门槛（`-MinimumTerminalRuns 0 -MinimumEvaluatedRuns 0`），否则 compare 遍拿不到 `phase_2_5_real_comparison` 样本。

账本落盘路径本轮一并修正：原在 `docs/evidence/`，而 `DocsStructureContractTest` 的 `ALLOWED_TOPIC_DIRS = {tasks, runs, archive}` 不含 `evidence` → 移到 `docs/evaluation/runs/flaky-comparison-ledger.jsonl`（runs 本就是本仓允许的 evidence 聚合面），同步 5 处引用（runner / 只读查看脚本 / ledger lib / 合同测试 / 设计文档），并在 `docs/evaluation/runs/README.md` 补「FEAT-05 Flaky Comparison Ledger」聚合入口。`scripts/Run-DocsIndexAudit.ps1` 实测 violations=[]；合同测试 `Test-FlakyComparisonLedger` 53/0、`Test-RunFlakyComparison` 42/0。

另记两条口径修正，供下轮直接用：① OpenEyes MCP 现为 **24 个 tool**（Bitable 描述里的「13 tool」已过期；openeyes 仓 commit `f9da145` 已把 13/15/19 更正为 24），且 `eyes-mcp.exe` 已在 PATH，HW-13 的 precheck 与 FEAT-04 的 worker tool 可直接对 MCP 面验证；② `eyes detect --window <hwnd> --max 20 --json` 对目标窗口稳定给出 17 个 UIA 元素，structured 腿的 `minimum_element_count` 断言可设得比 1 更严而不误报。
