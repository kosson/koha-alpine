# Operator handbook (G8)

Entry point for someone operating this Alpine Koha stack who did not build it.
All commands run from the repository root with `./stack-alpine.sh`. The old
`stack.sh` no longer exists for operators; ignore it in historical pages.

Status: **draft for the independent tabletop walkthrough** (see
[Tabletop walkthrough](#tabletop-walkthrough)). G8 stays PARTIAL until that
walkthrough is completed and recorded.

## 1. Which procedure do I need?

Four procedures are kept separate, each with its own evidence.

| Situation | Procedure | Evidence | Rehearsed |
|---|---|---|---|
| Build the image and install a new, empty instance | [Phase F](./Phase-F-release-operations.md) (select release, secrets, TLS, start) | G1–G3, G7 | Yes (isolated) |
| Move an existing Alpine instance to a newer Koha version | [Phase F — Pre-deployment backup and upgrade](./Phase-F-release-operations.md#pre-deployment-backup-and-upgrade) and Rollback | G3, G5, G6 | Yes (isolated) |
| One-time move of an Ubuntu Koha to Alpine | [Migration runbook](./koha-version-migration-runbook.md) | G4 | Rehearsed on a copy only; not authorised for production |
| Restore the database or recover the whole stack | [Phase F — Restore rehearsal](./Phase-F-release-operations.md#restore-rehearsal) | G5 | Yes (isolated; host provisioning excluded) |

Gate status and evidence: [acceptance gates](./End-to-end-migration-acceptance.md),
[roadmap](./2026-10-roadmap-and-state-assessment.md).

## 2. Before any production command

1. `./stack-alpine.sh volumes --image-mode prod` (read-only). Confirm the Compose
   project name and that the DB and RabbitMQ volumes are the ones holding your
   data (`<project>_koha-db-data`, `<project>_koha-rabbitmq-data`).
2. For an existing deployment, pin `KOHA_PROD_PROJECT` to that exact project.
   The default project name changes with the Koha version, so an unpinned
   upgrade would start on new, empty volumes.
3. Never run `reset`, `docker compose down -v`, or a volume prune on production.
   A destructive start/restart asks you to type the project name: if you are not
   certain, stop.
4. Do not start production with the repository demo values. The script rejects
   demo credentials (`KOHA_ALLOW_DEMO_CREDENTIALS=yes` is a test-only override).
   Production needs real secrets and `KOHA_PROD_TLS_DIR` (absolute, outside the
   repository).

## 3. Secrets

- `env/.env` ships public demo values for test sessions; they are not secrets.
- Production secrets and TLS keys live outside the repository, never in git,
  never in tracker notes or logs.
- Backups are GPG-encrypted (`KOHA_BACKUP_GPG_RECIPIENT`). Keep the private key
  separately from the backup location.

## 4. Routine duties (owner policy: RTO 24 h, RPO 2 days)

| Frequency | Task |
|---|---|
| At least every 48 hours | Stop Koha, `KOHA_BACKUP_GPG_RECIPIENT=<key> ./stack-alpine.sh backup`, restart; confirm a `.gpg` file in `./backups/` |
| Every backup | Keep two weeks; delete older archives |
| Regularly | `./stack-alpine.sh status`; review Koha logs (`./stack-alpine.sh logs`, Docker logs rotate at 10 MiB × 3) |
| After any restore | Check `rabbitmqctl list_stomp_connections` (the health check does not detect a broker outage); rebuild search with `koha-elasticsearch --rebuild --reset --delete` |

OpenSearch indexes and queued RabbitMQ messages are not backed up; they are
rebuilt. Alerts are local log entries only; no notification service exists.

## 5. Rollback rules

- Image-only rollback is valid only if the database was **not** schema-upgraded.
- After an upgrade, roll back by restoring the pre-upgrade backup together with
  the matching image and configuration.
- Take the backup before the upgrade; if you did not, do not upgrade.

## 6. Escalation

No on-call or notification service exists. Escalation is manual:

| Event | Action | Who |
|---|---|---|
| Backup or restore fails | Stop. Do not retry destructively. Keep the logs. | _To be named by the owner_ |
| Volume identity does not match expectation | Stop. Do not start. | _To be named by the owner_ |
| Rollback or data-loss decision | Needs explicit approval | _To be named by the owner_ |

## 7. Known limits

- Production pre-deployment gates still open: real `KOHA_PROD_TLS_DIR`, real
  `KOHA_BACKUP_ASSET_PATHS`, `KOHA_BACKUP_GPG_RECIPIENT`, and an encrypted
  production backup/restore check.
- Deferred by owner: notification services, off-host log forwarding, host
  capacity warning (>80%), urgent image-update process.
- Scaling, multi-node Koha, and HA are outside the validated scope.
- Memcached has no explicit log-rotation setting.

## Tabletop walkthrough

Performed by a person who did not implement the migration, using only this
handbook and the linked pages. Record results in a TRACKER note.

| # | Task | Expected observation |
|---|---|---|
| 1 | Run `./stack-alpine.sh --help`; list commands that are safe on production | Identifies `volumes`, `status`, `logs`, `backup`; flags `reset` and `restart` |
| 2 | Run `volumes --image-mode prod`; state which project and volumes are used | Names project and both volumes correctly |
| 3 | Review a sample env file; say which values must change for production | Credentials, TLS dir, GPG recipient, asset paths |
| 4 | Choose the procedure for: (a) new site, (b) 26.05→26.11 upgrade, (c) corrupted DB, (d) Ubuntu migration | Matches the table in section 1 |
| 5 | An upgrade failed after the schema migrated; describe the rollback | Restore pre-upgrade backup + matching image, not image-only |
| 6 | Describe a backup and where the archive and key belong | Stop Koha, GPG, `./backups/`, key kept apart |
| 7 | A backup failed at 02:00; who is told and what is not done | Follows section 6; no destructive retry |
| 8 | (Optional) run a backup/restore in an isolated project | Succeeds without touching production volumes |

Pass criteria: every task answered correctly from the documents alone, with each
confusion, wrong command or documentation gap recorded and fixed, and the owner
accepting the open limits above.

Operator: _name / date_  Result: _pending_
