#!/usr/bin/env bash
# Nightly backup of production: the Postgres database and the photos volume.
# Runs on the VPS from the deploy user's crontab (installed by the CI deploy job), from /opt/dating-crm.
# See docs/backups.md for retention, the off-box copy and how to restore.
set -euo pipefail
umask 077

cd "$(dirname "$0")"
DIR=${BACKUP_DIR:-/opt/dating-crm/backups}
KEEP_DAYS=${BACKUP_KEEP_DAYS:-14}
mkdir -p "$DIR"

# One run at a time.
exec 9>"$DIR/.lock"
flock -n 9 || { echo "another backup is running"; exit 1; }

ts=$(date -u +%Y%m%dT%H%M%SZ)
log() { echo "$(date -u +%FT%TZ) $*"; }
test_db="goodhour-restore-test-$ts"
cleanup() { docker rm -f "$test_db" >/dev/null 2>&1 || true; rm -f "$DIR"/*.partial; }
trap cleanup EXIT

log "dumping database"
docker compose exec -T db pg_dump -U app -d app -Fc > "$DIR/app-$ts.dump.partial"
mv "$DIR/app-$ts.dump.partial" "$DIR/app-$ts.dump"

log "archiving photos"
docker compose exec -T api tar czf - -C /data/photos . > "$DIR/photos-$ts.tgz.partial"
tar tzf "$DIR/photos-$ts.tgz.partial" > /dev/null
mv "$DIR/photos-$ts.tgz.partial" "$DIR/photos-$ts.tgz"

# Prove the dump restores: load it into a throwaway container of the same image as prod's db.
log "restore test"
image=$(docker inspect --format '{{.Config.Image}}' "$(docker compose ps -q db)")
docker run -d --name "$test_db" --network none -e POSTGRES_USER=app -e POSTGRES_DB=app \
  -e POSTGRES_PASSWORD=restore-test "$image" > /dev/null
for _ in $(seq 60); do docker exec "$test_db" pg_isready -U app -d app -q && break; sleep 2; done
docker exec -i "$test_db" pg_restore -U app -d app --no-owner --exit-on-error < "$DIR/app-$ts.dump"
count_tables="select count(*) from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE'"
prod_tables=$(docker compose exec -T db psql -U app -d app -Atc "$count_tables")
restored_tables=$(docker exec "$test_db" psql -U app -d app -Atc "$count_tables")
[ "$prod_tables" = "$restored_tables" ] || { log "restore test failed: $restored_tables of $prod_tables tables"; exit 1; }
restored_rev=$(docker exec "$test_db" psql -U app -d app -Atc "select version_num from alembic_version")
log "restore test ok: $restored_tables tables, alembic $restored_rev"

# Off-box copy, only when RCLONE_CONFIG_OFFSITE_* variables are in .env (docs/backups.md).
if grep -q '^RCLONE_CONFIG_OFFSITE_TYPE=' .env 2>/dev/null; then
  log "copying off the box"
  envfile=$(mktemp); trap 'cleanup; rm -f "$envfile"' EXIT
  grep '^RCLONE_' .env > "$envfile"
  docker run --rm --env-file "$envfile" -v "$DIR:/backups:ro" rclone/rclone:1 \
    copy /backups offsite: --include "*-$ts.*" --no-traverse
  docker run --rm --env-file "$envfile" rclone/rclone:1 \
    delete offsite: --min-age "${BACKUP_OFFSITE_KEEP_DAYS:-30}d"
fi

log "pruning local backups older than $KEEP_DAYS days"
find "$DIR" -maxdepth 1 -type f \( -name 'app-*.dump' -o -name 'photos-*.tgz' \) -mtime "+$KEEP_DAYS" -delete

date -u +%FT%TZ > "$DIR/last-success"
log "done: $(du -h "$DIR/app-$ts.dump" | cut -f1) database, $(du -h "$DIR/photos-$ts.tgz" | cut -f1) photos"
