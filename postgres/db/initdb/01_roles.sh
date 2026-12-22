#!/bin/bash
# 拡張機能とロールを作る。管理者（POSTGRES_USER）として実行される
set -euo pipefail
export LOADER_PASSWORD READER_PASSWORD BACKUP_PASSWORD

psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<'SQL'
\getenv loader_pw LOADER_PASSWORD
\getenv reader_pw READER_PASSWORD
\getenv backup_pw BACKUP_PASSWORD

CREATE EXTENSION IF NOT EXISTS vector;

-- compose.yaml の log_statement=ddl は初期化中にも効く。パスワードをログに残さないよう、この接続だけ止める
SET log_statement = 'none';
SET log_min_duration_statement = -1;
SET log_min_error_statement = 'panic';

CREATE ROLE fits_owner  NOLOGIN;                                -- テーブルの所有者
CREATE ROLE fits_loader LOGIN PASSWORD :'loader_pw' CONNECTION LIMIT 5;
CREATE ROLE fits_reader LOGIN PASSWORD :'reader_pw' CONNECTION LIMIT 20;
CREATE ROLE fits_backup LOGIN PASSWORD :'backup_pw' CONNECTION LIMIT 2;
GRANT pg_read_all_data TO fits_backup;

ALTER ROLE fits_reader SET default_transaction_read_only = on;  -- 誤操作の予防（本来の防御は権限）
ALTER ROLE fits_reader SET statement_timeout = '30s';

ALTER SCHEMA public OWNER TO fits_owner;
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT            ON DATABASE :"DBNAME" TO fits_reader, fits_backup;
GRANT CONNECT, TEMPORARY ON DATABASE :"DBNAME" TO fits_loader;  -- 取り込みで一時テーブルを使う
SQL
