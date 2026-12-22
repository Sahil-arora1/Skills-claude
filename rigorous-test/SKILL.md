---
name: rigorous-test
description: Rigorously test recent Passport work (a REPORT-xxxx ticket or a named component/folder) to minimise bug leakage. Finds changed files, lists edge-case risks, writes and runs jest/go tests, drives the real UI in Chrome against a running dev instance, and writes a pass/fail report into the ticket context file. Use when the user says "test this thoroughly", "rigorous test", "QA this ticket/component", or before merging/publishing a change.
---

# Rigorous test (frontend `ti_passport_frontend` + backend `ti_passport_backend`)

## Input
A ticket context file (`/home/sahil-1/Repos/TI/context/REPORT-xxxx.md`) OR a component/folder path. If neither is given, ask once. Never guess scope.

## Rules
- Never commit or stage. Never touch `src/dev.tsx` or `app/groups/delivery/lens_compare_handler.go`.
- RAM is tight: one jest file at a time, `--runInBand --coverage=false`, never parallel heavy jobs.
- Do not "fix" known pre-existing failures listed in the context files (only report them as pre-existing).
- No completion claim without command output. State plainly what was NOT tested.

## Steps
1. **Scope.** Read the context file/path. In each repo run `git diff <base>...HEAD --stat` (base = the sprint branch, e.g. `sprint_198`/`test_sprint_198`) plus `git status --short`. List changed files and the user-visible behaviours changed.
2. **Risk list.** Read `checklists.md` and write a concrete risk list for the changed components into the context file (section `## Test plan`). Include old/new data shapes and every behaviour the ticket says must not regress.
3. **Automated tests.**
   - Frontend: add/extend jest tests beside existing ones under `src/tests/...`, one per risk.
     `cd ti_passport_frontend && NODE_OPTIONS=--max-old-space-size=1024 npx jest <file> --runInBand --coverage=false`
     then `NODE_OPTIONS=--max-old-space-size=1536 npx tsc --noEmit -p . --skipLibCheck | grep -i <area>`, `npx eslint <touched files>`, `grep -rn "^<<<<<<<\|^>>>>>>>" src` (must print nothing).
   - Backend: add Go table tests for changed helpers/usecases.
     `cd ti_passport_backend && GOMAXPROCS=2 GOMEMLIMIT=1GiB go test ./app/<pkg>/...`
   - A new test must fail without the fix when feasible (prove it catches the bug).
4. **Browser UI test (directly on https://dev.shl.zone:6006).** Follow `ui_smoke.md`. `npm run dev:qa` reuses the user's logged-in TI QA session in Chrome (cookies on `.shl.zone`), so first ask: group check -> ask the `groupId`; passport check -> ask the `PassportAttribute`; plus any other scenario input. Build the dev.shl.zone URL from the answers, start the server, drive Chrome through the ticket's manual QA checklist and the risk list, screenshot each scenario, read console/network errors, then kill the server by PID. If no QA session is logged in, stop and ask the user to log in.
5. **Report.** Append to the context file: tests added, commands + results, UI scenarios pass/fail with screenshot paths, new vs pre-existing failures, remaining risks, not-tested list. Give the user a short summary (bullets).
