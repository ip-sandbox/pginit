-- 権限。設計の理由は docs/01_database_design.md の8章
SET ROLE fits_owner;

GRANT USAGE ON SCHEMA public TO fits_loader, fits_reader, fits_backup;

-- 参照用
GRANT SELECT ON ALL TABLES IN SCHEMA public TO fits_reader;

-- 取り込み用: 登録に必要な操作だけを許す
GRANT SELECT ON ALL TABLES IN SCHEMA public TO fits_loader;
GRANT INSERT ON telescopes, instruments, filters, targets, fits_images,
                feature_models, image_features, labels, image_labels TO fits_loader;
GRANT UPDATE (feature_vector, updated_at) ON image_features TO fits_loader;
GRANT DELETE ON image_labels TO fits_loader;                    -- ラベルの付け間違いを直す

-- 今後 fits_owner が作るテーブルも参照できるようにする
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO fits_reader, fits_loader;
