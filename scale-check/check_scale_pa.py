#!/usr/bin/env python3
"""Scale + product_association_id health check runner (read-only).

Usage:
  python3 check_scale_pa.py --env US --scale S_Willingnesstolearn_Score --pa 0
  python3 check_scale_pa.py --env AU --scale S_Responsibility_Score --pa 350004764 --company ABC123

--env      US | EU | AU | UAT | QA   (DB.env ke <ENV>_HOST_RM / USERNAME_RM / PASSWORD_RM use hote hain)
--pa       product_association_id (0 = default). Default 0
--company  company_code (default: koi nahi)
--locale   language.id (default 2 = en_US)
--rows     har failed check ki max rows dikhane ki limit (default 15)

Exit code 1 agar koi ERROR check fail ho, warna 0.
Requires: pip install mysql-connector-python
"""
import argparse
import os
import re
import sys

import mysql.connector

HERE = os.path.dirname(os.path.abspath(__file__))


def load_env(path):
    kv = {}
    with open(path) as f:
        for line in f:
            m = re.match(r"\s*([A-Z_]+)\s*:\s*(.*?)\s*$", line)
            if m:
                kv[m.group(1)] = m.group(2)
    return kv


def load_checks(path):
    text = open(path).read()
    checks = []
    parts = re.split(r"^-- @check\s+", text, flags=re.M)[1:]
    for part in parts:
        header, _, body = part.partition("\n")
        f = [x.strip() for x in header.split("|", 4)] + ["", ""]
        cid, sev, title, tables, hint = f[0], f[1], f[2], f[3], f[4]
        sql = body.strip().rstrip(";").strip()
        checks.append((cid, sev.upper(), title, tables, hint, sql))
    return checks


