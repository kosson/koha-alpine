# 2026-12-06 — Recovery snapshot code fixes and November TODO closure

## Scope and recovery baseline

This entry records the concrete code changes recovered and validated after restoring the project from the known-good November snapshot.

- Recovery baseline: `50ae197` (`Milestone November - prod`)
- Resulting recovery commit: `9916731b8356544d0b3083041b8636a93cd9e7cc`
- Commit subject: `Restore working project from November milestone snapshot`
- Local branch: `phase` / recovery branch `phase-recovered`
- Net change against the milestone: 111 files, 2,367 insertions, 2,795 deletions
- No file below `koha/` was changed as part of the recovery fixes.

The original merge history and pre-recovery work remain available through the backup branch/tag created during the recovery attempt. The December work intentionally treats the November milestone as the clean functional baseline and reapplies the isolated fixes required by the local runtime and tests.

The commit is a snapshot restoration, not a clean feature-only patch. It also restored older environment, documentation, test, file-mode, and OpenSearch configuration states present in the ZIP overlay. Those side effects are recorded below so they are not mistaken for intentional production hardening.

### Snapshot side effects requiring review

- `.env` and `env/.env` are present in commit `9916731` as tracked files. Production operation must keep real secrets in an ignored/external env file and must not treat these recovered files as credential authority.
- `env/defaults.env` and `files-alpine/templates/defaults.env` were restored from the snapshot.
- `docs/architecture/*`, older TRACKER entries, README/help pages, and migration notes were restored or rewritten by the snapshot overlay.
- Several OpenSearch configuration files changed executable mode from `100644` to `100755` in the recovery commit. They do not need executable permissions and should be normalized in a later permission-cleanup commit.
- `tests/test_run_sh_static.sh` was changed from mode `100644` to `100755`.
- The restored baseline removes some newer Phase F/release files that existed in the previously merged branch. The missing November records were reintroduced selectively after the recovery, while the final acceptance status remains governed by the authoritative gate documents.

---

## 1. Git and recovery context

### What was wrong

- `origin/phase` was 26 commits ahead of the original local branch when the earlier merge attempt began.
- The merge brought a very large production-era refactor into a development snapshot with different runtime assumptions.
- A ZIP copy contained the previously working project state, while the merged branch introduced regressions across startup, database, worker, image versioning, tests, and documentation.

### What was restored

- The known-good milestone commit `50ae197` was selected as the recovery base.
- The ZIP-derived working snapshot was overlaid onto a recovery branch.
- The completed recovery was pushed as commit `9916731` to `origin/phase` and `origin/phase-recovered`.

---

## 2. Koha image identity and source/database alignment

### Files changed

- `docker-compose-alpinekoha.yml`
- `docker-compose.prod.yml`
- `stack-alpine.sh`
- `README.md`

### Problem isolated

The development image was labelled `kosson/koha-alpine:26.11`, but the effective runtime source was the bind-mounted Koha checkout at `v25.11.06-1`, and the database version was `25.1106000`.

The label therefore described neither the effective source nor the database schema. The baked source inside a development image is hidden by the host bind mount, while the image-provided CPAN layer remains active.

### Fixes applied

- Development Compose now explicitly builds the `dev-runtime` Docker target.
- The generic `26.11` development tag was replaced with a version-derived tag:
  - `KOHA_ALPINE_IMAGE_TAG`
  - default development identity: `kosson/koha-alpine-dev:<release-slug>`
  - active identity for this work: `kosson/koha-alpine-dev:25-11-06-1`
- Production Compose continues to build `prod-runtime` with an explicit fetched Koha ref.
- `stack-alpine.sh configure_koha_mode()` now derives and exports the development image tag from `KOHA_RELEASE_VERSION`.
- Added `verify_dev_koha_source_identity()`:
  - reads `Koha.pm`'s `$VERSION`;
  - reads the exact tag for `HEAD`;
  - compares the checkout tag with `KOHA_GIT_TAG` when clone mode is `tag`;
  - stops startup instead of running a mismatched source silently.
- Added `verify_database_koha_version()` for `--no-fresh-db` and `restart` paths:
  - reads the DB `systempreferences.Version` value;
  - compares it to the source version after removing formatting dots;
  - blocks startup when source and database versions differ.
