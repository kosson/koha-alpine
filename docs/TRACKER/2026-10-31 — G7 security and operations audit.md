# 2026-10-31 — G7 security and operations audit

**Result: PARTIAL.** The Koha-source-preserving TLS route is implemented and passed an isolated image build and fresh-volume Koha bootstrap. Production key handling, log retention, monitoring, capacity and ownership items remain.

## Scope clarification (owner)
The credentials in the tracked env files are public demo defaults for test sessions, not secrets. G7's secret-handling criteria apply to a real production deployment with its own untracked env file.

## Verified
| Check | Result |
|---|---|
| Image labels, env and history (G4 candidate image) | No passwords, tokens or secrets. Labels carry only OCI title, version, revision and source. No `ARG ...PASS/SECRET/TOKEN` in `Dockerfile-Alpine`. |
| Koha container | Drops all capabilities and adds back CHOWN, DAC_OVERRIDE, FOWNER, KILL, NET_BIND_SERVICE, SETGID and SETUID. It has a compose healthcheck (plack status, socket, OPAC and staff HTTP). |
| MariaDB server TLS | `have_ssl=YES`, TLS 1.2 and 1.3. The server certificate SAN includes `db`, `localhost` and `127.0.0.1`. The application user connects over TLS with and without a client certificate (including `--ssl-verify-server-cert`). |
| OpenSearch TLS/client authentication | A disposable one-node OpenSearch 3.6 endpoint was green. With the local CA and admin client certificate, the health endpoint returned HTTP 200; without a client certificate, HTTP 401; with a wrong CA, TLS verification failed. This was an isolated endpoint test, not the live multi-node deployment. |
| Patched Koha dev-runtime image and MariaDB TLS bootstrap (2026-11-03) | The full `dev-runtime` image built with DBD::mysql 4.052. In the isolated Compose project `koha-g7-mariadb-tls-rehearsal`, using fresh project-scoped DB/RabbitMQ volumes and only its private network, Koha became healthy and both local endpoints returned HTTP 200. The `koha_kohadev.systempreferences` table existed; a query through Koha's client config reported TLS cipher `TLS_AES_256_GCM_SHA384`, and a `--skip-ssl` connection was rejected. `koha-docker-db-1` and its volume were untouched. The production image target at an owner-approved pinned Koha ref was not built in this rehearsal. |
| Backup files | Created with mode 0600 (G5). |

## Findings and actions
1. **Demo credentials could run production.** Fixed: `reject_demo_credentials` refuses `demo-*`, `change_me*`, `password` and `koha` in prod mode. The override is `KOHA_ALLOW_DEMO_CREDENTIALS=yes`. `env/demo-credentials.env` holds the public demo values.
2. **The startup banner printed the staff password.** Fixed: in prod mode it now says the password comes from the env file.
3. **`koha-conf.xml` TLS placeholders were never substituted.** The literal `__DB_USE_TLS__`, `__DB_TLS_CA_CERTIFICATE__` and similar strings stayed in the file, so Koha's own DB connection did not use TLS even though the server offers it. `run.sh` now renders them from `KOHA_DB_USE_TLS` (default `no`, so existing behaviour is unchanged), `KOHA_DB_TLS_CA_CERTIFICATE`, `KOHA_DB_TLS_CLIENT_CERTIFICATE` and `KOHA_DB_TLS_CLIENT_KEY`. This only takes effect in a rebuilt image. The prod image bakes in its own `run.sh`, because the dev bind mounts are absent in prod mode.
4. **The stock DBD::mysql 4.052 did not work with MariaDB Connector/C TLS enforcement.** The owner requested the best route that does not modify Koha source. Alpine 3.20 has no Oracle `mysql-dev` package; a stunnel prototype also failed because MySQL TLS is negotiated after the server greeting, which stunnel does not implement. Chosen route: keep Koha source unchanged and build DBD::mysql 4.052 with the narrow patch in `patches/DBD-mysql-mariadb-connector-tls.patch`. For MariaDB Connector/C the patch requests TLS and verifies the server identity using the configured CA. Compose defaults to `require_secure_transport=ON`, which prevents plaintext fallback. The host helper refuses production TLS-off or mismatched settings. The tarball is version-pinned and SHA-512 verified.
   - A disposable Alpine 3.20 prototype compiled the patched driver and connected to a TLS-required MariaDB server. The session reported an active TLS cipher; no client certificate, wrong hostname, wrong CA, and plaintext were all rejected. On 2026-11-03 the repository `dev-runtime` image was built and a fresh-volume Koha bootstrap passed with server-enforced TLS; its Koha DB session reported `TLS_AES_256_GCM_SHA384`, while plaintext was rejected.
   - **Compatibility warning:** the previously tested G4 candidate does not include this driver patch. Do not enforce `KOHA_DB_REQUIRE_TLS=ON` with that old image; deploy a rebuilt image containing the patch.
5. **MariaDB TLS keys, including the CA private key, are tracked and world-readable (0644).** The whole `files-alpine/mariadb-ssl/` directory, including `ca-key.pem`, is mounted into the Koha container. Prod mode now warns about this. Production should use private TLS material, with the CA key kept out of the mounted directory.
6. **Local OpenSearch TLS private keys are world-readable (mode 775).** They are ignored by Git (only `.gitkeep` is tracked), but the generated local key files should be chmodded to least privilege and protected on production hosts.
7. **The Koha, MariaDB and RabbitMQ services have no log rotation.** Their compose configuration sets no `logging` limits; Docker's default `json-file` driver has no cap. OpenSearch already caps logs at three 10 MB files per service.

## Not yet done (G7 remaining)
- Owner items: alert ownership, monitoring target, log retention and capacity numbers, and the image and base-image update policy and owner.
- Moving or protecting the CA key (finding 5), fixing local OpenSearch key modes (finding 6), and choosing log-retention settings for Koha/MariaDB/RabbitMQ (finding 7).
- Build and validate `prod-runtime` at an owner-approved pinned Koha release/ref; verify the image tag/digest before production TLS enforcement. This rehearsal verified `dev-runtime` only.
- Testing OpenSearch TLS/client auth against the live multi-node deployment; the isolated one-node endpoint passed.

## Method
The isolated rehearsals used disposable projects with public demo credentials and fresh project-scoped volumes. The Koha TLS rehearsal app was attached only to its private project network; it did not use the shared external networks or touch `koha-docker-db-1`. The rehearsal containers, network, volumes, images, and temporary plaintext-probe output were removed after evidence collection.
