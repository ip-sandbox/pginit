-- 使い方:
--   sqlite3 fits.db "DROP TABLE IF EXISTS stg" ".import --csv import/sample.csv stg" ".read import_fits.sql"
-- CSVは1行目の列名で作業用テーブル stg に入り、成功すると stg は消える
.bail on
PRAGMA foreign_keys = ON;
BEGIN;

INSERT OR IGNORE INTO telescopes (telescope_name)
SELECT DISTINCT telescope_name FROM stg WHERE telescope_name <> '';

INSERT OR IGNORE INTO instruments (telescope_id, instrument_name)
SELECT DISTINCT t.telescope_id, s.instrument_name
FROM stg s JOIN telescopes t USING (telescope_name)
WHERE s.instrument_name <> '';

INSERT OR IGNORE INTO filters (filter_name)
SELECT DISTINCT filter_name FROM stg WHERE filter_name <> '';

INSERT OR IGNORE INTO targets (target_name)
SELECT DISTINCT target_name FROM stg WHERE target_name <> '';

-- 未登録のストレージや空欄の必須列は NULL になり、NOT NULL 違反で全体が取り消される
INSERT INTO fits_images (storage_id, instrument_id, filter_id, target_id,
  relative_path, observed_at, exposure_sec, width_px, height_px, file_size_bytes, sha256)
SELECT st.storage_id, i.instrument_id, f.filter_id, tg.target_id,
  s.relative_path, strftime('%Y-%m-%dT%H:%M:%fZ', s.observed_at),
  s.exposure_sec, s.width_px, s.height_px,
  NULLIF(s.file_size_bytes, ''), NULLIF(s.sha256, '')
FROM stg s
LEFT JOIN storages    st ON st.storage_name = s.storage_name
LEFT JOIN telescopes  t  ON t.telescope_name = s.telescope_name
LEFT JOIN instruments i  ON i.telescope_id = t.telescope_id
                        AND i.instrument_name = s.instrument_name
LEFT JOIN filters     f  ON f.filter_name = s.filter_name
LEFT JOIN targets     tg ON tg.target_name = s.target_name
WHERE true
ON CONFLICT (storage_id, relative_path) DO NOTHING;

SELECT 'inserted=' || changes() || ' csv_rows=' || (SELECT count(*) FROM stg);
DROP TABLE stg;
COMMIT;
