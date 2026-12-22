-- 使い方:
--   sqlite3 fits.db "DROP TABLE IF EXISTS stg" ".import --csv import/sample_labels.csv stg" ".read import_labels.sql"
-- CSVは1行目の列名で作業用テーブル stg に入り、成功すると stg は消える
.bail on
PRAGMA foreign_keys = ON;
BEGIN;

INSERT OR IGNORE INTO labels (label_name)
SELECT DISTINCT label_name FROM stg WHERE label_name <> '';

-- 未登録の画像は image_id が NULL になり、NOT NULL 違反で全体が取り消される
INSERT INTO image_labels (image_id, label_id)
SELECT im.image_id, l.label_id
FROM stg s
LEFT JOIN storages    st ON st.storage_name = s.storage_name
LEFT JOIN fits_images im ON im.storage_id = st.storage_id
                        AND im.relative_path = s.relative_path
LEFT JOIN labels      l  ON l.label_name = s.label_name
WHERE true
ON CONFLICT (image_id, label_id) DO NOTHING;

SELECT 'inserted=' || changes() || ' csv_rows=' || (SELECT count(*) FROM stg);
DROP TABLE stg;
COMMIT;