- Fresh reset paths deliberately skip the version comparison because the old database is being destroyed.
- The version checks were added to start, restart, restore, and build flows so all development entry points use the same identity policy.

### Verified identities

- Source tag: `v25.11.06-1`
- Source version: `25.11.06.000`
- Database version: `25.1106000`
- Development image: `kosson/koha-alpine-dev:25-11-06-1`
- Production image: `kosson/koha-alpine-prod:25.11.06-1`

---

## 3. MariaDB application credential synchronization

### Files changed

- `stack-alpine.sh`

### Problem isolated

The host-side root readiness check succeeded, but the Koha container repeatedly failed to connect as `koha_kohadev`. The MariaDB container was healthy because root authentication worked.

The persisted MariaDB volume retained a stale `koha_kohadev@%` password. `MYSQL_PASSWORD` is consumed only while MariaDB initializes an empty volume; changing `KOHA_DB_PASSWORD` in `env/.env` does not rotate an existing database account.

`reset_database()` dropped and recreated the database but previously only issued `GRANT ALL PRIVILEGES`; it did not synchronize the user password.

### Fixes applied

- Added initial and reload-time reads for `KOHA_DB_PASSWORD` in `stack-alpine.sh`.
- Reworked `reset_database()` to:
  - escape the configured application password for the SQL statement;
  - `CREATE USER IF NOT EXISTS` for `${DB_USER}@%`;
  - `ALTER USER ... IDENTIFIED BY` the configured `KOHA_DB_PASSWORD` every time the DB is recreated;
  - grant privileges on the newly created database;
  - flush privileges.
- Root authentication is now passed through `MYSQL_PWD` instead of command-line password arguments for readiness and account synchronization.
- `wait_db_ready()` now distinguishes:
  - a server that is still starting;
  - a healthy server whose configured root credential is rejected.
- The latter case now reports the persisted-volume password mismatch immediately instead of waiting the full 60 seconds.

### Verification

- Configured `koha_kohadev` credential authenticated and returned `1`.
- Fresh schema initialization completed.
- `koha_kohadev` contained 290 tables after bootstrap.
- Staff and OPAC language preferences were readable through the Koha account.
- OPAC and staff interfaces returned HTTP 200.

---

## 4. Translation bootstrap, readiness, and locale handling

### Files changed

- `Dockerfile-Alpine`
- `files-alpine/run.sh`
- `files-alpine/lib/run-sh-alpine.sh`
- `stack-alpine.sh`
- language-related tests

### Problems isolated

Several independent predicates were invalid:

1. `wait_translation_runtime()` checked `/ktd_ready`, but this Alpine entrypoint never creates that marker.
2. The real marker is `/kohadevbox/koha/.alpine-bootstrap-complete`.
3. The wait loop required `sudo koha-shell`, but this Alpine image does not provide `koha-shell` at the expected command boundary.
4. `Locale::PO` existed in `/opt/koha-perl`, but the login/perl path used during translation omitted `/opt/koha-perl/lib/perl5`.
5. `sync_l10n()` existed but was not called from the active entrypoint in the recovered snapshot.
6. The old helper used the stale `${BUILD_DIR}/koha/...` layout instead of the current `${KOHA_PATH}`/`${KOHADEVBOX}` source path.
7. The translation repository could become owned by a numeric container UID, causing host-side `git fetch` and `.git/FETCH_HEAD` permission failures.

### Fixes applied

- `stack-alpine.sh ensure_translation_catalog()` now prepares `koha-l10n` on the host before the container starts in development mode.
- The catalog branch selection follows `KOHA_IMAGE`; the active source uses `main`.
- Host Git commands use `git -c safe.directory=<po_dir>` for the mounted catalog.
- If `git fetch` is blocked by ownership, the script verifies required language files and reuses a complete read-only catalog instead of failing.
- The runtime helper no longer recursively `chown` the host-mounted `po` directory.
- `run.sh` invokes `sync_l10n` after the helper library and `KOHA_PATH` are initialized.
- `sync_l10n()` uses the current Koha source root and reports clone/fetch/checkout failures explicitly.
- `run.sh` removes the bootstrap marker at process start, so a stale marker cannot declare a newly recreated container ready.
- `run.sh` touches the marker only after services are started.
- `wait_translation_runtime()` now validates each real prerequisite and reports the exact blockers:
  - translator executable;
  - `misc/translator/po`;
  - `.alpine-bootstrap-complete`;
  - instance config directory;
  - instance Unix user;
  - `Locale::PO` under `/opt/koha-perl/lib/perl5`.
