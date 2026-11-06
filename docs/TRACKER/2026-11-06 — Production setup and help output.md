# 2026-11-06 — Production setup and help output

## Production setup instructions

- Added a "Before you build or start" checklist to the production build
  section of `README.md`. It explains when to create the local environment
  file, enter unique production passwords, prepare MariaDB TLS files and
  configure OpenSearch. It also covers inspecting volume identities and
  selecting the existing project when upgrading.
- Initially corrected Step 0 to use `./stack-alpine.sh --help` to create a missing
  `env/.env` without starting containers. The previously suggested
  `volumes --image-mode prod` requires `KOHA_PROD_TLS_DIR` to be set first.
- Clarified that `--help` is optional when `env/.env` already exists and is
  only one safe way to create the missing default file. Other stack commands
  also create it but can perform additional actions or require configuration;
  custom `KOHA_ENV_FILE` paths are not created automatically.
- Clarified the default staff login and that editing passwords in the
  environment file does not itself rotate credentials in initialized database
  or broker volumes. Linked the production operations guide for the broader
  release, backup and TLS requirements.

## Explicit environment initialization

Added `./stack-alpine.sh init` as a clear first setup step. It creates a missing
default `env/.env` from `env/template.env`, preserves an existing file, and
prints the next configuration step. It does not start services, create volumes,
or generate passwords or TLS material. A custom `KOHA_ENV_FILE` must already
exist; `init` reports an error if it does not. Other stack commands retain their
existing automatic creation of the default file.

The README now recommends `init` rather than `--help` for this purpose, and
`HELP-STACK-ALPINE-SCRIPT.md` documents the command.
Added `tests/test_stack_init.sh` to the default test runner to exercise creation,
repeat runs, custom paths, missing templates, dangling symlinks, invalid options,
and compatibility with automatic creation by other commands.

## Terminal help formatting

`./stack-alpine.sh --help` displayed literal `\033` strings on a terminal
instead of bold headings. The colour variables contained literal backslash
sequences, while the help function prints its text with `cat`, which does not
interpret them.

Changed the colour variables in `stack-alpine.sh` to Bash ANSI-C quoted strings
so they contain actual escape characters. Terminal output retains styling;
redirected output remains unstyled.

Added a regression check in `tests/test_stack_sh_static.sh` that exercises help
both through a pseudo-terminal and as redirected output. It checks for actual
ANSI sequences on the terminal, no escape sequences in redirected output, and
no literal `\033` artifacts in either.

## Verification

- `bash tests/test_stack_sh_static.sh`: 54 passed, 0 failed.
- `bash tests/test_stack_init.sh`: 10 passed, 0 failed.
- `bash tests/test_operator_docs_static.sh`: 7 passed, 0 failed.
- Bash syntax checks for the changed scripts and
  `git diff --check`: passed.

These are targeted checks; a fresh production build and startup were not run
as part of these changes.

## OpenSearch readiness and admin credential drift

The production start reported that OpenSearch did not become green after 360
seconds. Inspection showed that the cluster was green with five nodes, but the
password in `OpenSearch-3.6/.env` did not authenticate against the existing
security index. The old readiness loop used Basic Auth and treated HTTP 401
like an unhealthy cluster, so it waited for the entire retry period before
reporting the wrong cause.

- `stack-alpine.sh` now checks cluster health using the existing admin client
  certificate, then verifies Basic Auth separately. Certificate authorization
  failures are reported immediately; an admin HTTP 401 reports credential drift
  instead of reapplying security roles or recreating a shared node. Other auth
  failures also stop startup rather than silently continuing.
- Password substitution into Koha's OpenSearch XML options now handles
  backslashes and XML special characters.
- Updated the README credential-drift guidance to distinguish environment file
  values from the cluster's persisted security index and to warn against
  destructive resets for a password mismatch.
- With the user's approval, updated only the live cluster's admin password to
  match the configured value. The first attempted update was rejected by the
  cluster password policy; after the user configured a compliant password, the
  update succeeded. No cluster data or role mappings were reset.

Verification: the OpenSearch readiness unit suite passed 7 checks, the stack
suite passed 54, and the operator documentation suite passed 7. The live
OpenSearch auth integration passed all 5 checks; the cluster reported green
with five nodes. The updated readiness and auth functions were also exercised
against the live cluster. A complete production stack start was not rerun;
Dashboards and other clients were not verified after the admin password update.

## Production MariaDB client TLS paths

The next production startup failed while loading mandatory MARC framework data:
DBD::mysql reported `TLS/SSL error: no certificate assigned`. The production
Compose overlay mounted the client certificate and key, but inherited empty
`KOHA_DB_TLS_CLIENT_CERTIFICATE` and `KOHA_DB_TLS_CLIENT_KEY` values from the
base configuration. The MariaDB CLI could connect, but Koha's Perl installer
could not.

The production overlay now explicitly sets the CA, client certificate and
client key paths to the files it mounts. A Compose regression check verifies
the rendered paths and read-only mounts when the input values are empty.
The Compose isolation suite passed 8 checks, and the MariaDB TLS static suite
passed 25. A temporary read-only DBI probe using the existing production image,
network and TLS mounts connected to MariaDB and negotiated an encrypted session.
No image rebuild is required for this Compose-only change.

The failed initialization left a partial schema (296 tables, including
`systempreferences`). It must not be treated as a completed installation:
`--no-fresh-db` can skip mandatory framework initialization. No database or
volume was reset during this investigation; decide on a fresh initialization
only after confirming that the affected production-test database has no data
that needs to be retained.

The user subsequently confirmed the database was disposable and authorized a
fresh initialization. Verified the selected project and volumes, then recreated
only `koha_kohadev` using the production start command. Both existing named
volumes were retained. Koha became healthy; mandatory MARC framework files
loaded, 367 MARC tag structures were present, the search-engine preference was
`Elasticsearch`, and OPAC and staff HTTP endpoints returned 200. A staff login
using the configured admin credentials succeeded, and production supervision
passed 68 checks. Startup logged numeric-version warnings from
`updatedatabase.pl`; those warnings have not been investigated here. The
language configuration step ran before the new schema was ready and was
skipped; additional translation packs were not baked into this image.
