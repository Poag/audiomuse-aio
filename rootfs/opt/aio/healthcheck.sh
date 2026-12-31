#!/usr/bin/env bash
/usr/lib/postgresql/15/bin/pg_isready -q -h 127.0.0.1 -p "${POSTGRES_PORT:-5432}" &&
    curl -fsS -m 5 -o /dev/null http://127.0.0.1:8000/api/health
