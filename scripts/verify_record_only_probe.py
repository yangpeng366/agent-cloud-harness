#!/usr/bin/env python3
"""record_only 单任务验收探针的只读校验器。

回答四个问题（缺一即 FAIL）：
  1. initialize 不超时   —— app-server 的 initialize 请求收到了响应，且本轮无 provider_error；
  2. token_usage > 0     —— 执行侧 provider 自报 token（codex app-server 的 thread/tokenUsage/updated）；
  3. 有 judgment_*       —— record_only 旁路判定落了真实判定 token（不是 0 冒充消耗）；
  4. completed 轮未被判 failed —— 没有出现「worker X failed: completed」这种把成功轮判失败的摘要，
     且该任务只跑了一轮（没有因误判触发的同 worker 重跑）。

数据来源（只读，不写库）：
  - artifacts.metadata_json   : provider_run_dir / provider_event_log_path / execution_status
  - agent_runs.metadata_json  : worker_metadata.provider_token_usage
  - decisions.metadata_json   : judgment_input_tokens / judgment_output_tokens
  - harness.out.log           : [Recovery] 段落（判定是否触发误判重跑）

用法：
  python scripts/verify_record_only_probe.py --db <a.db> --task-id <task_xxx> --log <harness.out.log>
  python scripts/verify_record_only_probe.py --db <a.db> --log <harness.out.log>   # 库里只有一个任务时可不传 --task-id

退出码：0 = 全部通过；1 = 有检查项失败；2 = 参数/读库错误。
"""

import argparse
import json
import os
import sqlite3
import sys


def _int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def _load_json(raw):
    try:
        return json.loads(raw or "{}")
    except (TypeError, ValueError):
        return {}


def _load_tasks(conn, task_id):
    if task_id:
        rows = conn.execute(
            "SELECT id, title, status FROM tasks WHERE id = ?", (task_id,)
        ).fetchall()
    else:
        rows = conn.execute("SELECT id, title, status FROM tasks").fetchall()
    return rows


def _collect_artifacts(conn, task_id):
    rows = conn.execute(
        "SELECT id, created_at, metadata_json FROM artifacts WHERE task_id = ? ORDER BY created_at ASC",
        (task_id,),
    ).fetchall()
    artifacts = []
    for art_id, created_at, raw in rows:
        meta = _load_json(raw)
        artifacts.append(
            {
                "artifact_id": art_id,
                "created_at": created_at,
                "execution_status": meta.get("execution_status"),
                "provider_turn_status": meta.get("provider_turn_status"),
                "provider_error": meta.get("provider_error"),
                "provider_run_dir": meta.get("provider_run_dir"),
                "provider_event_log_path": meta.get("provider_event_log_path"),
                "output_chars": len(meta.get("output_text") or ""),
                "output_text": meta.get("output_text") or "",
            }
        )
    return artifacts


def _collect_worker_runs(conn, task_id):
    rows = conn.execute(
        "SELECT id, status, started_at, ended_at, metadata_json FROM agent_runs "
        "WHERE task_id = ? ORDER BY started_at ASC",
        (task_id,),
    ).fetchall()
    runs = []
    for run_id, status, started_at, ended_at, raw in rows:
        meta = _load_json(raw)
        worker_md = meta.get("worker_metadata") or {}
        usage = worker_md.get("provider_token_usage") or {}
        runs.append(
            {
                "run_id": run_id,
                "status": status,
                "started_at": started_at,
                "ended_at": ended_at,
                "execution_status": worker_md.get("execution_status"),
                "provider_turn_status": worker_md.get("provider_turn_status"),
                "provider_error": worker_md.get("provider_error"),
                "token_usage_total": _int(usage.get("total_tokens")),
                "token_usage_input": _int(usage.get("input_tokens")),
                "token_usage_cached_input": _int(usage.get("cached_input_tokens")),
                "token_usage_output": _int(usage.get("output_tokens")),
            }
        )
    return runs


def _collect_judgment(conn, task_id):
    rows = conn.execute(
        "SELECT id, created_at, decision_type, metadata_json FROM decisions "
        "WHERE task_id = ? AND decision_type LIKE '%\\_judgment' ESCAPE '\\' ORDER BY created_at ASC",
        (task_id,),
    ).fetchall()
    stages = {}
    for dec_id, created_at, decision_type, raw in rows:
        meta = _load_json(raw)
        stage = meta.get("judgment_stage") or decision_type.replace("_judgment", "")
        stages[stage] = {
            "decision_id": dec_id,
            "input_tokens": _int(meta.get("judgment_input_tokens")),
            "output_tokens": _int(meta.get("judgment_output_tokens")),
            "cached_tokens": _int(meta.get("judgment_cached_tokens")),
            "usage_source": meta.get("judgment_usage_source"),
        }
    return stages


def _check_initialize(artifacts, runs):
    """initialize 必须拿到响应，且本轮没有 provider_error。"""
    notes = []
    ok = False
    for run in runs:
        if run["provider_error"]:
            notes.append("run %s provider_error=%s" % (run["run_id"], run["provider_error"][:120]))
            continue
        if (run["provider_turn_status"] or "") not in ("completed", "complete", "success", "succeeded"):
            notes.append("run %s provider_turn_status=%s" % (run["run_id"], run["provider_turn_status"]))
            continue
        ok = True
    for art in artifacts:
        path = art.get("provider_event_log_path")
        if not path or not os.path.isfile(path):
            continue
        sent = False
        answered = False
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            for raw_line in handle:
                raw_line = raw_line.strip()
                if not raw_line:
                    continue
                # 外层是 {"direction": "...", "line": "<内层 JSON 字符串>"}，内层引号是转义的；
                # 直接拿整行做子串匹配会漏判，必须先解一层。
                envelope = _load_json(raw_line)
                direction = envelope.get("direction")
                inner = envelope.get("line") or ""
                if direction == "harness_send" and '"method":"initialize"' in inner:
                    sent = True
                if direction == "provider_recv":
                    response = _load_json(inner)
                    if response.get("id") == 1 and "result" in response:
                        answered = True
        notes.append(
            "events %s initialize_sent=%s initialize_answered=%s"
            % (os.path.basename(path), sent, answered)
        )
        if sent and answered:
            ok = True
    return ok, notes


