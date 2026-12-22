#!/usr/bin/env python3
"""Run the scale checks on several envs and diff the scale's report_scales structure against a reference env (read-only).

Usage:
  python3 compare_envs.py --scale VITDR_SCORE --pa 350004934
  python3 compare_envs.py --scale VITDR_SCORE --pa 350004934 --ref UAT --envs UAT,US,EU,AU

DB.env path: --env-file or the DB_ENV_FILE variable (default ../DB.env). Needs mysql-connector-python.
"""
import argparse
import os
import re
import sys
from collections import defaultdict

import mysql.connector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from check_scale_pa import load_checks, load_env  # noqa: E402

STRUCTURE_SQL = """
WITH ch AS (SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = %s),
par AS (SELECT DISTINCT p.* FROM report_scales p JOIN ch ON p.id = ch.parent_id),
alls AS (
  SELECT * FROM ch UNION SELECT * FROM par
  UNION SELECT x.* FROM report_scales x JOIN par ON x.scale_id IS NULL AND x.code = par.code
)
SELECT a.id, a.code, a.parent_id, pp.code, a.label_statement_id, a.description_statement_id, a.scale_id,
       (SELECT COUNT(*) FROM report_scales_cutoff c WHERE c.report_scale_id = a.id)
FROM alls a LEFT JOIN report_scales pp ON pp.id = a.parent_id
ORDER BY a.id
"""


def connect(kv, env):
    cn = mysql.connector.connect(host=kv[env + "_HOST_RM"], user=kv["USERNAME_RM"], password=kv["PASSWORD_RM"],
                                 database="report_manager", connection_timeout=15)
    cur = cn.cursor()
    cur.execute("SET SESSION TRANSACTION READ ONLY")
    return cn, cur


def has_narrative(cur, stmt, pa, locale):
    """Same rule as C07: an active narrative for the locale, for the PA or the default PA 0."""
    if stmt is None:
        return None
    cur.execute("SELECT COUNT(*) FROM narratives WHERE statement_id = %s AND locale_id = %s AND is_active = 1 "
                "AND product_association_id IN (%s, 0)", (stmt, locale, pa))
    return cur.fetchone()[0] > 0


def run_checks(cur, checks, scale, pa, company, locale):
    for name, val in (("scale_tag", scale), ("pa", pa), ("company", company), ("locale", locale)):
        cur.execute(f"SET @{name} = %s", (val,))
    res = {}
    for cid, sev, title, tables, hint, sql in checks:
        if not re.match(r"(select|with)\b", sql, re.I):
            sys.exit(f"{cid}: only SELECT/WITH allowed")
        cur.execute(sql)
        res[cid] = (sev, len(cur.fetchall()))
        if cid == "C01" and res[cid][1]:
            break  # scale missing: later checks are meaningless
    return res


def fetch_structure(cur, scale, pa, locale):
    cur.execute(STRUCTURE_SQL, (scale,))
    rows = []
    for id_, code, parent_id, parent_code, label, desc, scale_id, cutoffs in cur.fetchall():
        rows.append(dict(id=id_, code=code, parent_id=parent_id, parent_code=parent_code, label=label, desc=desc,
                         linked=scale_id is not None, cutoffs=cutoffs,
                         label_ok=has_narrative(cur, label, pa, locale), desc_ok=has_narrative(cur, desc, pa, locale)))
    return rows


def yn(v):
    return "-" if v is None else ("Y" if v else "N")


def signature(r):
    return (r["code"], r["parent_code"], r["label"], r["desc"], r["cutoffs"], r["linked"], yn(r["label_ok"]), yn(r["desc_ok"]))


def describe(sig):
    code, pcode, label, desc, cutoffs, linked, lok, dok = sig
    return (f"code={code} parent_code={pcode} label={label} desc={desc} cutoffs={cutoffs} "
            f"scale_linked={'Y' if linked else 'N'} narrative(label/desc)={lok}/{dok}")


def group(rows):
    g = defaultdict(list)
    for r in rows:
        g[signature(r)].append(r["id"])
    return g


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--scale", required=True)
    ap.add_argument("--pa", type=int, default=0)
    ap.add_argument("--company", default=None)
    ap.add_argument("--locale", type=int, default=2)
    ap.add_argument("--ref", default="UAT", help="env treated as the working one")
    ap.add_argument("--envs", default="UAT,US,EU,AU,QA")
    ap.add_argument("--env-file", default=os.environ.get("DB_ENV_FILE", os.path.join(HERE, "..", "DB.env")))
    ap.add_argument("--sql-file", default=os.path.join(HERE, "check_scale_pa.sql"))
    a = ap.parse_args()

    kv = load_env(a.env_file)
    envs = [e.strip().upper() for e in a.envs.split(",")]
    if a.ref not in envs:
        envs.insert(0, a.ref)
    checks = load_checks(a.sql_file)
    results, structs = {}, {}
    for env in envs:
        cn, cur = connect(kv, env)
        results[env] = run_checks(cur, checks, a.scale, a.pa, a.company, a.locale)
        structs[env] = fetch_structure(cur, a.scale, a.pa, a.locale)
        cn.close()

    print(f"scale={a.scale} PA={a.pa} company={a.company} locale={a.locale} ref={a.ref}\n")
    print("CHECKS  (number = rows found, . = pass, - = skipped)")
    print(f"  {'check':<6}{'sev':<7}" + "".join(f"{e:<6}" for e in envs))
    for cid, sev, *_ in checks:
        cells = [results[e].get(cid) for e in envs]
        if all(c is not None and c[1] == 0 for c in cells):
            continue
        print(f"  {cid:<6}{sev:<7}" + "".join(f"{('-' if c is None else ('.' if c[1] == 0 else c[1])):<6}" for c in cells))
    passed_all = [cid for cid, *_ in checks if all(results[e].get(cid, (0, 0))[1] == 0 for e in envs)]
    print(f"  passing everywhere: {len(passed_all)} of {len(checks)}")

    print(f"\nSTRUCTURE vs {a.ref}  (report_scales rows of the scale, its parents, and same-code strays)")
    ref = group(structs[a.ref])
    for env in envs:
        if env == a.ref:
            continue
        g = group(structs[env])
        lines = []
        for sig in sorted(set(ref) | set(g), key=str):
            n_env, n_ref = len(g.get(sig, [])), len(ref.get(sig, []))
            if n_env > n_ref:
                lines.append(f"    + only in {env} (x{n_env - n_ref}, ids {g[sig][:6]}): {describe(sig)}")
            elif n_env < n_ref:
                lines.append(f"    - missing in {env} (x{n_ref - n_env}): {describe(sig)}")
        print(f"  {env}: " + ("same as " + a.ref if not lines else ""))
        print("\n".join(lines))
    print(f"\n  {a.ref} rows:")
    for sig, ids in sorted(ref.items(), key=str):
        print(f"    x{len(ids)} ids {ids[:6]}: {describe(sig)}")


if __name__ == "__main__":
    main()
