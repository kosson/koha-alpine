# 2026-11-04 — G8 operator handoff progress

Status: **G8 PARTIAL.** Documentation work is done; the independent tabletop walkthrough and named escalation contacts are outstanding.

## Analysis
Gaps found: `netcheck.sh` told operators to run `./stack.sh`; the help doc and README described `backup`/`restore`/`reset`/`restart` without G5–G7 controls and omitted `volumes`; README said certificates are baked into the image (false for production) and listed untested scaling (Redis/NFS) as a deployment option; `down -v` examples were unlabelled; the migration runbook predated G5–G7; no single "which procedure" entry point; no escalation text.

## Changes
- `netcheck.sh`: messages now reference `stack-alpine.sh`.
- `HELP-STACK-ALPINE-SCRIPT.md`: backup contents/GPG/Koha-stopped, restore, new `volumes` row, guarded `reset` and `restart`.
- `README.md`: DEV/production labelling, GPG backup and 48-hour policy, production TLS notice, `down -v` rehearsal-only warnings, scaling marked untested, operator documentation map linking handbook, runbook, acceptance gates, roadmap and G5/G7 records.
- `koha-version-migration-runbook.md`: safety controls 7–9 (volume identity, credentials/TLS/GPG, post-restore checks).
- New `docs/Alpine-migration/operator-handbook.md`: four-procedure decision table with evidence, pre-command checks, secrets, routine duties, rollback rules, escalation (owner names pending), known limits, 8-task tabletop script with pass criteria.
- New `tests/test_operator_docs_static.sh` (registered in `run_all_tests.sh`): no `./stack.sh` in operator files, every script command documented, README links the doc set.
- Roadmap G8 checkbox annotated.

## Validation
`bash tests/run_all_tests.sh`: 357 passed, 0 failed, 29 skipped. `git diff --check` clean. No Docker runtime changes.

## Remaining to close G8
1. Owner names escalation roles in handbook section 6.
2. A person who did not implement the migration performs the tabletop; record findings; fix; re-confirm.
3. Owner confirms open limits (feeds G9). Architecture pages remain historical (legacy banners).
