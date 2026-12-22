# Edge-case checklists (pick what applies)

## UI component (React)
- Data: empty, 1 item, exactly one page, many pages, last page with 1 row, very long text, special characters.
- Pagination/search/tabs: state kept after Save, after tab switch, after refetch; page clamps when the last row on the last page disappears; search + page + tab combined.
- Async: loading skeleton, error/API failure (4xx/5xx/400 message toast), slow response, double-click on Save, request while a previous one is in flight, unmount mid-request.
- Save/refresh: first save vs re-save (response envelope shapes differ), un-save, reopen from "Recently saved", counts/dates updated on cards.
- Disabled/restricted states: flag true/false (e.g. report generation disabled), checkbox/select-all behaviour, keyboard access.
- Props: optional props missing, old saved data (legacy filters/offsets), standard vs custom profile, inactive/missing ids (e.g. inactive job level).
- Redux/RTK: tag invalidation, cache reuse across groups/profiles, stale data after navigation.
- Layout: narrow width (~375px), no horizontal scroll, long labels truncated, i18n key missing -> default text.
- Console: no React warnings, no failed requests, no unhandled promise rejections.

## Go helper / usecase
- Empty, nil, 1, exact page size, page beyond range, offset/limit 0 or negative, duplicates.
- Upstream (nebula/HRIS/TIDM) returns already-paged vs full set; error and partial data.
- JSON field renames: both request and response; zero values vs omitted.
- Run with table tests; check ordering/rank = offset+index+1.

## Regression
- Re-run the neighbouring tests of every changed file.
- Compare failures with the pre-existing list in the context files before calling anything new.
