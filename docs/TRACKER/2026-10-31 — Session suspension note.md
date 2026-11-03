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
  - Prod mode warns that the demo CA key `files-alpine/mariadb-ssl/ca-key.pem` is tracked in Git.
- `files-alpine/run.sh`: renders the `__DB_USE_TLS__` and `__DB_TLS_*__` placeholders in `koha-conf.xml` (default `KOHA_DB_USE_TLS=no`). It only takes effect after an image rebuild.
- `env/demo-credentials.env`: new file with public demo values (all prefixed `demo-`).
- `tests/test_stack_sh_static.sh`: 50/0. The full suite passes.
- Docs: the acceptance matrix (scope clarification and G7 pointer), the roadmap, `Phase-F-release-operations.md`, and `2026-10-31 — G7 security and operations audit.md`.

## Owner clarification
The credentials in tracked env files are public demo defaults for test sessions, not secrets. G7's secret criteria apply to a real production deployment with its own untracked env file.

## G7 progress and remaining work
1. **MariaDB TLS route implemented and rehearsed:** preserve Koha source and patch pinned DBD::mysql 4.052 for Alpine's MariaDB Connector/C. The repository `dev-runtime` image built; the fresh-volume project `koha-g7-mariadb-tls-rehearsal` reached healthy status, returned HTTP 200 on both local endpoints, and contained the Koha systempreferences table. The app DB session reported `TLS_AES_256_GCM_SHA384`; plaintext was rejected. The driver prototype also rejected a missing required client certificate, wrong hostname, and wrong CA. The pinned production target remains unbuilt; do not use the old G4 candidate with `KOHA_DB_REQUIRE_TLS=ON`.
2. The Dockerfile pins the source tarball and verifies its SHA-512 before applying the patch. Compose defaults enable client TLS and server-enforced TLS; `stack-alpine.sh` rejects inconsistent settings and requires TLS in production.
3. Move the CA private key out of the mounted TLS directory and tighten key file modes (currently 0644).
4. Add log rotation (`logging` options) to the compose files.
5. OpenSearch TLS and client authentication were checked on a disposable isolated one-node endpoint: trusted CA plus admin client certificate returned 200, no client certificate returned 401, and a wrong CA failed verification. The live multi-node deployment remains untested.
6. Owner inputs remain: monitoring target, alert ownership, retention and capacity numbers, and base/service image update policy and owner.
7. Build and validate `prod-runtime` at an owner-approved pinned Koha release/ref, then verify its image tag/digest before production enforcement.

## Next steps
Address remaining operational ownership items and commit G7 when requested. After that, G8 (independent operator walkthrough) and G9 (owner sign-off).

## Reminders
- Use isolated, disposable projects with fresh volumes. Never touch the source DB or the shared global networks `frontend`, `knonikl` and `opensearch-36_osearch`.
- Commit only when asked, with the Co-authored-by trailer.
- Test runners: `bash tests/test_stack_sh_static.sh` and `bash tests/run_all_tests.sh`.