- Progress is logged every 15 attempts, with container logs on timeout.
- Translation installation now includes `/opt/koha-perl/lib/perl5` in `PERL5LIB`.
- Cache clearing is performed directly with `perl misc/bin/clear_cache.pl`; it no longer depends on `koha-shell`.
- Alpine runtime includes `musl-locales` and `musl-locales-lang`.

### Production-specific behavior

Runtime translation installation is disabled for immutable production images:

- existing baked language trees are detected;
- missing requested languages produce a warning and are not installed at runtime;
- the language preferences are reduced to English plus the languages actually baked into the image;
- a rebuild is required to add another production language.

### Verification

Requested languages were present in the OPAC and staff trees:

- `es-ES`
- `ro-RO`
- `ca-ES`
- `hu-HU`
- `de-DE`

A preserving restart completed in 22 seconds and applied the language system preferences without the previous 1,400-second timeout.

---

## 5. Background worker watchdog loop

### Files changed

- `files-alpine/scripts/koha-worker`
- `files-alpine/run.sh`
- `files-alpine/lib/run-sh-alpine.sh`
- `tests/test_phase4_koha_worker_rewrite.sh`

### Problem isolated

The worker launcher searched several obsolete paths, then fell through to `admin/background_jobs.pl`. That file is a CGI page, not a daemon. It rendered a full HTML login page into `worker.log`, exited successfully, and left the watchdog with a stale PID. The watchdog then repeated `koha-worker is down; restarting...` every 30 seconds.

The wrapper also passed `--instance`, which is not supported by Koha's `background_jobs_worker.pl`; the daemon accepts `--queue` and `--max-processes`.

### Fixes applied

- Added `misc/workers/background_jobs_worker.pl` as the first supported daemon path.
- Removed the `admin/background_jobs.pl` CGI fallback.
- Removed `--instance` from the worker command.
- Starts both `default` and `long_tasks` queues.
- Runs under the instance Unix user.
- Supplies `KOHA_CONF`, `KOHA_HOME`, `GIT_INSTALL=1`, and the complete `PERL5LIB`.
- Status checks use PID liveness plus a precise `background_jobs_worker.pl` process match.
- Stop logic uses the same precise process match.
- A missing real worker now reports that the worker is unavailable; it is not represented by a fake PID.
- Added regression checks that the 25.11 worker path is present and that the CGI path is forbidden.

### RabbitMQ configuration fix

`run.sh` hardcoded message broker values as `guest/guest` and `koha_${KOHASITE}` during `koha-conf.xml` rendering, even though Compose configured RabbitMQ with `KOHA_RABBITMQ_*` values.

The entrypoint now reads and renders:

- `MESSAGE_BROKER_HOST`
- `MESSAGE_BROKER_PORT`
- `MESSAGE_BROKER_USER`
- `MESSAGE_BROKER_PASS`
- `MESSAGE_BROKER_VHOST`

The generated configuration was verified as `rabbitmq:61613`, user `koha`, vhost `koha_kohadev`, with the password redacted in diagnostics.

### Verification

- Worker remained alive for multiple watchdog intervals.
- Watchdog restart count was zero after the repair.
- Plack and worker both reported running.
- RabbitMQ reported its STOMP listener on 61613.
- Worker test: 14 passed, 0 failed, 2 image-dependent skips.

---

## 6. Plack, shared functions, OpenRC, cron, and service wiring

### Files changed

- `Dockerfile-Alpine`
- `files-alpine/scripts/koha-create`
- `files-alpine/scripts/koha-plack`
- `files-alpine/scripts/koha-worker`
- `files-alpine/scripts/koha-functions.sh`
- `files-alpine/openrc/*`
- `files-alpine/cron/*`

### Problems isolated

