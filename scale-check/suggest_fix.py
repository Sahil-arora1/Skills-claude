#!/usr/bin/env python3
"""Print (never run) fix SQL for one env, using a working env as the reference (read-only connection).

Usage:
  python3 suggest_fix.py --env US --scale VITDR_SCORE --pa 350004934            # ref defaults to UAT

Covers: orphan children (parent_id NULL, no cutoffs), parent whose label/description has no narrative
(repointed to the reference env's statements when they exist here), and stray duplicate parents.
The user reviews and runs the SQL themselves.
"""
import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from check_scale_pa import load_env  # noqa: E402
from compare_envs import connect, fetch_structure, has_narrative  # noqa: E402


def plan_fix(target, ref, narr_ok):
    """target/ref: rows from fetch_structure. narr_ok(stmt) -> bool for the target env. Returns (steps, notes)."""
    steps, notes = [], []
    parent_ids = {r["parent_id"] for r in target if r["parent_id"] is not None}
    holders = [r for r in target if r["linked"] and r["cutoffs"] > 0]
    if not holders:
        return steps, ["no row of this scale has cutoffs in this env, nothing to anchor a fix on"]

    orphans = [r for r in target if r["linked"] and r["parent_id"] is None and r["cutoffs"] == 0 and r["id"] not in parent_ids]
    if orphans:
        steps.append(("orphan children (C04): childless rows with parent_id NULL and 0 cutoffs",
                      [r["id"] for r in orphans], "delete"))

    real_parents = {r["parent_id"] for r in holders if r["parent_id"] is not None}
    parents = [r for r in target if r["id"] in real_parents]
    ref_parents = {r["code"]: r for r in ref if not r["linked"] and r["parent_id"] is None
                   and any(c["parent_id"] == r["id"] for c in ref)}
    for p in parents:
        bad = [(k, p[k]) for k in ("label", "desc") if p[k] is not None and not narr_ok(p[k])]
        if not bad:
            continue
        rp = ref_parents.get(p["code"])
        if rp is None:
            notes.append(f"parent {p['id']}: {bad} has no narrative here, and the reference env has no parent with code {p['code']}")
        elif (rp["label"], rp["desc"]) == (p["label"], p["desc"]):
            notes.append(f"parent {p['id']}: same statements as the reference but no narrative here; a narrative row must be inserted")
        elif all(narr_ok(s) for s in (rp["label"], rp["desc"]) if s is not None):
            steps.append((f"parent {p['id']} (C07): {bad} have no narrative; point to the reference statements",
                          [(p["id"], rp["label"], rp["desc"])], "repoint"))
        else:
            notes.append(f"parent {p['id']}: reference statements {rp['label']}/{rp['desc']} lack a narrative in this env too")

    strays = [r for r in target if not r["linked"] and r["parent_id"] is None and r["cutoffs"] == 0
              and r["id"] not in parent_ids and r["code"] in {p["code"] for p in parents}]
    if strays:
        steps.append(("stray duplicate parents: same code as a real parent, no children (optional)",
                      [r["id"] for r in strays], "delete_stray"))
    return steps, notes


def render(steps, notes, scale, env):
    tag = re.sub(r"\W", "_", scale.lower())
    out = [f"-- {scale} fix for {env}. Review, then run it yourself. Generated, not executed."]
    for title, items, kind in steps:
        out.append(f"\n-- {title}")
        if kind in ("delete", "delete_stray"):
            ids = ", ".join(map(str, items))
            out += [f"SELECT * FROM report_scales WHERE id IN ({ids});  -- preview",
                    f"CREATE TABLE report_scales_bak_{tag}_{kind} AS SELECT * FROM report_scales WHERE id IN ({ids});",
                    f"DELETE FROM report_scales WHERE id IN ({ids}) LIMIT {len(items)};"]
        else:
            for pid, label, desc in items:
                out += [f"SELECT * FROM report_scales WHERE id = {pid};  -- note the old statement ids for rollback",
                        f"UPDATE report_scales SET label_statement_id = {label}, description_statement_id = {desc}"
                        f" WHERE id = {pid} LIMIT 1;"]
    if notes:
        out += ["", "-- NOT auto-fixable:"] + [f"--   {n}" for n in notes]
    if not steps and not notes:
        out.append("-- nothing to fix: structure and narratives look fine")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--env", required=True)
    ap.add_argument("--ref", default="UAT")
    ap.add_argument("--scale", required=True)
    ap.add_argument("--pa", type=int, default=0)
    ap.add_argument("--locale", type=int, default=2)
    ap.add_argument("--env-file", default=os.environ.get("DB_ENV_FILE", os.path.join(HERE, "..", "DB.env")))
    a = ap.parse_args()
    kv = load_env(a.env_file)
    cn, cur = connect(kv, a.env.upper())
    target = fetch_structure(cur, a.scale, a.pa, a.locale)
    narr_ok = lambda s: bool(has_narrative(cur, s, a.pa, a.locale))  # noqa: E731
    rcn, rcur = connect(kv, a.ref.upper())
    ref = fetch_structure(rcur, a.scale, a.pa, a.locale)
    steps, notes = plan_fix(target, ref, narr_ok)
    print(render(steps, notes, a.scale, a.env.upper()))
    cn.close()
    rcn.close()


if __name__ == "__main__":
    main()
