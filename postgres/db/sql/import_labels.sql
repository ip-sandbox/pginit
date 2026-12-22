-- 使い方: psql -X -v csv=/import/sample_labels.csv -f import_labels.sql
\set ON_ERROR_STOP on
\if :{?csv}
\else
  \warn 'CSVのパスを -v csv=... で指定してください'
  SELECT 1/0 AS csv_path_required;
\endif

BEGIN;

CREATE TEMP TABLE stg (
  storage_name  text NOT NULL,
  relative_path text NOT NULL,
  label_name    text NOT NULL
) ON COMMIT DROP;

\set copy_cmd '\\copy stg FROM ' :'csv' ' WITH (FORMAT csv, HEADER match, ENCODING ''UTF8'', FORCE_NULL *)'
:copy_cmd

-- 未登録の画像があれば、エラーにして全体を取り消す
DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(DISTINCT s.storage_name || ':' || s.relative_path, ', ') INTO v
  FROM stg s
  WHERE NOT EXISTS (
    SELECT 1 FROM fits_images im JOIN storages st USING (storage_id)
    WHERE st.storage_name = s.storage_name AND im.relative_path = s.relative_path);
  IF v IS NOT NULL THEN
    RAISE EXCEPTION '未登録の画像です: %', v;
  END IF;
END $$;

\echo '--- 新規登録されたラベル名（表記ゆれがないか確認） ---'
INSERT INTO labels (label_name)
SELECT DISTINCT label_name FROM stg
ON CONFLICT DO NOTHING RETURNING label_name;

\echo '--- 取り込み結果 ---'
WITH ins AS (
  INSERT INTO image_labels (image_id, label_id)
  SELECT im.image_id, m.label_id
  FROM stg s
  JOIN storages    st USING (storage_name)
  JOIN fits_images im ON im.storage_id = st.storage_id
                     AND im.relative_path = s.relative_path
  JOIN labels      m  USING (label_name)
  ON CONFLICT DO NOTHING
  RETURNING 1
)
SELECT (SELECT count(*) FROM stg) AS csv_rows,
       (SELECT count(*) FROM ins) AS inserted,
       (SELECT count(*) FROM stg) - (SELECT count(*) FROM ins) AS skipped;

COMMIT;
