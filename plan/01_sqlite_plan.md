# SQLite模擬版 作業計画書

置き場所: リポジトリの `plan/01_sqlite_plan.md`
実施する時期: `00_plan.md` の段階7（本体が完成した後）

## 1. 目的

Dockerが使えない環境でも、テーブルを作り、CSVを取り込み、検索するまでの流れを体験できるようにする。学習用のおまけであり、本体と同じ品質や機能は目指さない。

- 必要なものは `sqlite3` コマンドだけとする。サーバーもインストール作業も要らない。
- テーブル名と列名、CSVの形式は本体にそろえる。
- 本体の変更に合わせて自動で追従する仕組みは作らない。
- `postgres/` の中には何も書き足さない。

## 2. 成果物

```
sqlite/
├── README.md               使い方、本体との違い
├── schema.sql              テーブル、索引、初期データ
├── import_fits.sql         画像の取り込み
├── import_features.sql     画像特徴量の取り込み
├── import_labels.sql       ラベルの取り込み
├── queries.sql             検索の例（動作確認を兼ねる）
├── import/                 サンプルCSV 3つ（本体のコピー）
└── tests/
    ├── test_spec.md        試験項目と結果
    ├── run_tests.sh        試験を一括で実行する
    └── data/               試験用CSV
```

作成されるDBファイル（`*.db`）は `.gitignore` に入れる。

## 3. 使い方

`sqlite/` で実行する。`fits.db` を消せば、最初からやり直せる。

```bash
# DBを作る
sqlite3 fits.db ".read schema.sql"

# CSVを取り込む（パスを替えるだけで別のCSVも使える）
sqlite3 fits.db "DROP TABLE IF EXISTS stg" ".import --csv import/sample.csv stg" ".read import_fits.sql"
sqlite3 fits.db "DROP TABLE IF EXISTS stg" ".import --csv import/sample_features.csv stg" ".read import_features.sql"
sqlite3 fits.db "DROP TABLE IF EXISTS stg" ".import --csv import/sample_labels.csv stg" ".read import_labels.sql"

# 検索する
sqlite3 fits.db ".read queries.sql"
```

パスに空白があるときは、`".import --csv 'my data.csv' stg"` のように `'` で囲む。

## 4. 本体との違い（README.md に書く内容）

| 項目 | 本体 | SQLite版 |
|---|---|---|
| 特徴ベクトル | `vector` 型 | JSON配列の文字列 |
| 類似検索 | コサイン距離 | ユークリッド距離の2乗をSQLで計算する。順位が本体と変わることがある |
| 日時 | `timestamptz` 型 | UTCにそろえた文字列 |
| 型の検査 | 型が合わない値は必ずエラー | 検査が緩いため、主な列だけCHECK制約で補う |
| 外部キー | 常に有効 | 接続のたびに `PRAGMA foreign_keys = ON;` が必要 |
| 取り込み用の表 | 一時テーブル | 普通のテーブル `stg`。失敗すると残るが、次の取り込みで消える |
| エラーの表示 | 未登録の名前を示す | 制約違反としてだけ表示する |
| CSVの列順 | 固定 | 列名で対応させるので、順番は問わない |

どちらも、取り込みに失敗したら全件を取り消す。

## 5. 土台にするコード

### schema.sql

