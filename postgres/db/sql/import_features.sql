-- 使い方: psql -X -v csv=/import/sample_features.csv -f import_features.sql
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
  model_name     text NOT NULL,
  feature_vector vector NOT NULL,
  UNIQUE (storage_name, relative_path, model_name)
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

\echo '--- 新規登録された抽出モデル（名前と次元数を確認） ---'
INSERT INTO feature_models (model_name, dimension)
SELECT DISTINCT model_name, vector_dims(feature_vector) FROM stg
ON CONFLICT (model_name) DO NOTHING RETURNING model_name, dimension;

\echo '--- 取り込み結果 ---'
-- 計算し直したベクトルで上書きする。次元数がモデルと違えばCHECK違反になる
WITH up AS (
  INSERT INTO image_features
    (image_id, feature_model_id, dimension, feature_vector, updated_at)
  SELECT im.image_id, m.feature_model_id, m.dimension, s.feature_vector, now()
  FROM stg s
  JOIN storages       st USING (storage_name)
  JOIN fits_images    im ON im.storage_id = st.storage_id
                        AND im.relative_path = s.relative_path
  JOIN feature_models m  USING (model_name)
  ON CONFLICT (image_id, feature_model_id) DO UPDATE
    SET feature_vector = EXCLUDED.feature_vector, updated_at = EXCLUDED.updated_at
  RETURNING 1
)
SELECT (SELECT count(*) FROM stg) AS csv_rows,
       (SELECT count(*) FROM up)  AS saved;

COMMIT;
