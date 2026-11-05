# 2026-11-05 — `env/.env` no longer tracked; created from `env/template.env`

Commit `9f80884`.

## Problem
`env/.env` (and a root-level `.env` symlink pointing to it) were committed, so local passwords (demo values and later user-chosen ones) entered Git, and the credential-hygiene test failed whenever the file held credentials. Beginners were also told to copy the template by hand.

## Changes
- `.gitignore`: added `env/.env` and `/.env`; both removed from the index (`git rm --cached`). Local files are untouched.
- `env/template.env`: added the missing blank `KOHA_RABBITMQ_PASS=` (the only key present in the old `.env` but absent from the template besides the two TLS client keys, which `stack-alpine.sh` writes itself).
- `stack-alpine.sh`: if the default `env/.env` is missing and the template exists, it is copied automatically (never for a custom `KOHA_ENV_FILE`).
- `scripts/use-demo-credentials.sh`: same auto-create for the default target before filling demo passwords.
- `README.md`: Step 0 explains in plain words what `env/.env` is and that it is created automatically and ignored by Git; setup text mentions the auto-creation.

## Verification
Scratch-directory run of `use-demo-credentials.sh` created `env/.env` from the template and filled 5 demo values. Full suite: 359 passed, 1 failed (host OpenSearch os01 HTTP 401, environmental), 29 skipped; credential hygiene now passes.

## Caveats
- History still contains the earlier `env/.env`; rotate any non-demo value (e.g. the passwords set on 2026-11-05) before publishing the repository.
- `stack-alpine.sh restore` still overwrites `env/.env` by design.
