# 2026-11-05 — `env/template.env` cleanup, `SYNC_REPO` clarity, `defaults.env` removal

Follows `2026-11-05 — env-file untracked, template-driven setup.md`. Not committed at the time of writing.

## Problems
- `env/template.env` lacked `KOHA_ALPINE_ELASTICSEARCH`, the real OpenSearch on/off switch read by `stack-alpine.sh` and `docker-compose-alpinekoha.yml` (the template only had the fallback `KOHA_ELASTICSEARCH`). README Step 1 told users to set a key that was not in their generated `env/.env`.
- The template carried personal data (name, email, Bugzilla user), a personal `SYNC_REPO` path and many Ubuntu-era keys no Alpine code reads.
- README did not say who sets `SYNC_REPO`.
- Two different `defaults.env` files (`env/` and `files-alpine/templates/`) existed; nothing in the Alpine stack reads either.

## Audit method
Keys read by `stack-alpine.sh` (`_env_val`) and by both compose files were compared with the template. All remaining absent keys have working defaults in code (image tags, RabbitMQ user/vhost/host/port, `ALPINE_BOOTSTRAP_PROFILE=resume`, admin user `admin`, production-only keys documented in README Step 0, Traefik/OpenSearch keys that live in their own `.env` files, TLS client paths written by the script).

## Changes
- `env/template.env`:
  - added `KOHA_ALPINE_ELASTICSEARCH=yes` (comment: yes = with OpenSearch, no = Koha only);
  - removed `KOHA_ELASTICSEARCH`, `DOCKER_BINARY`, `EDITOR`, `GIT_BZ_*`, `GIT_USER_*`, `DEBUG_*`, `KOHA_IMAGE`, `KOHA_IMAGE_TAG`, `KOHA_PROVE_CPUS`, `REMOTE_DEBUGGER_*`, `SELENIUM_*`, `CI_RUN`, `INSTALL_MISSING_FROM_CPANFILE`, `KEYCLOAK_*`, `ENABLE_SMTP`, `SMTP_IMAGE`;
  - `SYNC_REPO` is now empty with a comment: set by the person running the stack, only to keep the source elsewhere; empty means `<project>/koha`, cloned automatically; ignored in production mode;
  - stale `stack.sh` wording changed to `stack-alpine.sh`; the `OPENSEARCH_CA_CERT` example path made generic.
- `README.md`: `SYNC_REPO` documented as optional and set by the user (prerequisites, Step 0 table, setup text, "5 Steps" comment, mandatory-edits list, variables table).
- Removed `env/defaults.env` and `files-alpine/templates/defaults.env` (unused; the latter was an Ubuntu `koha-testing-docker` leftover copied into the image directory but never read by `run.sh`).
- Tests: `tests/test_db_tls_static.sh` TLS-default assertions now check `env/template.env`; `tests/test_credential_hygiene_static.sh` no longer lists `defaults.env`.

## Verification
Full suite: 357 passed, 0 failed, 29 skipped. The clone-on-empty `SYNC_REPO` path and an image rebuild without `defaults.env` are to be confirmed by the from-zero Layman-path run.

## Caveats
- An existing local `env/.env` created from the old template keeps its old keys; add `KOHA_ALPINE_ELASTICSEARCH` or delete it so it regenerates.
- Old `env/.env` content remains in Git history (see the previous note).
