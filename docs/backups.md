# Backups

Production keeps its data in two places on the VPS: the Postgres database (`db` service) and the photos volume (`/data/photos` in `api`). `deploy/backup.sh` backs up both every night.

## The nightly job

- The CI `deploy` job copies `deploy/backup.sh` to `/opt/dating-crm/backup.sh` and installs one line in the `deploy` user's crontab, marked `# goodhour-backup`, that runs it at 03:17 UTC. Other crontab lines are left alone.
- Each run writes, in `/opt/dating-crm/backups/` (mode 700):
  - `app-<UTC time>.dump`: `pg_dump -Fc` of the `app` database.
  - `photos-<UTC time>.tgz`: the photos volume.
  - `last-success`: the time of the last run that finished.
  - `backup.log`: the output of every run.
- Every run proves its dump restores: it loads it into a throwaway container of the same image as prod's `db` (no network), and fails unless the same number of tables come back. The throwaway container is removed afterwards. Prod is only read.
- Local copies older than 14 days are deleted (`BACKUP_KEEP_DAYS`).

Check it on the VPS:

```sh
cd /opt/dating-crm
cat backups/last-success
tail -n 20 backups/backup.log
ls -lh backups/
./backup.sh    # run one now
```

## Off-box copy

A backup that lives only on the VPS is lost with the VPS. Each run also copies its two files to the Cloudflare R2 bucket `goodhour-backups`, encrypted with rclone crypt (names and contents) before they leave the server, and deletes copies there older than 30 days (`BACKUP_OFFSITE_KEEP_DAYS`). It runs only when `.env` has the lines below. They come from the GitHub secret `BACKUP_OFFSITE`, which the deploy job appends to `.env`:

```sh
# R2 > Manage API tokens: an Account API token with Object Read & Write on goodhour-backups only.
BACKUP_R2_ACCESS_KEY_ID=
BACKUP_R2_SECRET_ACCESS_KEY=
BACKUP_R2_ENDPOINT=https://<account id>.r2.cloudflarestorage.com
BACKUP_R2_BUCKET=goodhour-backups
# Encryption password and salt: any long random strings (openssl rand -hex 32).
# Keep both in your password manager: without them the copies cannot be read.
BACKUP_PASSWORD=
BACKUP_SALT=
```

## Restore

A dump holds session tokens encrypted with `TOKEN_VAULT_MASTER_KEY`. Restore it next to the same key, kept in your password manager with `PRODUCTION_ENV` (docs/deploy.md).

Into a scratch database, to look at old data without touching prod:

```sh
docker run -d --name restore-check -e POSTGRES_USER=app -e POSTGRES_DB=app -e POSTGRES_PASSWORD=x pgvector/pgvector:pg17
docker exec -i restore-check pg_restore -U app -d app --no-owner < backups/app-<time>.dump
docker exec -it restore-check psql -U app -d app
docker rm -f restore-check
```

Over production (replaces everything written since the dump; stop the app first):

```sh
cd /opt/dating-crm
docker compose stop api worker
docker compose exec -T db pg_restore -U app -d app --clean --if-exists --no-owner --exit-on-error < backups/app-<time>.dump
docker compose run --rm --no-deps -T api sh -c 'rm -rf /data/photos/* && tar xzf - -C /data/photos' < backups/photos-<time>.tgz
docker compose start api worker
```

From the off-box copy: build the same rclone variables the script writes (see the off-box section of `deploy/backup.sh`) into a file, then `docker run --rm --env-file <that file> -v "$PWD/restored:/out" rclone/rclone:1 copy offsite: /out --include '*-<time>.*'`, and restore as above.
