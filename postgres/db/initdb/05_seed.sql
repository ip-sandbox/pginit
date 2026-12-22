-- 初期データ。base_path は実際のFITSファイルの置き場所に合わせて直す
SET ROLE fits_owner;

INSERT INTO storages (storage_name, base_path) VALUES ('main', '/data/fits');
