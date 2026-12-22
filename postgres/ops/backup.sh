#!/bin/bash
# DBをバックアップする。使い方: ops/backup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
KEEP_DAYS=${KEEP_DAYS:-7}
OUT_DIR=${BACKUP_DIR:-./backup}
mkdir -p "$OUT_DIR"
out="$OUT_DIR/fitsdb_$(date +%Y%m%d_%H%M%S).dump"

# 途中で失敗したファイルを正常なものと取り違えないよう、完了してから名前を変える
trap 'rm -f "$out.part"' EXIT
docker compose exec -T db sh -c 'pg_dump -U fits_backup -d "$POSTGRES_DB" -Fc' > "$out.part"
docker compose exec -T db pg_restore --list < "$out.part" > /dev/null   # 目次が読めることを確認
mv "$out.part" "$out"
echo "$out"

# 新しいバックアップができた後で、古いものを消す
find "$OUT_DIR" -name 'fitsdb_*.dump' -mtime +"$KEEP_DAYS" -delete