```sql
.bail on
PRAGMA foreign_keys = ON;
BEGIN;

CREATE TABLE storages (
  storage_id   INTEGER PRIMARY KEY,
  storage_name TEXT NOT NULL UNIQUE,
  base_path    TEXT NOT NULL
);

CREATE TABLE telescopes (
  telescope_id   INTEGER PRIMARY KEY,
  telescope_name TEXT NOT NULL UNIQUE,
  latitude_deg   REAL CHECK (latitude_deg  BETWEEN  -90 AND  90),
  longitude_deg  REAL CHECK (longitude_deg BETWEEN -180 AND 180),
  altitude_m     REAL
);

CREATE TABLE instruments (
  instrument_id   INTEGER PRIMARY KEY,
  telescope_id    INTEGER NOT NULL REFERENCES telescopes,
  instrument_name TEXT NOT NULL,
  UNIQUE (telescope_id, instrument_name)
);

CREATE TABLE filters (
  filter_id   INTEGER PRIMARY KEY,
  filter_name TEXT NOT NULL UNIQUE
);

CREATE TABLE targets (
  target_id   INTEGER PRIMARY KEY,
  target_name TEXT NOT NULL UNIQUE
);

CREATE TABLE fits_images (
  image_id        INTEGER PRIMARY KEY,
  storage_id      INTEGER NOT NULL REFERENCES storages,
  instrument_id   INTEGER NOT NULL REFERENCES instruments,
  filter_id       INTEGER NOT NULL REFERENCES filters,
  target_id       INTEGER          REFERENCES targets,
  relative_path   TEXT NOT NULL,
  observed_at     TEXT NOT NULL,   -- UTC。例: 2026-12-01T12:34:56.789Z
  exposure_sec    REAL    NOT NULL CHECK (typeof(exposure_sec) = 'real'    AND exposure_sec >= 0),
  width_px        INTEGER NOT NULL CHECK (typeof(width_px)     = 'integer' AND width_px  > 0),
  height_px       INTEGER NOT NULL CHECK (typeof(height_px)    = 'integer' AND height_px > 0),
  file_size_bytes INTEGER CHECK (file_size_bytes > 0),
  sha256          TEXT    CHECK (length(sha256) = 64),
  created_at      TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE (storage_id, relative_path),
  CHECK (relative_path <> '' AND relative_path NOT LIKE '/%'
         AND '/' || relative_path || '/' NOT LIKE '%/../%')
);

CREATE TABLE feature_models (
  feature_model_id INTEGER PRIMARY KEY,
  model_name       TEXT NOT NULL UNIQUE,
  dimension        INTEGER NOT NULL CHECK (dimension > 0),
  description      TEXT,
  UNIQUE (feature_model_id, dimension)
);

CREATE TABLE image_features (
  image_id         INTEGER NOT NULL REFERENCES fits_images ON DELETE CASCADE,
  feature_model_id INTEGER NOT NULL,
  dimension        INTEGER NOT NULL,
  feature_vector   TEXT NOT NULL,   -- JSON配列。例: [0.12,0.80]
  updated_at       TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (image_id, feature_model_id),
  FOREIGN KEY (feature_model_id, dimension)
    REFERENCES feature_models (feature_model_id, dimension),
  CHECK (json_valid(feature_vector) AND json_array_length(feature_vector) = dimension)
);

CREATE TABLE labels (
  label_id    INTEGER PRIMARY KEY,
  label_name  TEXT NOT NULL UNIQUE,
  description TEXT
);

CREATE TABLE image_labels (
  image_id   INTEGER NOT NULL REFERENCES fits_images ON DELETE CASCADE,
  label_id   INTEGER NOT NULL REFERENCES labels,
  created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (image_id, label_id)
);

CREATE INDEX idx_fits_images_instrument ON fits_images (instrument_id);
CREATE INDEX idx_fits_images_filter     ON fits_images (filter_id);
CREATE INDEX idx_fits_images_target     ON fits_images (target_id);
CREATE INDEX idx_fits_images_observed   ON fits_images (observed_at);
CREATE INDEX idx_image_features_model   ON image_features (feature_model_id);
CREATE INDEX idx_image_labels_label     ON image_labels (label_id);

INSERT INTO storages (storage_name, base_path) VALUES ('main', '/data/fits');

COMMIT;
```

### import_fits.sql

```sql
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
```

### import_features.sql

```sql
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
```

### import_labels.sql

```sql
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
```

### queries.sql

```sql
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
```

## 6. 試験項目

| 番号 | 内容 | 期待結果 |
|---|---|---|
| S-01 | `schema.sql` を実行する | 10テーブルができる |
| S-02 | サンプルの画像CSVを取り込む | 3件登録 |
| S-03 | 同じCSVをもう一度取り込む | 登録0件。件数は変わらない |
| S-04 | 時差 `+09:00` を付けた日時 | UTCに直して登録される |
| S-05 | 未登録のストレージ名、負の露光時間、数字でない露光時間、`..` を含むパス | どれもエラー。1件も登録されない |
| S-06 | 列名が違うCSV、存在しないCSV | どちらもエラー。終了コードが0以外 |
| S-07 | 特徴量のサンプルCSVを取り込む | 3件登録。2回目は上書きされ、件数は変わらない |
| S-08 | モデルと次元数が違うベクトル | エラー。1件も登録されない |
| S-09 | ラベルのサンプルCSVを取り込む | 3件登録。2回目は登録0件 |
| S-10 | 未登録の画像を指す特徴量とラベル | どちらもエラー。1件も登録されない |
| S-11 | `queries.sql` を実行する | `good` の画像と、特徴が近い順の画像が表示される |
| S-12 | 使われているラベルを消す | 外部キー違反 |
| S-13 | 画像を1件消す | その画像の特徴量とラベルも消える |

`run_tests.sh` は一時ファイルのDBで試験し、`fits.db` に触れない。

## 7. 完了の条件

- S-01からS-13がすべて合格し、`test_spec.md` に結果が記録されている。
- 3章のコマンドを上から順に実行し、最後まで通る。
- `grep -ri sqlite postgres/` の結果が0件である。

## 8. この計画書のコードの確認状況

段階7で、SQLite 3.45.1を使ってS-01からS-13を実施し、すべて合格した（`sqlite/tests/test_spec.md`）。計画書の作成時には3.34.1でも確認している。Windowsでは未確認。Claude Code on the webに `sqlite3` コマンドがなければ、`apt-get install sqlite3` で入れる。
