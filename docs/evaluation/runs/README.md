# Evaluation Runs

本目录是 `evaluation/` 主题下需要持续回看的 dated 执行证据主题级聚合入口，重点承接多轮任务、matrix、focused regression 与阶段性 execution record。

当前仍保持轻量聚合：只建一个 `README.md` 做入口，不搬动 root-level dated 文档本体。规则是先用这里分流和归组，再决定哪些结论需要回收到 `evaluation/README.md`、`PROGRESS.md` 或稳定基线文档。

## 命中信号

- 任务要回看某一轮真实 execution evidence，而不是重读评估主叙事
- 任务要按日期或专项批次比较多轮任务、matrix、focused verification
- 任务要确认某条 execution record 现在归哪个 evaluation 子线管理

## 最小阅读顺序

1. 先回到 `../README.md` 判断当前问题属于哪个 evaluation 子线。
2. 如果确认是在查 dated 执行证据，再看下面的分组入口。
3. 若某条结论已经稳定，不要停留在 record；回写 `../PROGRESS.md` 或对应基线文档。

## 当前分组

### Multi-round / Task-pack / Execution Closure

- `../../M01_O03_MULTI_ROUND_EXECUTION_RECORD_2026-06-15.md`
- `../../O03_ACCEPTANCE_GATE_HTTP_EXECUTION_RECORD_2026-07-21.md`
- `../../P2_BASELINE_MATRIX_REAL_WORKER_SMOKE_EXECUTION_RECORD_2026-07-21.md`
- `../../P2_BASELINE_MATRIX_REAL_WORKER_SMOKE_FOLLOWUP_EXECUTION_RECORD_2026-07-22.md`
- `../../CCX_INTEGRATION_PRECHECK_EXECUTION_RECORD_2026-07-22.md`
- `../../P2_E2E_INTEGRATION_SMOKE_EXECUTION_RECORD_2026-07-22.md`
- `../../CCX_RND_CASE_DEBUG_EXECUTION_RECORD_2026-07-25.md`
- `../../O04_LONG_TASK_CLOSURE_EXECUTION_RECORD_2026-06-15.md`
- `../../E2_CODEX_FREE_E2E_SMOKE_EXECUTION_RECORD_2026-07-29.md`

### Worker / Facade / Packet / Control-route Evidence

- `../../D01_WORKER_PRIORITY_OVERRIDE_EXECUTION_RECORD_2026-06-15.md`
- `../../D03_CHAT_FACADE_EXECUTION_RECORD_2026-06-15.md`
- `../../M02_PACKET_SCHEMA_EXECUTION_RECORD_2026-06-30.md`
- `../../M03_LEGACY_GET_CONTROL_ROUTE_EXECUTION_RECORD_2026-06-30.md`

### Current Codex Profile / Routing Evidence

- `../../CODEX_MULTI_API_PROFILE_ROUTING_EXECUTION_RECORD_2026-06-30.md`

## 使用规则

- 本目录只做主题级 evidence 聚合入口；这里的“聚合入口”职责是不替代 root-level dated 文档本体。
- 如果某条 record 已经只剩历史参考价值，再由 `evaluation/README.md` 降级分流，不在这里继续扩写解释。
- 如果后续 execution evidence 继续密集增长，可在本目录下再按批次补更细的二级索引，但先保留轻量入口。

### Long Stability / 7h+ Smoke

- `../../LONG_STABILITY_SMOKE_25200S_EXECUTION_RECORD_2026-08-02.md`

### Jev Patrol / Phase 6

