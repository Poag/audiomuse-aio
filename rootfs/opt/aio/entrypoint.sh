#!/usr/bin/env bash
# Prepares /config, initialises PostgreSQL on first boot, then hands over to supervisord.
set -euo pipefail

CONFIG=/config
PGDATA=$CONFIG/postgres
PGSTAGE=$CONFIG/.postgres-initdb
PGBIN=/usr/lib/postgresql/15/bin
PWFILE=$CONFIG/secrets/postgres_password

log() { echo "AIO: $*"; }
die() { echo "AIO: ERROR: $*" >&2; exit 1; }

export POSTGRES_USER="${POSTGRES_USER:-audiomuse}"
export POSTGRES_DB="${POSTGRES_DB:-audiomusedb}"
export POSTGRES_PORT="${POSTGRES_PORT:-5432}"
export POSTGRES_HOST=127.0.0.1
export TEMP_DIR="${TEMP_DIR:-/app/temp_audio}"
export FLASK_HTTPS_CERT_DIR="$CONFIG/tls"

# Refuse an existing data directory we cannot safely use, before touching anything.
first_boot=false
if [[ -e $PGDATA/PG_VERSION ]]; then
    version=$(<"$PGDATA/PG_VERSION")
    [[ $version == 15 ]] || die "$PGDATA is PostgreSQL $version, this image only runs 15. Nothing was changed."
elif [[ -e $PGDATA ]] && { [[ ! -d $PGDATA ]] || [[ -n $(ls -A "$PGDATA") ]]; }; then
    die "$PGDATA exists but is not a PostgreSQL data directory. Refusing to overwrite it."
else
    first_boot=true
fi

mkdir -p "$CONFIG/secrets" "$CONFIG/plugins/web" "$CONFIG/plugins/worker" "$CONFIG/tls" "$CONFIG/backup" \
         "$TEMP_DIR/web" "$TEMP_DIR/worker"
chmod 700 "$CONFIG/secrets"
chmod o+x "$CONFIG"    # the postgres user has to traverse /config

# Password: the environment wins, then the stored file, then (first boot only) a random one.
if [[ -z ${POSTGRES_PASSWORD:-} ]]; then
    if [[ -s $PWFILE ]]; then
        POSTGRES_PASSWORD=$(<"$PWFILE")
    elif $first_boot; then
        POSTGRES_PASSWORD=$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')
        log "generated a database password in $PWFILE"
    else
        die "the database exists but $PWFILE is missing. Set POSTGRES_PASSWORD to its password."
    fi
fi
[[ $POSTGRES_PASSWORD != *$'\n'* ]] || die "POSTGRES_PASSWORD must be a single line."
export POSTGRES_PASSWORD
if $first_boot; then
    (umask 077; printf '%s' "$POSTGRES_PASSWORD" > "$PWFILE")
    chmod 600 "$PWFILE"
fi

install -d -o postgres -g postgres -m 2775 /var/run/postgresql

if $first_boot; then
    log "first boot: creating the PostgreSQL 15 cluster"
    # Build in a staging directory and rename at the end, so an interrupted first
    # boot can never leave a half-made cluster at $PGDATA.
    rm -rf "$PGSTAGE"
    install -d -o postgres -g postgres -m 700 "$PGSTAGE"
    runuser -u postgres -- "$PGBIN/initdb" -D "$PGSTAGE" -U postgres -E UTF8 --locale=C.UTF-8 \
        --auth-local=peer --auth-host=scram-sha-256 >/dev/null
    runuser -u postgres -- "$PGBIN/pg_ctl" -D "$PGSTAGE" -w -t 120 \
        -o "-c listen_addresses='' -c unix_socket_directories=/var/run/postgresql -p $POSTGRES_PORT" start >/dev/null
    # Values travel in the environment, never on a command line. The server is told
    # not to log failing statements, because one of them carries the password.
    runuser -u postgres -- "$PGBIN/psql" -X -q -v ON_ERROR_STOP=1 -p "$POSTGRES_PORT" -d postgres >/dev/null <<'SQL'
\getenv u POSTGRES_USER
\getenv p POSTGRES_PASSWORD
\getenv d POSTGRES_DB
SET log_min_error_statement = panic;
SET log_statement = 'none';
SELECT format('CREATE ROLE %I', :'u') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'u') \gexec
ALTER ROLE :"u" LOGIN SUPERUSER PASSWORD :'p';
SELECT format('CREATE DATABASE %I OWNER %I', :'d', :'u') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'d') \gexec
SQL
    runuser -u postgres -- "$PGBIN/pg_ctl" -D "$PGSTAGE" -w -t 120 -m fast stop >/dev/null
    [[ ! -d $PGDATA ]] || rmdir "$PGDATA"
    mv "$PGSTAGE" "$PGDATA"
    log "database $POSTGRES_DB and user $POSTGRES_USER created"
elif [[ $(stat -c %u "$PGDATA") != "$(id -u postgres)" ]]; then
    # A rebuilt image can give the postgres user a different uid.
    log "fixing ownership of $PGDATA"
    chown -R postgres:postgres "$PGDATA"
fi
chmod 700 "$PGDATA"

exec /usr/bin/supervisord -c /etc/supervisor/conf.d/supervisord.conf
