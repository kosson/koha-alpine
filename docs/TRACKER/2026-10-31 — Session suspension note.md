# 2026-11-03 — Session suspension note (G6 closed, G7 in progress)

## Status at suspension
| Gate | State | Commit |
|---|---|---|
| G5 backup and recovery | PASS (isolated rehearsal) | `18c2e43` |
| G6 volume identity and cutover | PASS (isolated rehearsal) | `42105c9` |
| G7 security and operations | PARTIAL | implementation recorded in `21f3cea` |
| G8, G9 | Open | none |

Correction on resume (2026-11-03): at this point the G7 implementation had already been committed as `21f3cea`; `phase` and its `origin/phase` tracking ref both pointed to that commit. The original uncommitted-status line below reflects the state before that commit. `koha-docker-db-1`, its volume and the G4 candidate image `koha-alpine-g4:26.06.00.003-c355bb8` remain protected and untouched.

## G7 implementation recorded in `21f3cea`
- `stack-alpine.sh`:
  - `reject_demo_credentials`: prod mode refuses `demo-*`, `change_me*`, `password` and `koha`. Override: `KOHA_ALLOW_DEMO_CREDENTIALS=yes`.
  - Prod startup banner no longer prints the staff password.
  - Prod mode requires deployment-specific TLS files outside Git and rejects the tracked demo CA.
- `files-alpine/run.sh`: renders the `__DB_USE_TLS__` and `__DB_TLS_*__` placeholders in `koha-conf.xml` (default `KOHA_DB_USE_TLS=no`). It only takes effect after an image rebuild.
- `env/demo-credentials.env`: new file with public demo values (all prefixed `demo-`).
- `tests/test_stack_sh_static.sh`: 50/0. The full suite passes.
- Docs: the acceptance matrix (scope clarification and G7 pointer), the roadmap, `Phase-F-release-operations.md`, and `2026-10-31 — G7 security and operations audit.md`.

## Owner clarification
The credentials in tracked env files are public demo defaults for test sessions, not secrets. G7's secret criteria apply to a real production deployment with its own untracked env file.

## G7 progress and remaining work
1. **MariaDB TLS route implemented and rehearsed:** preserve Koha source and patch pinned DBD::mysql 4.052 for Alpine's MariaDB Connector/C. The `dev-runtime` fresh-volume bootstrap passed. The pinned production image `koha-g7-prod:26.05.01-1` (Koha ref `v26.05.01-1`, image ID `sha256:1809aafe0efcd487e271b7bdceacfb28bf1444103f4571bda629de2a7bce459f`) also passed an isolated fresh-volume startup: Koha and MariaDB were healthy, both local endpoints returned HTTP 200, `systempreferences` existed, the Koha site-account DB session reported `TLS_AES_256_GCM_SHA384`, and plaintext was rejected. The driver prototype also rejected a missing required client certificate, wrong hostname, and wrong CA. Do not use the old G4 candidate with `KOHA_DB_REQUIRE_TLS=ON`.
2. The Dockerfile pins the source tarball and verifies its SHA-512 before applying the patch. Compose defaults enable client TLS and server-enforced TLS; `stack-alpine.sh` rejects inconsistent settings and requires TLS in production.
3. Production now requires an explicit external `KOHA_PROD_TLS_DIR`, rejects the tracked demo CA/repository paths and validates certificate chain, hostname, key matching, ownership and mode. MariaDB and Koha mount only their respective runtime TLS files; the CA signing key is not mounted. The Koha site daemon runs as UID 101/GID 1001, so the client key must be group-readable through GID 1000; `run.sh` adds the site account to that group and the preflight requires mode 0640.
4. OpenSearch CA key is host-only, the admin key is mounted only for the os01 healthcheck, and Dashboards uses its own client cert. The generator tightens local private-key permissions.
5. Docker logs for Koha, MariaDB, RabbitMQ, OpenSearch and Dashboards are capped at 10 MiB × 3 files per container.
6. OpenSearch TLS and client authentication were checked on a disposable isolated one-node endpoint: trusted CA plus admin client certificate returned 200, no client certificate returned 401, and a wrong CA failed verification. A separate isolated three-node fresh-volume rehearsal also passed; the production multi-node deployment itself remains untested.
7. G7's remaining work is tracked as seven discrete acceptance items (G7-1 through G7-7) in the [closure checklist](./2026-10-31%20%E2%80%94%20G7%20security%20and%20operations%20audit.md#g7-closure-checklist). This is the authoritative list of owner decisions and evidence; generic “yes” responses do not close an item.
8. G7-6 now passes: after explicit approval to prune BuildKit cache unused for more than one hour, the isolated fresh-volume three-node OpenSearch rehearsal reached green and passed admin-certificate, no-client-certificate (401), and wrong-CA checks. All test containers, volumes, and the private network were removed; production volumes and shared networks were not in scope.