- `2026-09-22-jev-bitable-fake-round-and-phase6-prototypes.md` — real Bitable fake-round hit-rate caveat and read-only cascade/heatmap prototype evidence.
- 2026-09-29-awesome-jev-ecosystem-watch.md — read-only ecosystem delta, CI-comment contract check, and non-adopted local-decision candidate evidence.
- 2026-10-08-awesome-jev-ecosystem-watch.md — ff-only advance bece57c→0839b92 (101 commits), PR #305 / PR #307 MERGED, new openclaw agent vocabulary, TetraJev promoted candidate→merged.
- 2026-10-10-awesome-jev-ecosystem-watch.md — API-only delta (18 commits; scripts/maintainer/merge-prs.sh + 6-line SKILL update; dsh-jev-plugin 4th independent sample; RSI-Jev v6.1-VL); local fetch failed (github.com:443 timeout).
- 2026-10-24-awesome-jev-ecosystem-watch.md — ff-only advance 7d8405c→ddbda70 (18 commits, SSH-over-443 route); 640→656 entries; 34 tests / 0 audit notice / zero README drift; star-fork snapshot (jev-ultrafast 23546★/1778 fork) corrected against the stale row summary; open-PR bulk-drop cluster #387/#388/#389 flagged read-only; opencode-jev-safe-compact threshold-drift evidence attached to FEAT-03 plan §11 item 4.
- 2026-10-31-awesome-jev-ecosystem-watch.md — ff-only advance ddbda70→51906421 (35 commits, SSH-over-443 route); 656→679 entries (25 added; the two Trio-Spark demo sub-entries folded into the parent entry under the new upstream family rule); 34 tests / 0 audit notice / zero README drift; weekly snapshot (awesome-jev 2515★/374 fork; jev-ultrafast 23964★/1836 fork/213 open issues with a default branch stale since 2026-09-18; typesafe-ai/skills still v0.6.2); three leads verified first-hand (s1kit per-question confidence cutoff, dsh-jev-goal-judge question/state separation, Flide exact state forking), with evidence notes attached to the scoring plan §11 and the graph plan §2.4.
- 2026-11-01-s1kit-per-question-cutoff-spike.md — offline spike on s1kit 0.2.0 (PyYAML-only, upstream suite 30 passed): calibrate keys are (provider, question), a null cutoff means always-escalate, coverage differs 20x across questions of one provider at the same target precision, and the router escalates the whole batch when any question lacks a cutoff; mapping proposal for a per-question cutoff table beside the global thresholds in JEV_CONTEXT_SCORING_PLAN §11; typesafe-ai/skills still v0.6.2; jev-ultrafast main gained one README-only commit (BU Ultrafast GA, model `bu-ultrafast`).
- 2026-11-04-jev-feat03-item4-candidate-draft.md — candidate C for FEAT-03 plan §11 item 4 drafted for sign-off: proposed wording, human/machine table structures, per-question decision table, and decision points D1-D5 with recommended defaults; offline shape experiment showing whole-batch OR sends 0/80 question-decisions to the cheap tier while per-question judging keeps the calibratable ones; correction that our code sends one question per call (so the whole-batch pathology is prospective, not current) and that item 4 was already signed off on 2026-09-21 (candidate C is a change proposal, not a missing signature); weekly snapshot (awesome-jev 2536★/373 fork/1 open PR, jev-ultrafast 24150★/1853 fork/53 issues/158 PRs with no tag or release, typesafe-ai/skills still v0.6.2 while the docs index now lists 25 cookbooks); upstream PR #232 moves jev-ultrafast to a configurable `TYPESAFE_BASE_URL`, which our `enabledDefaults()` already implements.

### FEAT-05 Flaky Comparison Ledger

- `flaky-comparison-ledger.jsonl` — FEAT-05 flaky 率对比的 git-tracked 账本，一行一条 JSON（键 `<bucket>|<pass>|<stamp>`），记录每遍两腿（`screenshot_diff` / `openeyes_structured`）的 `pass_rate`、`comparable_count`、`duration_p50_ms` / `duration_p95_ms` 与 `pass_rate_lift`。原始 report 落在 `.tmp/flaky-comparison/`，7 天后被清理，账本是唯一长期读数。查看：`pwsh -File scripts/Show-FlakyComparisonLedger.ps1 -Latest`；写入：`pwsh -File scripts/Run-FlakyComparison.ps1 -PassName seed|compare -Bucket short|medium|long`。
