# 2026-11-04 — Code modification record (after G6, through G7 closure)

**Branch:** `phase`
**Baseline:** `42105c9` (Close G6)
**Covered commits:** `21f3cea` (G7 in the works), `efad71e` (G7 in the works with MySQL driver patch), `bea74d0` (G7 almost done)
**Uncommitted at the time of writing:** documentation only (see [section 6](#6-uncommitted-documentation-changes-2026-11-04)). No source code was changed on 2026-11-04.

This note lists every code, configuration, build and test change made since G6 closed, grouped by component, with the reason and the evidence. Related records:
[G7 audit](./2026-10-31%20%E2%80%94%20G7%20security%20and%20operations%20audit.md),
[G5 rehearsal](./2026-10-31%20%E2%80%94%20G5%20backup%20and%20recovery%20rehearsal.md),
[Session suspension note](./2026-10-31%20%E2%80%94%20Session%20suspension%20note.md).

## 1. Summary

| Area | Change | Problem addressed |
|---|---|---|
| `stack-alpine.sh` | Production guards: demo-credential rejection, TLS-directory validation, TLS settings consistency, password-free banner, shared-services env-file fix | Production could start with demo credentials/CA, TLS could silently fall back to plaintext, banner leaked the password, isolated stacks could touch host-global services |
| `Dockerfile-Alpine` + `patches/DBD-mysql-mariadb-connector-tls.patch` | Build a pinned, checksum-verified, patched `DBD::mysql` 4.052 | Stock driver did not work with MariaDB Connector/C TLS enforcement |
| `files-alpine/run.sh`, `files-alpine/lib/run-sh-alpine.sh` | Render TLS placeholders in `koha-conf.xml`; verify server certificate in client configs; add site account to runtime group | Koha's own DB connection never used TLS; site account could not read the group-only client key |
| `docker-compose-alpinekoha.yml`, `docker-compose.prod.yml` | Server-enforced TLS, per-file TLS mounts, production external TLS directory, bounded logs | Whole-directory mounts exposed unneeded keys; logs were unbounded |
| `OpenSearch-3.6/*` | CA signing key no longer mounted; admin key only on the health-check node; separate Dashboards client cert; bounded logs; stricter key permissions | Excessive private-key exposure inside containers |
| `env/*` | New TLS variables; new public `demo-credentials.env` | Make TLS configurable; separate public demo values from real secrets |
| `tests/*` | New `test_db_tls_static.sh`; extended credential-hygiene and stack tests | Regression protection |
| `.gitignore` | Ignore `files-alpine/mariadb-ssl/` (already present) and `.vscode/` | Keep generated keys and editor settings out of Git |

## 2. `stack-alpine.sh`

### 2.1 Production credential guard (`21f3cea`)
- New `reject_demo_credentials()`. In prod mode it refuses a password that starts with `demo-`, starts with `change_me`, or equals `password` or `koha` (case-insensitive). Checked keys: `KOHA_DB_ROOT_PASSWORD`, `KOHA_DB_PASSWORD`, `KOHA_RABBITMQ_PASS`, `KOHA_PASS`, `KOHA_ADMIN_PASS`, `OPENSEARCH_INITIAL_ADMIN_PASSWORD`.
- Override for throwaway tests: `KOHA_ALLOW_DEMO_CREDENTIALS=yes`.
- Called from `check_prereqs` in prod mode.

### 2.2 Password no longer printed in production (`21f3cea`)
- The startup banner shows `KOHA_USER / (password from <env file name>)` in prod mode. Dev mode still prints the demo login.

### 2.3 Production TLS directory handling (`efad71e`, `bea74d0`)
- New variables read from the env file: `KOHA_DB_TLS_DIR` (relative paths resolved against the script directory) and `KOHA_PROD_TLS_DIR`. `MARIADB_SSL_DIR` now follows `KOHA_DB_TLS_DIR`.
- `configure_koha_mode`: in prod mode `KOHA_PROD_TLS_DIR` is mandatory and must be absolute; it replaces `KOHA_DB_TLS_DIR`.
- `reload_runtime_config` re-reads both variables.
- New `validate_prod_mariadb_tls_material()` (prod only). It refuses:
  - a TLS directory that is relative, missing, or inside the Git repository (uses `realpath`);
  - a `ca-key.pem` in the runtime directory (the CA signing key must stay offline);
  - missing or symlinked `ca-cert.pem`, `server-cert.pem`, `server-key.pem`, `client-cert.pem`, `client-key.pem`;
  - a CA whose SHA-256 fingerprint equals the tracked demo CA;
  - a world-writable directory;
  - `server-key.pem` not readable by MariaDB (UID/GID 999 `999:999 0600`, or UID 1000/root with GID 999 `0640`);
  - `client-key.pem` not `1000:1000`/`root:1000` with mode `0640`;
  - a server certificate invalid for hostname `db` under the CA, a client certificate invalid under the CA, or a key that does not match its certificate (public-key comparison).

### 2.4 TLS setting consistency (`efad71e`)
`check_prereqs` now validates `KOHA_DB_USE_TLS` (`yes|no`) and `KOHA_DB_REQUIRE_TLS` (`ON|OFF`) and rejects:
- `USE_TLS=yes` with `REQUIRE_TLS` not ON (the client could fall back to plaintext);
- `REQUIRE_TLS=ON` with `USE_TLS` not yes;
- prod mode with TLS disabled.

### 2.5 Client key permissions
- Development client certificate generation now sets the client key to mode `0640` (was `0644`) and the certificate/extension files to `0644`.

### 2.6 Shared-services opt-out fix (`bea74d0`)
- `shared_services_managed()` previously read only the shell variable. It now falls back to `KOHA_MANAGE_SHARED_SERVICES` in the selected env file. The same helper now gates `check_prereqs`, `ensure_extra_networks`, and the OpenSearch/Traefik stop/start steps in `restore_backup_bundle`. Effect: an isolated stack configured through its env file no longer starts or stops host-global Traefik/OpenSearch or creates the global `knonikl`/`opensearch-36_osearch` networks.

### 2.7 OpenSearch authentication config regeneration (`bea74d0`)
- `ensure_opensearch_certs` regenerates the local auth config (without rotating certificates or touching data) when Dashboards still points at the old `admin.pem`/`admin-key.pem`.

## 3. Image build and MariaDB TLS driver

### 3.1 Patched `DBD::mysql` (`efad71e`, `bea74d0`)
- Root cause: DBD::mysql 4.052 against Alpine's MariaDB Connector/C does not support Oracle-style `SSL_ENFORCE` and did not verify the server certificate from Koha's configuration. Alpine 3.20 has no Oracle `mysql-dev`; a stunnel prototype failed because MySQL negotiates TLS after the server greeting.
- `patches/DBD-mysql-mariadb-connector-tls.patch` (new): when built against MariaDB (`MARIADB_BASE_VERSION`), disable `ssl_enforce` and force `ssl_verify = 1` (server-side `require_secure_transport` provides the enforcement).
- `Dockerfile-Alpine` (builder stage): adds `perl-devel-checklib`; downloads `DBD-mysql-4.052.tar.gz`, verifies its SHA-512, applies the patch, builds and installs into `/opt/koha-perl`, then deletes the sources. Koha source is unmodified.
- Compatibility warning: the older G4 candidate image lacks this patch; do not combine it with `KOHA_DB_REQUIRE_TLS=ON`.

### 3.2 Runtime configuration
- `files-alpine/run.sh`: renders `__DB_USE_TLS__`, `__DB_TLS_CA_CERTIFICATE__`, `__DB_TLS_CLIENT_CERTIFICATE__`, `__DB_TLS_CLIENT_KEY__` in `koha-conf.xml` from `KOHA_DB_USE_TLS` (default `no`) and the `KOHA_DB_TLS_*` variables. Previously the literal placeholders remained and Koha's own connection never used TLS.
- `files-alpine/run.sh`: adds the `kohadev-koha` site account to the runtime group (GID 1000) so it can read the group-only client key (the site daemon runs as UID 101/GID 1001).
- `files-alpine/lib/run-sh-alpine.sh`: both generated MariaDB client configs now include `ssl-verify-server-cert = on` when TLS is enabled.

## 4. Compose, environment and OpenSearch

### 4.1 `docker-compose-alpinekoha.yml`
- Shared `x-default-logging` anchor: `json-file`, 10 MiB × 3 files, applied to MariaDB, RabbitMQ and Koha.
- MariaDB gets `--require-secure-transport=${KOHA_DB_REQUIRE_TLS:-ON}`.
- Whole-directory `mariadb-ssl` mounts replaced by per-file read-only mounts under `${KOHA_DB_TLS_DIR}`: MariaDB mounts only `ca-cert.pem`, `server-cert.pem`, `server-key.pem`; Koha mounts only `ca-cert.pem`, `client-cert.pem`, `client-key.pem`. The CA signing key is never mounted.

### 4.2 `docker-compose.prod.yml`
- MariaDB volumes are overridden to mount the three server files from `${KOHA_PROD_TLS_DIR}` (the variable is required; Compose fails with an explanatory message if unset).
- Koha mounts the three client-side files from the same directory.

### 4.3 `env/defaults.env`, `env/template.env`, `env/.env`
- New entries: `KOHA_DB_USE_TLS=yes`, `KOHA_DB_REQUIRE_TLS=ON`, `KOHA_DB_TLS_DIR=./files-alpine/mariadb-ssl`, `KOHA_PROD_TLS_DIR=` (blank), `KOHA_DB_TLS_CA_CERTIFICATE=/etc/mysql/ssl/ca-cert.pem`.
- New `env/demo-credentials.env` (`21f3cea`): public demo values prefixed `demo-` (and `Demo-` for the OpenSearch password) for test sessions. They are not secrets, as stated by the owner.

### 4.4 `OpenSearch-3.6/`
- `docker-compose.yml`: shared logging anchor (10 MiB × 3) on every service, replacing the one-off block; `root-ca-key.pem` removed from all container mounts (host-only); `admin.pem`/`admin-key.pem` removed from node mounts except the node that needs them for its health check; Dashboards uses its own certificate.
- `assets/dashboards/opensearch_dashboards.yml` and `prepare_local_auth_config.sh`: Dashboards authenticates with `dashboards.pem`/`dashboards-key.pem`; the script rewrites the two settings and fails if either entry is not found exactly once.
- `opensearch_local_certificates_creator.sh`: service keys set to `1000:1000` mode `0640`; root CA key mode `0600` and host-only; `admin-key.pem` and `dashboards-key.pem` owned by UID 1000.

### 4.5 `.gitignore`
- `.vscode/` ignored; `files-alpine/mariadb-ssl/` remains ignored.

## 5. Tests

| File | Change |
|---|---|
| `tests/test_db_tls_static.sh` (new, 116 lines) | Static checks for the driver integration: checksum-verified DBD::mysql build, patch application, TLS variables, Compose mounts/flags, OpenSearch key-mount restrictions |
| `tests/test_credential_hygiene_static.sh` | Allows `env/demo-credentials.env` only if every secret key carries the `demo-`/`Demo-` prefix |
| `tests/test_stack_sh_static.sh` | Added checks for the credential guard, TLS validation, banner, and shared-services guard (53 checks at last count) |
| `tests/run_all_tests.sh` | Registers the new static suite |

Last recorded result of the full suite (2026-11-03): 350 passed, 0 failed, 29 skipped; focused stack suite 53 passed, 0 failed.

## 6. Uncommitted documentation changes (2026-11-04)

Changed this session (no code, no tests run):
- `docs/TRACKER/2026-10-31 — G7 security and operations audit.md`: G7 PASS at rehearsal scope; G7-4/G7-5/G7-7 completed with evidence; owner decisions recorded.
- `docs/TRACKER/2026-10-31 — G5 backup and recovery rehearsal.md`: approved RTO/RPO and asset baseline reconciled.
- `docs/TRACKER/2026-10-31 — Session suspension note.md`: updated state and 2026-11-04 evidence.
- `docs/Alpine-migration/Phase-F-release-operations.md`: 48-hour GPG-encrypted manual backups, two-week retention at `./backups/`, approved asset inventory, key-separation guidance.
- `docs/Alpine-migration/End-to-end-migration-acceptance.md` and `2026-10-roadmap-and-state-assessment.md`: G5/G7 status and deployment gates.

## 7. Runtime evidence for these changes

- Pinned production image `koha-g7-prod:26.05.01-1` (Koha `v26.05.01-1`, ID `sha256:1809aafe…bce459f`): fresh-volume start healthy; OPAC/staff HTTP 200; Koha session negotiated `TLS_AES_256_GCM_SHA384`; plaintext rejected.
- 2026-11-04 disposable production-mode rehearsal (project `koha-g7-clearance-20261104`): healthy, 2,377 Koha log lines retrievable, Koha/MariaDB/RabbitMQ rotation 10 MiB × 3. The stack's volume-identity guard rejected custom volume names (expected, G6 behavior); default names worked. Backup archive path/readability confirmed, then everything was removed.
- Three-node OpenSearch fresh-volume rehearsal: green, 3 nodes (2 data), 4 primaries + 4 replicas, 0 unassigned; admin cert OK, no client cert 401, wrong CA rejected.
- Protected `koha-docker-db-1` and `koha-docker_koha-db-data` untouched throughout.

## 8. Known limitations and follow-ups

- Production TLS directory, real `KOHA_BACKUP_ASSET_PATHS` and `KOHA_BACKUP_GPG_RECIPIENT` are not provisioned. An encrypted production backup/restore check is a pre-production gate.
- Deferred by owner: notification services, off-host log forwarding, >80% host-capacity warning, urgent image-update process.
- The Memcached service does not carry the explicit log-rotation anchor.
- The tracked demo MariaDB keys under `files-alpine/mariadb-ssl/` remain in Git history (G0 decision unchanged).
- Open gates: G8 (independent operator walkthrough), G9 (owner sign-off).