- The Alpine override for `koha-functions.sh` expected an upstream helper at `/usr/share/koha/bin/koha-functions.sh`, but the Dockerfile did not stage it.
- Sourcing the override therefore terminated all Plack/worker start and enable calls.
- The recovered Dockerfile omitted Phase 4/5 installation of Alpine lifecycle wrappers, OpenRC scripts, cron scripts, and `busybox-extras`.
- `koha-create`, `koha-plack`, and `koha-worker` did not consistently source the Alpine shared helper first.

### Fixes applied

- Staged upstream `koha/debian/scripts/koha-functions.sh` at `/usr/share/koha/bin/koha-functions.sh`.
- Installed Alpine-owned overrides into `/usr/sbin`:
  - `koha-create`
  - `koha-plack`
  - `koha-worker`
  - `koha-functions.sh`
- Installed OpenRC services for Plack, worker, and Apache.
- Installed Alpine periodic scripts for hourly, daily, and monthly maintenance.
- Added `busybox-extras` for Alpine `start-stop-daemon` compatibility.
- Added the `run-parts` entries to `/etc/crontabs/root`.
- Added the source statement for `/usr/sbin/koha-functions.sh` to the three lifecycle wrappers.
- Prepared `/var/log/koha/${instance}` and the Z39.50 log before `create_superlibrarian.pl`, eliminating its permission-denied startup warning.

### Verification

Phase 4 and Phase 5 static guardrails all passed after the wiring restoration. The runtime image starts Plack and worker and keeps the watchdog loop stable.

---

## 7. Dockerfile and multistage construction

### File changed

- `Dockerfile-Alpine`

### Problems isolated

- The default final stage was `prod-runtime`, so a normal development build attempted production fetch with an empty `KOHA_GIT_REF`.
- The node builder copied Koha into `/kohadevbox` without creating the parent and then continued after build failure.
- Required runtime packages were missing or not in the final Perl load path.
- The production packaging script could not load `Modern::Perl` because build-time `PERL5LIB` was absent.
- The final production stage inherited pre-created system directories, causing non-idempotent staging errors.
- `Crypt::SysRandom` was not copied into the final runtime module tree, causing CGI session creation to fail and HTTP 500 responses.

### Fixes applied

- Added explicit stages:
  - `dev-runtime` for host bind-mounted development;
  - `prod-runtime` for fetched, immutable source.
- Added explicit `target: dev-runtime` to the base Compose Koha service.
- Production overlay selects `prod-runtime` and supplies:
  - `KOHA_GIT_URL`;
  - `KOHA_GIT_REF`;
  - `KOHA_GIT_DEPTH`;
  - `KOHA_VERSION`.
- Node builder now:
  - requires `koha/package.json`;
  - creates `/kohadevbox`;
  - copies the Koha source;
  - runs `yarn install --frozen-lockfile`;
  - runs `yarn build`;
  - copies generated templates;
  - fails the image build on frontend errors instead of suppressing them.
- Added runtime package dependencies:
  - `perl-cgi-session`;
  - `busybox-extras`;
  - `musl-locales` / `musl-locales-lang`;
  - `openrc`;
  - `git`.
- `Crypt::SysRandom` is installed in the final image using temporary `build-base` and `perl-dev` packages, then the temporary virtual package is removed.
- The production packaging invocation now supplies `/opt/koha-perl/lib/perl5` in `PERL5LIB`.
- Production Compose overrides `PERL5LIB` so `env/.env` cannot hide the image CPAN library.
- The image copies and executes the project staging/helper scripts and installs OpenRC/cron/service assets before runtime.

### Verified image build

Production image at build time:

- tag: `kosson/koha-alpine-prod:25.11.06-1`
- ID observed when built: `sha256:bf77731fd815aa04c7cf9ceaf987ad57bea11f3dd57585164c217577e41f5dff`
- OCI version label: `25.11.06-1`

This is historical build evidence from the validation run. The tag may not remain in the current Docker daemon after later cleanup/rebuild activity; it should be rebuilt or pulled before a production rehearsal.

Development image:

- tag: `kosson/koha-alpine-dev:25-11-06-1`

Both interfaces returned HTTP 200 after recreation from the rebuilt development image.

---

## 8. Build-time package staging

### Files changed

- `scripts/build-alpine-package.sh`

### Problem isolated

The production packaging script first parsed `koha-common.install`, whose two `unavailable.html` entries target:

