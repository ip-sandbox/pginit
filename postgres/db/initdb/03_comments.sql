-- テーブルと列の説明。psql の \d+ で読める。文言は docs/01_database_design.md の5.6にそろえる
SET ROLE fits_owner;

COMMENT ON TABLE storages IS 'FITSファイルの置き場所';
COMMENT ON COLUMN storages.storage_id IS 'ストレージの番号';
COMMENT ON COLUMN storages.storage_name IS 'ストレージ名';
COMMENT ON COLUMN storages.base_path IS '基準パス。末尾に / を付けない';

COMMENT ON TABLE telescopes IS '望遠鏡と設置場所';
COMMENT ON COLUMN telescopes.telescope_id IS '望遠鏡の番号';
COMMENT ON COLUMN telescopes.telescope_name IS '望遠鏡名';
COMMENT ON COLUMN telescopes.latitude_deg IS '緯度（度）。北緯が正';
COMMENT ON COLUMN telescopes.longitude_deg IS '経度（度）。東経が正';
COMMENT ON COLUMN telescopes.altitude_m IS '標高（メートル）';

COMMENT ON TABLE instruments IS '望遠鏡に付くカメラなどの装置';
COMMENT ON COLUMN instruments.instrument_id IS '装置の番号';
COMMENT ON COLUMN instruments.telescope_id IS '搭載する望遠鏡';
COMMENT ON COLUMN instruments.instrument_name IS '装置名';

COMMENT ON TABLE filters IS '撮影に使うフィルター';
COMMENT ON COLUMN filters.filter_id IS 'フィルターの番号';
COMMENT ON COLUMN filters.filter_name IS 'フィルター名。なしの場合は Clear';

COMMENT ON TABLE targets IS '撮影対象の天体';
COMMENT ON COLUMN targets.target_id IS '天体の番号';
COMMENT ON COLUMN targets.target_name IS '天体名';

COMMENT ON TABLE fits_images IS '画像。1行がFITSファイル1つ';
COMMENT ON COLUMN fits_images.image_id IS '画像の番号';
COMMENT ON COLUMN fits_images.storage_id IS '保管先';
COMMENT ON COLUMN fits_images.instrument_id IS '撮影した装置';
COMMENT ON COLUMN fits_images.filter_id IS '使ったフィルター';
COMMENT ON COLUMN fits_images.target_id IS '対象の天体。NULLは対象なし';
COMMENT ON COLUMN fits_images.relative_path IS '基準パスからの相対パス';
COMMENT ON COLUMN fits_images.observed_at IS '観測日時';
COMMENT ON COLUMN fits_images.exposure_sec IS '露光時間（秒）';
COMMENT ON COLUMN fits_images.width_px IS '幅（画素）';
COMMENT ON COLUMN fits_images.height_px IS '高さ（画素）';
COMMENT ON COLUMN fits_images.file_size_bytes IS 'ファイルサイズ（バイト）。NULLは未調査';
COMMENT ON COLUMN fits_images.sha256 IS 'ファイルのSHA-256。NULLは未調査';
COMMENT ON COLUMN fits_images.created_at IS '登録日時';

COMMENT ON TABLE feature_models IS '画像特徴量の抽出モデル';
COMMENT ON COLUMN feature_models.feature_model_id IS '抽出モデルの番号';
COMMENT ON COLUMN feature_models.model_name IS 'モデル名。重みを変えたら別の名前にする';
COMMENT ON COLUMN feature_models.dimension IS '次元数';
COMMENT ON COLUMN feature_models.description IS '説明';

COMMENT ON TABLE image_features IS '画像ごとの特徴ベクトル';
COMMENT ON COLUMN image_features.image_id IS '画像';
COMMENT ON COLUMN image_features.feature_model_id IS '抽出モデル';
COMMENT ON COLUMN image_features.dimension IS '次元数。整合を守るために持つ';
COMMENT ON COLUMN image_features.feature_vector IS '特徴ベクトル';
COMMENT ON COLUMN image_features.updated_at IS '登録または上書きした日時';

COMMENT ON TABLE labels IS '画像に付けるラベルの定義';
COMMENT ON COLUMN labels.label_id IS 'ラベルの番号';
COMMENT ON COLUMN labels.label_name IS 'ラベル名';
COMMENT ON COLUMN labels.description IS '説明';

COMMENT ON TABLE image_labels IS '画像に付けたラベル';
COMMENT ON COLUMN image_labels.image_id IS '画像';
COMMENT ON COLUMN image_labels.label_id IS 'ラベル';
COMMENT ON COLUMN image_labels.created_at IS 'ラベルを付けた日時';
