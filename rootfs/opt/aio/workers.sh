#!/usr/bin/env bash
# Runs AIO_DEFAULT_WORKERS copies of a worker command under one supervisord
# program. The app stops and starts programs by name, so the name has to stay.
set -uo pipefail

count=${AIO_DEFAULT_WORKERS:-1}
if ! [[ $count =~ ^([1-9]|1[0-6])$ ]]; then
    echo "AIO: AIO_DEFAULT_WORKERS must be 1 to 16, not '$count'; running 1" >&2
    count=1
fi
((count == 1)) && exec "$@"

# A worker exits on purpose after a number of jobs, so each one is restarted on
# its own without disturbing the others.
keep_running() {
    trap 'kill "$child" 2>/dev/null; wait "$child"; exit 0' TERM
    while true; do
        "$@" &
        child=$!
        wait "$child"
        sleep 1
    done
}

trap 'kill $(jobs -p) 2>/dev/null; wait; exit 0' TERM
for ((i = 0; i < count; i++)); do
    keep_running "$@" &
done
wait