def _check_log_misjudgment(log_path, task_id, worker):
    """completed 轮不得被判 failed：查日志里有没有把成功轮写成失败摘要的 [Recovery] 段。"""
    notes = []
    offending = []
    if not log_path or not os.path.isfile(log_path):
        return False, ["harness log not found: %s" % log_path], []
    with open(log_path, "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if task_id not in line:
                continue
            if "[Recovery]" not in line:
                continue
            notes.append(line.strip()[:200])
            if "failed: completed" in line:
                offending.append(line.strip()[:200])
    return (not offending), notes, offending


def main():
    parser = argparse.ArgumentParser(description="record_only 单任务验收探针校验器（只读）")
    parser.add_argument("--db", required=True, help="harness SQLite 路径")
    parser.add_argument("--task-id", default="", help="任务 id；缺省时取库中全部任务")
    parser.add_argument("--log", default="", help="harness.out.log 路径")
    parser.add_argument("--worker", default="", help="被 pin 的 worker id（用于日志判定）")
    parser.add_argument("--json", action="store_true", help="输出 JSON")
    args = parser.parse_args()

    if not os.path.isfile(args.db):
        print("[FAIL] db not found: %s" % args.db)
        return 2

    conn = sqlite3.connect("file:%s?mode=ro" % args.db.replace("\\", "/"), uri=True)
    try:
        tasks = _load_tasks(conn, args.task_id)
        if not tasks:
            print("[FAIL] no task found in db")
            return 2
        results = []
        all_passed = True
        for task_id, title, status in tasks:
            artifacts = _collect_artifacts(conn, task_id)
            runs = _collect_worker_runs(conn, task_id)
            stages = _collect_judgment(conn, task_id)

            init_ok, init_notes = _check_initialize(artifacts, runs)
            exec_total = max((r["token_usage_total"] for r in runs), default=0)
            token_ok = exec_total > 0
            judgment_in = sum(s["input_tokens"] for s in stages.values())
            judgment_out = sum(s["output_tokens"] for s in stages.values())
            judgment_ok = bool(stages) and (judgment_in + judgment_out) > 0

            worker = args.worker
            if not worker:
                for art in artifacts:
                    pass
            log_ok, log_notes, offending = _check_log_misjudgment(
                args.log, task_id, worker
            )
            # 没有误判摘要，且只跑了一轮（误判重跑会多出 agent_run）
            single_round_ok = len(runs) <= 1
            completed_status_ok = all(
                (a.get("execution_status") or "") in ("completed", "complete", "success", "succeeded", "")
                for a in artifacts
            )
            not_failed_ok = log_ok and single_round_ok and completed_status_ok

            checks = {
                "initialize_not_timeout": init_ok,
                "token_usage_positive": token_ok,
                "judgment_present": judgment_ok,
                "completed_round_not_judged_failed": not_failed_ok,
            }
            passed = all(checks.values())
            all_passed = all_passed and passed
            results.append(
                {
                    "task_id": task_id,
                    "title": title,
                    "task_status": status,
                    "passed": passed,
                    "checks": checks,
                    "exec_token_total": exec_total,
                    "exec_token_input": max((r["token_usage_input"] for r in runs), default=0),
                    "exec_token_cached_input": max((r["token_usage_cached_input"] for r in runs), default=0),
                    "exec_token_output": max((r["token_usage_output"] for r in runs), default=0),
                    "judgment_input": judgment_in,
                    "judgment_output": judgment_out,
                    "judgment_stages": sorted(stages.keys()),
                    "agent_run_count": len(runs),
                    "artifact_count": len(artifacts),
                    "init_notes": init_notes,
                    "recovery_notes": log_notes,
                    "offending_recovery_lines": offending,
                }
            )
    finally:
        conn.close()

    if args.json:
        print(json.dumps({"passed": all_passed, "results": results}, ensure_ascii=False, indent=2))
    else:
        for res in results:
            print("task %s (%s) -> %s" % (res["task_id"], res["title"], "PASS" if res["passed"] else "FAIL"))
            for name, ok in res["checks"].items():
                print("  [%s] %s" % ("PASS" if ok else "FAIL", name))
            print(
                "  exec_token total=%s (input=%s cached_input=%s output=%s) / judgment in=%s out=%s stages=%s"
                % (
                    res["exec_token_total"],
                    res["exec_token_input"],
                    res["exec_token_cached_input"],
                    res["exec_token_output"],
                    res["judgment_input"],
                    res["judgment_output"],
                    ",".join(res["judgment_stages"]) or "-",
                )
            )
            print("  agent_runs=%s artifacts=%s" % (res["agent_run_count"], res["artifact_count"]))
            for note in res["init_notes"]:
                print("  init: %s" % note)
            for note in res["offending_recovery_lines"]:
                print("  offending: %s" % note)
        print("overall: %s" % ("PASS" if all_passed else "FAIL"))
    return 0 if all_passed else 1


if __name__ == "__main__":
    sys.exit(main())
