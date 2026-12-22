# Browser UI test (Chrome)

## Start the app
```
cd /home/sahil-1/Repos/TI/ti_passport_frontend
npm run dev:qa > <scratchpad>/vite.log 2>&1 &   # QA proxy mode; note the PID ($!)
```
Read the URL/port from the log. Check `node_modules/spectra` is `1.198.7-dev` (a plain `npm install` reverts it; use `npm install spectra@1.198.7-dev --no-save --force`). Do not edit `src/dev.tsx`.

## Drive Chrome
Pick the first that works:
1. Claude in Chrome tools (skill `anthropic-skills:chrome-browser`), real Chrome with the user's sign-ins.
2. Built-in browser (skill `anthropic-skills:built-in-browser`).
3. Playwright script using `/usr/bin/google-chrome` (`channel: 'chrome'`), scripts kept in the scratchpad, not in the repo.

If login/SSO is needed, stop and ask the user to sign in. Never store or type credentials.

## For each scenario
Open the screen, perform the steps from the ticket's QA checklist/risk list, take a screenshot into the scratchpad, note console errors and failed network calls, record PASS/FAIL. Repeat at ~375px width for layout.

## Always clean up
`kill <PID>` of the vite server (and any child) and confirm the port is free (`ss -ltn | grep <port>`). Never leave it running.
