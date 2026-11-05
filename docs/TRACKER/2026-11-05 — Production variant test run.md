# 2026-11-05 — Production variant test run

Isolated production-mode run of image `koha-g7-prod:26.05.01-1`, project `koha-prod-test-20261105`, Koha only (no OpenSearch), `KOHA_MANAGE_SHARED_SERVICES=no`, OPAC/staff published on 8080/8081. Protected resources (`koha-docker-db-1`, OpenSearch, Traefik) were not touched.

## Setup
- Env file outside the repo: `~/koha-prod-test/koha.env` (random unique passwords, `KOHA_PROD_TLS_DIR=~/koha-prod-test/tls`, `KOHA_ALPINE_PROD_IMAGE_TAG`, `KOHA_PROD_PROJECT`, `KOHA_ALPINE_ELASTICSEARCH=no`).
- New `scripts/generate-prod-tls.sh <dir>`: creates a deployment-specific CA, server (SAN `db`) and client certs outside the repo; CA key kept in `<dir>.ca-private`; key groups set through a throwaway container.
- `./stack-alpine.sh volumes --image-mode prod` showed both volumes absent (to be created) before start.

## Result
Koha, MariaDB (`require_secure_transport=ON`, 295 tables), RabbitMQ (STOMP connection present) and Memcached healthy; OPAC and staff HTTP 200; DBD::mysql 4.052 (patched); both volume identities verified by the script.

## Defect found and fixed
`start --image-mode prod` with a non-English `KOHA_DESIRED_LANGUAGES` waited for `/ktd_ready` and `misc/translator/po` (dev-only), so it polled ~23 minutes and would then die. Fix in `stack-alpine.sh` `configure_koha_languages`: in prod mode skip pack installation, warn for each pack not baked in, and apply only installed languages. Verified with `restart --no-fresh-db`.

### Defect 2: `koha-shell` could not load Perl modules in the prod container
Running the suite with `KOHA_CONTAINER` set failed `test_phase5_supervision.sh` tests 58-60: `koha-shell` died with `Can't locate Modern/Perl.pm`. Cause: `env/.env` sets `PERL5LIB=/kohadevbox/koha:/kohadevbox/koha/lib:/kohadevbox/qa-test-tools` (dev layout) and, via `env_file`, it overrode the prod image's `PERL5LIB=/opt/koha-perl/lib/perl5:...`, hiding the CPAN modules in `/opt/koha-perl`. This also affected `koha-shell` users: cron jobs and `clear_cache.pl` after language changes ("Could not run clear_cache.pl automatically").
Fix: `docker-compose.prod.yml`, `koha` service `environment` now sets `PERL5LIB: /opt/koha-perl/lib/perl5:/kohadevbox/koha:/kohadevbox/koha/lib`. Verified with `restart --image-mode prod --no-fresh-db`: supervision suite 68/68, `koha-shell -c "perl -MKoha -e1" kohadev` OK, OPAC/staff 200.

### Documentation correction: staff login
The staff user is `admin` (`KOHA_ADMIN_USER`), password `KOHA_ADMIN_PASS` or `KOHA_PASS` if empty; `KOHA_USER` is the instance/DB user. README (two places) said `KOHA_USER`; corrected. Confirmed by a working login on the prod stack.

## Tests
358 passed, 2 failed, 29 skipped. Failures are environmental: credential hygiene (local `env/.env` holds demo passwords) and `test_opensearch_os01_auth_integration` (now runs because the host OpenSearch is up; HTTP 401 from password drift against the live cluster).

Rerun with `KOHA_TEST_PROJECT`, `KOHA_TEST_ENV_FILE`, `KOHA_CONTAINER` pointing at the running stack and the PERL5LIB fix: 387 passed, 2 failed (same environmental ones), 19 skipped. `test_restart_integration.sh` bails out because it requires a `koha-alpine-test-<suffix>` project name (it also tears the stack down), so it was not run against this stack.