- `/usr/share/koha/intranet/htdocs`
- `/usr/share/koha/opac/htdocs`

If those directories did not already exist, the script interpreted the destinations as files and created files named `htdocs`. The later `make_path()` step then failed with `File exists`.

Other repeated `make_path()` calls could also fail when base-image staging had already created targets.

### Fixes applied

- Pre-create OPAC and staff `htdocs` directories before processing the Debian install manifest.
- Guard later `make_path()` calls with `unless -d`.
- Keep manifest processing and final template staging deterministic when executed against an already populated base image.

### Verification

The production image advanced beyond frontend build and completed staging successfully. CSS, JS, and Redocly API bundle generation also completed before packaging.

---

## 9. OpenSearch from-zero bootstrap

### Files changed

- `OpenSearch-3.6/raise-from-ground-up.sh`
- `OpenSearch-3.6/initial_api_calls.sh`
- `OpenSearch-3.6/docker-compose.yml`
- `OpenSearch-3.6/assets/opensearch/config/os01/opensearch-security/internal_users.yml`
- OpenSearch documentation and certificate helper notes

### Problems isolated

- Docker health and cluster yellow did not prove Security API/admin auth readiness.
- `initial_api_calls.sh` printed HTTP 500 for the admin update but still exited successfully because the helper did not inspect the HTTP status.
- The bootstrap waited for 401/503 without identifying `.opendistro_security` or `INTERNALUSERS` lag.
- Dashboards was started without HTTP readiness validation.
- Yellow cluster status was accepted as final success.

### Fixes applied

- Added timestamped logs with elapsed runtime to every startup step.
- Added state transition reporting for:
  - container health;
  - admin auth HTTP code;
  - Dashboards HTTP code;
  - cluster health status.
- Added 15-second progress reports for health, auth, and green allocation waits.
- Added full debug snapshots containing:
  - all container states/restart counts;
  - recent Security/startup errors from all nodes;
  - certificate-auth cluster health;
  - Security API response;
  - password-auth cluster health;
  - security index state;
  - node list.
- `initial_api_calls.sh` now:
  - waits for yellow/green cluster state and Security API readiness;
  - captures curl HTTP status;
  - fails on persistent 4xx/5xx;
  - retries transient 5xx/timeouts;
  - no longer reports success after a failed API call.
- Added three consecutive HTTP 200 admin probes before declaring auth stable.
- Added Dashboards readiness monitoring (`000` to `503` to `200/302`).
- Added a dedicated green-cluster gate:
  - timeout 300 seconds;
  - logs active, unassigned, initializing, relocating shards and pending tasks;
  - prints `_cat/shards` and allocation explanation on timeout;
  - refuses success unless cluster status is green.

### Verification

The clean bootstrap observed the expected transient sequence:

- Security auth `503` while uninitialized;
- then `401` for stale/unfinished admin state;
- live Security API updates returned 200;
- three consecutive admin HTTP 200 probes;
- Dashboards `000 -> 503 -> 302`;
- cluster status green with five nodes.

A later clean verification reached green with zero unassigned shards and 100% active shards.

---

## 10. Startup, test, and documentation corrections

### Files changed

- `tests/test_alpine_startup_smoke.sh`
- `tests/test_restart_integration.sh`
- `tests/test_run_sh_static.sh`
- `tests/test_phase4_koha_worker_rewrite.sh`
- `tests/test_phase5_supervision.sh` inputs
- `README.md`
- `HELP-STACK-ALPINE-SCRIPT.md`
- restored November TRACKER and migration records

### Fixes applied

- Startup smoke test uses `/kohadevbox/koha/.alpine-bootstrap-complete` instead of obsolete `/ktd_ready`.
- Restart test finds the Koha container through `docker compose ps -q koha` instead of assuming the old generated container name.
- Restart success is detected from the current `[run.sh] Startup complete - OPAC on...` marker.
- Static `run.sh` tests now validate the actual idempotent direct schema flow rather than the removed `do_all_you_can_do.pl`/`USE_EXISTING_DB_FLAG` path.
- Worker test accepts runtime installation through bind-mounted `run.sh` and asserts the correct worker path/CGI exclusion.
- Operator docs were updated for the version-derived development image.
- Missing late-October and November evidence documents were restored from `origin/phase`.