def fmt_table(cols, rows):
    data = [[("NULL" if v is None else str(v)) for v in r] for r in rows]
    widths = [max(len(c), *(len(r[i]) for r in data)) for i, c in enumerate(cols)]
    widths = [min(w, 60) for w in widths]
    line = lambda r: "  " + " | ".join(v[:60].ljust(widths[i]) for i, v in enumerate(r))
    out = [line(cols), "  " + "-+-".join("-" * w for w in widths)]
    out += [line(r) for r in data]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--env", required=True, choices=["US", "EU", "AU", "UAT", "QA"])
    ap.add_argument("--scale", required=True, help="scale_tag, e.g. S_Willingnesstolearn_Score")
    ap.add_argument("--pa", type=int, default=0)
    ap.add_argument("--company", default=None)
    ap.add_argument("--locale", type=int, default=2)
    ap.add_argument("--rows", type=int, default=15)
    ap.add_argument("--env-file", default=os.environ.get("DB_ENV_FILE", os.path.join(HERE, "..", "DB.env")))
    ap.add_argument("--sql-file", default=os.path.join(HERE, "check_scale_pa.sql"))
    a = ap.parse_args()

    kv = load_env(a.env_file)
    conn = mysql.connector.connect(
        host=kv[a.env + "_HOST_RM"], user=kv["USERNAME_RM"], password=kv["PASSWORD_RM"],
        database="report_manager", connection_timeout=15,
    )
    cur = conn.cursor()
    cur.execute("SET SESSION TRANSACTION READ ONLY")
    cur.execute("SET @scale_tag = %s", (a.scale,))
    cur.execute("SET @pa = %s", (a.pa,))
    cur.execute("SET @company = %s", (a.company,))
    cur.execute("SET @locale = %s", (a.locale,))

    tty = sys.stdout.isatty()
    c = lambda code, t: f"\033[{code}m{t}\033[0m" if tty else t
    red, yellow, green, bold = (lambda t: c("31", t)), (lambda t: c("33", t)), (lambda t: c("32", t)), (lambda t: c("1", t))

    print(bold(f"Scale health check  |  env={a.env}  scale={a.scale}  PA={a.pa}  company={a.company}  locale={a.locale}"))
    # PA ka overall data is env mein hai ya nahi (scale se alag)
    cur.execute("SELECT (SELECT COUNT(*) FROM report_scales_cutoff WHERE product_association_id = %s),"
                " (SELECT COUNT(DISTINCT report_scale_id) FROM report_scales_cutoff WHERE product_association_id = %s),"
                " (SELECT COUNT(*) FROM narratives WHERE product_association_id = %s)", (a.pa, a.pa, a.pa))
    pa_cut, pa_scales, pa_narr = cur.fetchone()
    print(f"  PA {a.pa} data in {a.env}: {pa_cut} cutoff row(s) across {pa_scales} scale(s), {pa_narr} narrative row(s)")
    if a.pa > 0 and pa_cut == 0 and pa_narr == 0:
        print(yellow("  NOTE: is PA ka is env mein koi bhi data nahi hai (kisi scale ke liye bhi). Upload/publish hua hi nahi ho sakta."))

    results, passed, skipped = [], [], []
    scale_found = True
    for cid, sev, title, tables, hint, sql in load_checks(a.sql_file):
        if not scale_found:
            skipped.append(cid)
            continue
        if not re.match(r"(select|with)\b", sql, re.I):
            sys.exit(f"{cid}: only SELECT/WITH allowed")
        cur.execute(sql)
        cols = [d[0] for d in cur.description]
        rows = cur.fetchall()
        if rows:
            results.append((cid, sev, title, tables, hint, cols, rows))
            if cid == "C01":
                scale_found = False   # baaki checks bina scale ke bekaar, skip karo
        else:
            passed.append(cid)

    suggestions = []
    if not scale_found:
        base = re.sub(r"\.raw$", "", a.scale, flags=re.I)
        pattern = "%" + "%".join(p for p in re.split(r"[_\s]+", base) if p) + "%"
        cur.execute("SELECT id, scale_tag FROM scales WHERE scale_tag LIKE %s ORDER BY scale_tag LIMIT 10", (pattern,))
        suggestions = cur.fetchall()
    conn.close()

    errors = [r for r in results if r[1] == "ERROR"]
    warns = [r for r in results if r[1] != "ERROR"]

    print()
    if not results:
        print(green("ALL CHECKS PASSED") + f" ({len(passed)} checks)")
    else:
        print(bold("SUMMARY"))
        for cid, sev, title, tables, hint, cols, rows in errors + warns:
            tag = red("ERROR") if sev == "ERROR" else yellow("WARN ")
            print(f"  {tag} {cid}  [{tables.split(' (')[0]}]  {title}  ({len(rows)} row)")
        by_table = {}
        for cid, sev, title, tables, hint, cols, rows in results:
            by_table.setdefault(tables.split(" (")[0], []).append(f"{cid}{'!' if sev == 'ERROR' else '?'}")
        print()
        print(bold("PROBLEMS BY TABLE") + "   (! = ERROR, ? = WARN)")
        for t, ids in by_table.items():
            print(f"  {t:<24} {', '.join(ids)}")
        print(f"\n  Passed: {', '.join(passed) if passed else 'none'}")
        if skipped:
            print(yellow(f"  Skipped (scale mili hi nahi): {', '.join(skipped)}"))

    for cid, sev, title, tables, hint, cols, rows in errors + warns:
        tag = red("ERROR") if sev == "ERROR" else yellow("WARN")
        print("\n" + "=" * 78)
        print(f"{tag} {bold(cid)}  {title}")
        print(f"  Table : {tables}")
        print(f"  Fix   : {hint}")
        print(f"  Found : {len(rows)} row(s)")
        print(fmt_table(cols, rows[: a.rows]))
        if len(rows) > a.rows:
            print(f"  ... {len(rows) - a.rows} more row(s)  (--rows N se zyada dekho)")

    if not scale_found:
        print("\n" + bold("Did you mean? (similar scale_tag in scales table, aakhir mein .RAW jaise suffix check karo)"))
        print(fmt_table(["id", "scale_tag"], suggestions) if suggestions else "  (koi similar tag nahi mila)")

    print("\n" + "-" * 78)
    print(f"Result: {len(errors)} ERROR, {len(warns)} WARN, {len(passed)} passed" + (f", {len(skipped)} skipped" if skipped else ""))
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
