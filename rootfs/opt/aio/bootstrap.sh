#!/usr/bin/env bash
# Run once by supervisord: start the app only when PostgreSQL accepts our login.
set -uo pipefail

ctl() { /usr/bin/supervisorctl -c /etc/supervisor/conf.d/supervisord.conf "$@"; }
log() { echo "AIO: $*"; }
fail() { echo "AIO: ERROR: $*" >&2; ctl shutdown; exit 1; }

# Crash recovery on a large library can take a while, hence the long wait.
for ((i = 0; ; i++)); do
    /usr/lib/postgresql/15/bin/pg_isready -q -h 127.0.0.1 -p "$POSTGRES_PORT" && break
    ((i < 600)) || fail "PostgreSQL did not accept connections within 10 minutes."
    sleep 1
done

PGPASSWORD="$POSTGRES_PASSWORD" /usr/lib/postgresql/15/bin/psql -X -q -w -h 127.0.0.1 -p "$POSTGRES_PORT" \
    -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c 'SELECT 1' >/dev/null ||
    fail "cannot log in to database $POSTGRES_DB as $POSTGRES_USER. Check POSTGRES_USER, POSTGRES_DB and POSTGRES_PASSWORD."
log "PostgreSQL is ready, starting the web app"

# The web app creates and migrates the schema, so it goes before the workers.
ctl start flask || fail "the web app did not start."
for ((i = 0; i < 300; i++)); do
    curl -fsS -m 5 -o /dev/null http://127.0.0.1:8000/api/health 2>/dev/null && break
    sleep 1
done

log "starting the queue workers, maintenance and restart listener"
ctl start queue-worker-default queue-worker-high queue-maintenance config-restart-listener ||
    fail "a background service did not start."
log "all services started"
