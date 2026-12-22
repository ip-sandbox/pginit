-- 検索の例。使い方: sqlite3 fits.db ".read queries.sql"
.headers on
.mode column

-- good のラベルが付いた画像
SELECT st.base_path || '/' || im.relative_path AS file_path
FROM fits_images im
JOIN storages     st USING (storage_id)
JOIN image_labels il USING (image_id)
JOIN labels       l  USING (label_id)
WHERE l.label_name = 'good';

-- img_0001 に特徴が近い画像を、近い順に5件（ユークリッド距離の2乗）
SELECT im.relative_path,
       round(sum((a.value - b.value) * (a.value - b.value)), 4) AS distance2
FROM fits_images qi
JOIN image_features q  ON q.image_id = qi.image_id
JOIN feature_models m  ON m.feature_model_id = q.feature_model_id
JOIN image_features f  ON f.feature_model_id = q.feature_model_id
                      AND f.image_id <> q.image_id
JOIN fits_images    im ON im.image_id = f.image_id
JOIN json_each(q.feature_vector) a
JOIN json_each(f.feature_vector) b ON b.key = a.key
WHERE m.model_name = 'demo_v1'
  AND qi.relative_path = '2026/12/01/img_0001.fits'
GROUP BY im.image_id
ORDER BY distance2
LIMIT 5;