## Next steps
Use the [G7 closure checklist](./2026-10-31%20%E2%80%94%20G7%20security%20and%20operations%20audit.md#g7-closure-checklist) as the exact close-out list. G7 is not complete until every in-scope checklist item has its evidence recorded. G7-2, G7-3, and G7-6 are complete; the >80% warning implementation and urgent image-update handling are explicitly deferred beyond G7. The owner has accepted local 10 MiB × 3 log rotation, weekly manual host backups retained two weeks at `./backups/`, monthly image reviews by the Koha-starting operator, and local-only logs. Remaining work: demonstrate production asset coverage and backup access/restore; approve RTO/RPO; and retrieve a representative log from a running Koha service. Commit only when requested. After G7, proceed to G8 (independent operator walkthrough) and G9 (owner sign-off).

## Resumed-session completion (2026-11-03)
- Notification preference clarified by the owner: do not introduce notification services now; defer them to a much later project stage. Existing service/container logs remain the diagnostic record. This is recorded as a future reminder, not a G7 closure requirement.
- The isolated production rehearsal passed with fresh project-scoped MariaDB/RabbitMQ volumes and a private network. Koha/MariaDB were healthy, OPAC/staff returned HTTP 200, the system-preferences table existed, Koha negotiated `TLS_AES_256_GCM_SHA384`, and plaintext MariaDB was rejected.
- Fixed `stack-alpine.sh` so `KOHA_MANAGE_SHARED_SERVICES=no` in the selected env file is honored when there is no shell override. The same guard now consistently controls preflight, external-network setup, startup and restore.
- Validation: `bash tests/run_all_tests.sh` — 350 passed, 0 failed, 29 skipped; focused `test_stack_sh_static.sh` — 53 passed, 0 failed; shell syntax and `git diff --check` passed.
- Cleanup removed the isolated rehearsal containers, volumes and network, two superseded untagged images, and temporary TLS/env material including the temporary CA key. The validated `koha-g7-prod:26.05.01-1` image was retained. `koha-docker-db-1` and its volume were untouched; Traefik remains stopped.
- Owner inputs (2026-11-03): logs are local-only with existing 10 MiB × 3 rotation accepted. Weekly manual host backups should be retained for two weeks at the confirmed `./backups/` path; the operator starting Koha owns backup/restore and monthly image review. The >80% storage warning and urgent image-update process are explicitly deferred beyond G7. RTO/RPO remain undecided. No off-host log forwarding is requested. The owner authorized pruning only BuildKit cache unused for more than 24 hours, then explicitly authorized one additional prune of cache unused for more than one hour to complete G7-6.
- After approval, pruned BuildKit cache records unused for more than 24 hours (6.457 GB reclaimed), then—after the low-watermark mismatch was established—pruned only cache unused for more than one hour (14.87 GB reclaimed). No images, containers, or volumes were pruned. The second isolated three-node rehearsal used fresh project-scoped named volumes and a private internal network. It reached green with 3 nodes, 2 data nodes, 4 active primaries, 4 active replicas, and no unassigned shards. The admin-certificate request succeeded, no-client-cert access returned 401, wrong-CA verification failed, and `securityadmin.sh` loaded all nine security configuration types. The rehearsal containers, volumes, and network were removed; no watermark was bypassed. G7-6 passes.
- G7 remains **PARTIAL** pending the deployment evidence listed above. Resumed-session changes remain uncommitted on `phase`; no commit was made.

## Reminders
- Use isolated, disposable projects with fresh volumes. Never touch the source DB or the shared global networks `frontend`, `knonikl` and `opensearch-36_osearch`.
- Commit only when asked, with the Co-authored-by trailer.
- Test runners: `bash tests/test_stack_sh_static.sh` and `bash tests/run_all_tests.sh`.
