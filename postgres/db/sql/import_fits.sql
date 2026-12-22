-- 使い方: psql -X -v csv=/import/sample.csv -f import_fits.sql
\set ON_ERROR_STOP on
\if :{?csv}
\else
  \warn 'CSVのパスを -v csv=... で指定してください'
  SELECT 1/0 AS csv_path_required;
\endif

BEGIN;
SET LOCAL timezone = 'UTC';   -- FITSのDATE-OBSに合わせ、時差表記のない時刻はUTCとみなす

CREATE TEMP TABLE stg (
  storage_name    text NOT NULL,
  relative_path   text NOT NULL,
  telescope_name  text NOT NULL,
  instrument_name text NOT NULL,
  filter_name     text NOT NULL,
  target_name     text,
  observed_at     timestamptz NOT NULL,
  exposure_sec    double precision NOT NULL,
  width_px        integer NOT NULL,
  height_px       integer NOT NULL,
  file_size_bytes bigint,
  sha256          text
) ON COMMIT DROP;

-- \copy は変数を展開しないので、コマンド全体を変数に組み立てて実行する
-- FORCE_NULL * は、引用符付きの空欄（""）もNULLとして扱う指定
\set copy_cmd '\\copy stg FROM ' :'csv' ' WITH (FORMAT csv, HEADER match, ENCODING ''UTF8'', FORCE_NULL *)'
:copy_cmd

-- 未登録のストレージは自動登録せず、エラーにして全体を取り消す
DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(DISTINCT storage_name, ', ') INTO v
  FROM stg WHERE storage_name NOT IN (SELECT storage_name FROM storages);
  IF v IS NOT NULL THEN
    RAISE EXCEPTION '未登録のストレージです: %', v;
  END IF;
END $$;

\echo '--- 新規登録されたマスタ（表記ゆれがないか確認） ---'
INSERT INTO telescopes (telescope_name)
SELECT DISTINCT telescope_name FROM stg
ON CONFLICT DO NOTHING RETURNING telescope_name;

INSERT INTO instruments (telescope_id, instrument_name)
SELECT DISTINCT t.telescope_id, s.instrument_name
FROM stg s JOIN telescopes t USING (telescope_name)
ON CONFLICT DO NOTHING
RETURNING (SELECT telescope_name FROM telescopes t
           WHERE t.telescope_id = instruments.telescope_id) AS telescope_name, instrument_name;

INSERT INTO filters (filter_name)
SELECT DISTINCT filter_name FROM stg
ON CONFLICT DO NOTHING RETURNING filter_name;

INSERT INTO targets (target_name)
SELECT DISTINCT target_name FROM stg WHERE target_name IS NOT NULL
ON CONFLICT DO NOTHING RETURNING target_name;

\echo '--- 取り込み結果 ---'
WITH ins AS (
  INSERT INTO fits_images (storage_id, instrument_id, filter_id, target_id,
    relative_path, observed_at, exposure_sec, width_px, height_px,
    file_size_bytes, sha256)
  SELECT st.storage_id, i.instrument_id, f.filter_id, tg.target_id,
    s.relative_path, s.observed_at, s.exposure_sec, s.width_px, s.height_px,
    s.file_size_bytes, s.sha256
  FROM stg s
  JOIN storages    st USING (storage_name)
  JOIN telescopes  t  USING (telescope_name)
  JOIN instruments i  ON i.telescope_id = t.telescope_id
                     AND i.instrument_name = s.instrument_name
  JOIN filters     f  USING (filter_name)
  LEFT JOIN targets tg USING (target_name)
  ON CONFLICT (storage_id, relative_path) DO NOTHING
  RETURNING 1
)
SELECT (SELECT count(*) FROM stg) AS csv_rows,
       (SELECT count(*) FROM ins) AS inserted,
       (SELECT count(*) FROM stg) - (SELECT count(*) FROM ins) AS skipped;

COMMIT;
