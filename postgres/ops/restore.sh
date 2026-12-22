#!/bin/bash
# バックアップを新しいDBに復元する。既存のDBには触れない
# 使い方: ops/restore.sh backup/fitsdb_YYYYMMDD_HHMMSS.dump 復元先のDB名
set -euo pipefail
dump=$(realpath "${1:?バックアップファイルを指定してください}")
target=${2:?復元先のDB名を指定してください}
[[ $target =~ ^[a-z][a-z0-9_]*$ ]] || { echo "DB名には英小文字、数字、_ を使ってください" >&2; exit 1; }
cd "$(dirname "$0")/.."

docker compose exec -T db sh -c 'createdb -U "$POSTGRES_USER" -T template0 "$1"' sh "$target"
docker compose exec -T db sh -c \
  'pg_restore -U "$POSTGRES_USER" -d "$1" --exit-on-error --single-transaction' sh "$target" < "$dump"

# DB自体への権限は pg_dump に含まれないため付け直す
docker compose exec -T db sh -c 'psql -X -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1"' sh "$target" <<'SQL'
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT            ON DATABASE :"DBNAME" TO fits_reader, fits_backup;
GRANT CONNECT, TEMPORARY ON DATABASE :"DBNAME" TO fits_loader;
ANALYZE;
SQL
echo "復元しました: $target"
