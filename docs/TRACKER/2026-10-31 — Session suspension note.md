# 2026-11-04 — Session suspension note (G6 and G7 rehearsal scope closed)

## Status at suspension
| Gate | State | Commit |
|---|---|---|
| G5 backup and recovery | PASS (isolated rehearsal) | `18c2e43` |
| G6 volume identity and cutover | PASS (isolated rehearsal) | `42105c9` |
| G7 security and operations | PASS at rehearsal scope; production setup gate recorded | implementation recorded in `21f3cea` |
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
Use the [G7 closure checklist](./2026-10-31%20%E2%80%94%20G7%20security%20and%20operations%20audit.md#g7-closure-checklist) as the authoritative evidence record. On 2026-11-04 the owner approved the backup inventory, required GPG encryption for production archives, and accepted G7 closure at rehearsal scope. Before production use, configure the actual production asset paths and GPG recipient, then verify an encrypted backup and recovery. No production TLS directory or recipient is provisioned yet. G8 (independent operator walkthrough) and G9 (owner sign-off) remain open. Commit only when requested.

## Resumed-session completion (2026-11-03)
- Notification preference clarified by the owner: do not introduce notification services now; defer them to a much later project stage. Existing service/container logs remain the diagnostic record. This is recorded as a future reminder, not a G7 closure requirement.
- The isolated production rehearsal passed with fresh project-scoped MariaDB/RabbitMQ volumes and a private network. Koha/MariaDB were healthy, OPAC/staff returned HTTP 200, the system-preferences table existed, Koha negotiated `TLS_AES_256_GCM_SHA384`, and plaintext MariaDB was rejected.
- Fixed `stack-alpine.sh` so `KOHA_MANAGE_SHARED_SERVICES=no` in the selected env file is honored when there is no shell override. The same guard now consistently controls preflight, external-network setup, startup and restore.
- Validation: `bash tests/run_all_tests.sh` — 350 passed, 0 failed, 29 skipped; focused `test_stack_sh_static.sh` — 53 passed, 0 failed; shell syntax and `git diff --check` passed.
- Cleanup removed the isolated rehearsal containers, volumes and network, two superseded untagged images, and temporary TLS/env material including the temporary CA key. The validated `koha-g7-prod:26.05.01-1` image was retained. `koha-docker-db-1` and its volume were untouched; Traefik remains stopped.
- Owner inputs (2026-11-03): logs are local-only with existing 10 MiB × 3 rotation accepted. The initial cadence was weekly host backups retained for two weeks at `./backups/`; this cadence was superseded on 2026-11-04. The operator starting Koha owns backup/restore and monthly image review. The >80% storage warning and urgent image-update process are explicitly deferred beyond G7. RTO/RPO were initially undecided. No off-host log forwarding is requested. The owner authorized pruning only BuildKit cache unused for more than 24 hours, then explicitly authorized one additional prune of cache unused for more than one hour to complete G7-6.
- After approval, pruned BuildKit cache records unused for more than 24 hours (6.457 GB reclaimed), then—after the low-watermark mismatch was established—pruned only cache unused for more than one hour (14.87 GB reclaimed). No images, containers, or volumes were pruned. The second isolated three-node rehearsal used fresh project-scoped named volumes and a private internal network. It reached green with 3 nodes, 2 data nodes, 4 active primaries, 4 active replicas, and no unassigned shards. The admin-certificate request succeeded, no-client-cert access returned 401, wrong-CA verification failed, and `securityadmin.sh` loaded all nine security configuration types. The rehearsal containers, volumes, and network were removed; no watermark was bypassed. G7-6 passes.
- At the end of 2026-11-03, G7 remained **PARTIAL** pending owner approval of backup scope and RTO/RPO; the resumed-session decisions below supersede that status. The changes remain uncommitted on `phase`; no commit was made.

## Resumed-session evidence (2026-11-04)
- A disposable production-mode Koha stack used the retained candidate image, fresh named volumes, a private project network, no published ports, and test-only credentials/TLS outside the repository. Koha became healthy; OPAC/staff returned HTTP 200; Docker returned 2,377 Koha log lines and the Koha, MariaDB and RabbitMQ log caps were 10 MiB × 3.
- With Koha stopped, the real backup helper wrote a mode-0600 archive to `./backups/`. The MariaDB dump passed gzip validation and contained 295 table definitions; RabbitMQ definitions and the explicitly configured disposable TLS test path were present. The test archive was removed after inspection. G5's prior isolated restore exercise remains the actual restore-path proof.
- The exact rehearsal containers, fresh volumes, private networks, test archive and temporary TLS/config files were removed. The protected database container and volume were not touched.
- The project backup path and log behavior are demonstrated. On 2026-11-04 the owner replaced weekly backups with GPG-encrypted manual backups at least every 48 hours (two-week retention), approved the asset inventory and 24-hour RTO/2-day RPO, and accepted G7 closure at rehearsal scope. G5 restore completed in 17 seconds, reached healthy status within the next poll, and rebuilt/search-verified OpenSearch. Actual production paths, the GPG recipient and an encrypted production backup/restore check remain pre-production deployment gates.

## Reminders
- Use isolated, disposable projects with fresh volumes. Never touch the source DB or the shared global networks `frontend`, `knonikl` and `opensearch-36_osearch`.
- Commit only when asked, with the Co-authored-by trailer.
- Test runners: `bash tests/test_stack_sh_static.sh` and `bash tests/run_all_tests.sh`.
