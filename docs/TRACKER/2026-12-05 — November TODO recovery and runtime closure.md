# 2026-12-05 — November TODO recovery and runtime closure

## Context

The `phase` worktree was recovered from the user's known-good snapshot and compared with the November records restored from `origin/phase`. No file below `koha/` was modified.

## Technical work completed

- Restored the missing November G8, production-test, setup, acceptance, release-operations, and operator-handbook documentation from `origin/phase`.
- Added version-derived development image tags and source/database identity checks for Koha `v25.11.06-1`.
- Added a real `prod-runtime` target and separated development builds onto `dev-runtime`.
- Added missing Alpine runtime packages and supervision assets, including `perl-cgi-session`, `Crypt::SysRandom`, `busybox-extras`, `musl-locales`, OpenRC services, cron jobs, and run-parts entries.
- Fixed Alpine wrapper installation and sourcing of `koha-functions.sh`.
- Fixed background worker selection so `misc/workers/background_jobs_worker.pl` runs instead of the CGI administration page.
- Replaced the hardcoded RabbitMQ `guest/guest` render path with configured broker values.
- Fixed idempotent production staging of Koha manifest targets, including the OPAC/staff `htdocs` directories.
- Fixed the production packaging `PERL5LIB` and the production Compose `PERL5LIB` override.
- Ensured production mode skips runtime translation installation and enables only languages baked into the image.
- Fixed the node-builder destination and made frontend build failures fatal.
- Updated stale restart and startup tests to use the current container identity, `[run.sh] Startup complete` marker, and `.alpine-bootstrap-complete` file.
- Updated the static entrypoint test to match the current direct idempotent schema initialization path.

## Evidence

- Development image: `kosson/koha-alpine-dev:25-11-06-1`
- Production image: `kosson/koha-alpine-prod:25.11.06-1`
- Koha source tag: `v25.11.06-1`
- Koha source version: `25.11.06.000`
- Koha database version: `25.11.06.000`
- Production image ID: `sha256:bf77731fd815aa04c7cf9ceaf987ad57bea11f3dd57585164c217577e41f5dff`
- Development image runtime rebuilt and started successfully.
- Plack and background worker are running after restart.
- OPAC and staff endpoints return HTTP 200.
- Startup smoke: 7 passed, 0 failed.
- Restart integration: 4 passed, 0 failed.
- Full consolidated suite: 207 passed, 0 failed, 29 skipped.
- `git diff --check` passed after cleanup.
- No files under `koha/` are modified.

## Gates closed for this recovered checkout

- Dev image/runtime and restart validation is complete.
- Production image build is complete for the pinned `v25.11.06-1` ref.
- Worker, cron, OpenRC, locale, session, source identity, DB version, and translation-runtime regressions are covered by tests or live evidence.

## Gates that still require owner/operator action

1. **G7 production assets:** provide the real `KOHA_PROD_TLS_DIR`, `KOHA_BACKUP_ASSET_PATHS`, and an approved GPG recipient. Rehearse an encrypted production backup and restore against those real paths.
2. **G8 escalation:** name the responsible people for backup/restore failure, volume mismatch, and rollback/data-loss approval.
3. **G8 tabletop:** an operator who did not implement the migration must run the eight-item walkthrough in the operator handbook and record findings.
4. **G9 sign-off:** the service owner must approve the exact release, image digest, feature scope, limitations, maintenance window, rollback window, and production decision.

These owner/production gates cannot be truthfully closed by local code changes or the isolated development stack.