---

## 11. Regression and acceptance evidence

### Focused tests

- `tests/test_stack_sh_static.sh`: 15 passed, 0 failed.
- `tests/test_phase4_koha_worker_rewrite.sh`: 14 passed, 0 failed, 2 image-dependent skips.
- `tests/test_run_sh_static.sh`: 10 passed, 0 failed.
- `tests/test_alpine_startup_smoke.sh`: 7 passed, 0 failed.
- `tests/test_restart_integration.sh`: 4 passed, 0 failed.

### Docker/OpenSearch runtime

- Development image rebuilt.
- Production image rebuilt.
- OpenSearch cluster reached green with five nodes.
- OpenSearch admin auth integration passed.
- `Crypt::SysRandom` loads successfully in the runtime.
- Plack and worker status commands report running.
- Watchdog restart count remained zero after the worker fix.
- OPAC and staff endpoints return HTTP 200.

### Full suite

The consolidated repository suite completed with:

- 207 passed
- 0 failed
- 29 skipped

`git diff --check` passed after removing two trailing-space entries in `OpenSearch-3.6/docker-compose.yml`.

---

## 12. Remaining non-code gates

The November documents still correctly classify these as owner/operator work rather than software defects:

### G7 production assets

Still required:

- actual `KOHA_PROD_TLS_DIR`;
- complete `KOHA_BACKUP_ASSET_PATHS`;
- approved `KOHA_BACKUP_GPG_RECIPIENT`;
- encrypted production backup/restore rehearsal using those real paths;
- separately stored decryption key.

### G8 operator handoff

Still required:

- named escalation contacts for backup/restore failure;
- named contact for volume identity mismatch;
- explicit approval owner for rollback or data-loss decisions;
- independent operator tabletop using the handbook;
- record of walkthrough findings and any corrections.

### G9 final sign-off

Still required:

- owner approval of tested release and image digest;
- accepted feature scope and known limitations;
- approved migration/restore evidence;
- approved maintenance and rollback windows;
- final production decision.

---

## 13. OpenSearch per-node image duplication cleanup

### Historical context

This was already analyzed in `docs/TRACKER/2026-05-20 — Single shared OpenSearch image for all cluster nodes.md`.

The older Compose configuration gave every OpenSearch service an identical `build:` stanza. Compose therefore created service-named images such as `opensearch-36-os01:latest` through `opensearch-36-os05:latest`.

The intended architecture is:

- `os01` owns the only `build:` block;
- all five nodes reference `kosson/opensearch-icu:${OPEN_SEARCH_VERSION}`;
- `os02` through `os05` use `pull_policy: never`;
- stack tooling builds only `os01`.

### Current finding

The recovered Compose file already had the correct shared-image topology:

- one `build:` block;
- five references to the shared image.

The apparent five-image duplication came from legacy Docker tags left in the local image store. The current Compose configuration and current node services did not use them.

### Cleanup implementation

`OpenSearch-3.6/restart-to-clear-cluster.sh` now removes the shared tag and stale legacy per-node tags after the cluster is down. The project prefix is normalized from `OpenSearch-3.6` to Compose's `opensearch-36`; `COMPOSE_PROJECT_NAME` remains an explicit override.

Added `tests/test_opensearch_shared_image_static.sh` and registered it in `tests/run_all_tests.sh`. It verifies one build block, five shared references, no `os02` build block, and cleanup coverage for shared and legacy tags.

### Measured result

Before cleanup:

- five legacy tags, each referencing a May 2026 image of approximately 1.84 GB;
- total image store: 29.09 GB;
- reclaimable image space: 6.362 GB.

After deleting only the verified-unused legacy tags:

- legacy per-node tags: 0;
- total image store: 27.40 GB;
- reclaimable image space: 4.525 GB;
- shared image retained: `kosson/opensearch-icu:3.6.0`.

The image-store reduction was smaller than 5 x 1.84 GB because many layers were shared. The cleanup still removed five redundant top-level image objects and improved lifecycle cleanup.

---

## Change boundary

No Koha source file below `koha/` was edited. All application fixes are in the project-owned orchestration, image, Alpine wrapper, packaging, OpenSearch, test, or documentation layers.
