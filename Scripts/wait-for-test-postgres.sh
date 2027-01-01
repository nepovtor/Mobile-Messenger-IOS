#!/usr/bin/env bash
# Wait for the final, TCP-listening postmaster in a disposable Docker fixture.
# The official postgres image starts a temporary Unix-socket-only server during
# initialization. Checking its socket can race shutdown and lose the first SQL
# connection (or migration). Do not print container logs/secrets on failure.
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 || ! "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ || ! "$2" =~ ^[a-zA-Z0-9_]+$ ]]; then
  echo "Usage: $0 <fixture-container> <database> [attempts]" >&2
  exit 2
fi

container="$1"
database="$2"
attempts="${3:-60}"
if [[ ! "$attempts" =~ ^[1-9][0-9]*$ ]] || (( attempts > 600 )); then
  echo "Invalid readiness attempt limit" >&2
  exit 2
fi

for ((attempt = 1; attempt <= attempts; attempt++)); do
  if docker exec "$container" pg_isready \
      -h 127.0.0.1 -p 5432 -U postgres -d "$database" -t 1 >/dev/null 2>&1; then
    exit 0
  fi
  if (( attempt < attempts )); then
    sleep 0.5
  fi
done

echo "Disposable PostgreSQL fixture did not become TCP-ready ($container)" >&2
exit 1
