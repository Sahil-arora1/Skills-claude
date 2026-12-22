# Browser UI test (Chrome) - always on https://dev.shl.zone:6006

## How the session works
`npm run dev:qa` serves the app at `https://dev.shl.zone:6006` (`/etc/hosts` maps dev.shl.zone -> 127.0.0.1; self-signed cert via basicSsl) and proxies API calls to the QA backends (`tcplusqa-passport-backend`, `tcplusqa-tiprofile-backend`). `src/dev.tsx` reads the logged-in user from the browser, so the user must already be signed in to the TI QA (tcplusqa) site in the SAME Chrome. The `.shl.zone` cookies are shared with dev.shl.zone. No session = API calls fail/401: stop and ask the user to log in to TI QA, never type or store credentials.

## Ask the user first (one question at a time, skip what the ticket file already answers)
1. Check type:
   - **Group check** -> ask for the `groupId`. URL: `https://dev.shl.zone:6006/groups/<groupId>`
   - **Passport check** -> ask for the `PassportAttribute` (the passport/employee identifier, with profileId if the ticket needs it). It goes into the `/:token` route: token = base64 of `{"employeeId":"<id>","employeeIdType":"employeeId"[,"profileId":<n>]}` -> `https://dev.shl.zone:6006/<token>`
   - **People list / downloads** -> `/people/*`, `/list`, `/downloads` (ask which).
2. Anything else the scenario needs (e.g. profile/target job level, shortlist state, report-generation-disabled group >1000 members). Ask once.
3. Is a TI QA tab logged in in Chrome? If unsure, ask them to open the QA site and confirm.

## Start the app
```
cd /home/sahil-1/Repos/TI/ti_passport_frontend
npm run dev:qa > <scratchpad>/vite.log 2>&1 &   # note the PID ($!)
```
It uses `open: true`, so it may open a tab by itself. Read the URL from the log (expect https://dev.shl.zone:6006). Check `node_modules/spectra` is `1.198.7-dev` (plain `npm install` reverts it; fix: `npm install spectra@1.198.7-dev --no-save --force`). Do not edit `src/dev.tsx` or `vite.config.dev.js`.

## Drive Chrome
Pick the first that works; all tests go directly to the dev.shl.zone URL built above (not the deployed QA site):
1. Claude in Chrome tools (skill `anthropic-skills:chrome-browser`): real Chrome, reuses the user's TI QA sign-in. Preferred.
2. Built-in browser (skill `anthropic-skills:built-in-browser`): needs its own sign-in; ask the user.
3. Playwright with `/usr/bin/google-chrome` (`channel: 'chrome'`, `ignoreHTTPSErrors: true`) and a user-signed-in profile; scripts kept in the scratchpad, not in the repo.
Accept the self-signed cert warning once if shown.

## For each scenario
Open the screen, perform the steps from the ticket's QA checklist and the risk list, screenshot into the scratchpad, note console errors and failed network calls (4xx/5xx, CORS), record PASS/FAIL. Repeat at ~375px width for layout. A CORS error usually means a stale `passportBackendDomain` cookie (see comment at the top of `src/dev.tsx`).

## Always clean up
`kill <PID>` of the vite server (and children); confirm the port is free (`ss -ltn | grep 6006`). Never leave it running.
