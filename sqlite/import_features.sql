-- 使い方:
--   sqlite3 fits.db "DROP TABLE IF EXISTS stg" ".import --csv import/sample_features.csv stg" ".read import_features.sql"
-- CSVは1行目の列名で作業用テーブル stg に入り、成功すると stg は消える
.bail on
PRAGMA foreign_keys = ON;
BEGIN;

INSERT OR IGNORE INTO feature_models (model_name, dimension)
SELECT model_name, json_array_length(feature_vector) FROM stg WHERE model_name <> '';

-- 未登録の画像は image_id が NULL になり、NOT NULL 違反で全体が取り消される
INSERT INTO image_features (image_id, feature_model_id, dimension, feature_vector)
SELECT im.image_id, m.feature_model_id, m.dimension, s.feature_vector
FROM stg s
LEFT JOIN storages       st ON st.storage_name = s.storage_name
LEFT JOIN fits_images    im ON im.storage_id = st.storage_id
                           AND im.relative_path = s.relative_path
LEFT JOIN feature_models m  ON m.model_name = s.model_name
WHERE true
ON CONFLICT (image_id, feature_model_id) DO UPDATE
  SET feature_vector = excluded.feature_vector, updated_at = CURRENT_TIMESTAMP;

SELECT 'saved=' || changes() || ' csv_rows=' || (SELECT count(*) FROM stg);
DROP TABLE stg;
COMMIT;
