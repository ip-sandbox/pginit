-- テーブル、制約、索引。設計の理由は docs/01_database_design.md の5章
SET ROLE fits_owner;

CREATE TABLE storages (
  storage_id   integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  storage_name text NOT NULL UNIQUE,
  base_path    text NOT NULL
);

CREATE TABLE telescopes (
  telescope_id   integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  telescope_name text NOT NULL UNIQUE,
  latitude_deg   double precision CHECK (latitude_deg  BETWEEN  -90 AND  90),
  longitude_deg  double precision CHECK (longitude_deg BETWEEN -180 AND 180),
  altitude_m     double precision
);

CREATE TABLE instruments (
  instrument_id   integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  telescope_id    integer NOT NULL REFERENCES telescopes,
  instrument_name text NOT NULL,
  UNIQUE (telescope_id, instrument_name)
);

CREATE TABLE filters (
  filter_id   integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  filter_name text NOT NULL UNIQUE
);

CREATE TABLE targets (
  target_id   integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  target_name text NOT NULL UNIQUE
);

CREATE TABLE fits_images (
  image_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  storage_id      integer NOT NULL REFERENCES storages,
  instrument_id   integer NOT NULL REFERENCES instruments,
  filter_id       integer NOT NULL REFERENCES filters,
  target_id       integer          REFERENCES targets,
  relative_path   text NOT NULL,
  observed_at     timestamptz NOT NULL,
  exposure_sec    double precision NOT NULL
                    CHECK (exposure_sec >= 0 AND exposure_sec < 'Infinity'),   -- NaN と無限大も拒否する
  width_px        integer NOT NULL CHECK (width_px  > 0),
  height_px       integer NOT NULL CHECK (height_px > 0),
  file_size_bytes bigint CHECK (file_size_bytes > 0),
  sha256          text   CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (storage_id, relative_path),
  CHECK (relative_path <> '' AND relative_path !~ '(^/|(^|/)\.\.(/|$))')
);

-- 外部キー列には索引が自動作成されないため明示する
-- （storage_id は UNIQUE (storage_id, relative_path) の索引で賄える）
CREATE INDEX ON fits_images (instrument_id);
CREATE INDEX ON fits_images (filter_id);
CREATE INDEX ON fits_images (target_id);
CREATE INDEX ON fits_images (observed_at);

-- 画像特徴量: 抽出モデルの定義と、画像ごとの特徴ベクトル
CREATE TABLE feature_models (
  feature_model_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  model_name       text NOT NULL UNIQUE,
  dimension        integer NOT NULL CHECK (dimension > 0),
  description      text,
  UNIQUE (feature_model_id, dimension)   -- image_features の複合外部キーの参照先
);

CREATE TABLE image_features (
  image_id         bigint  NOT NULL REFERENCES fits_images ON DELETE CASCADE,
  feature_model_id integer NOT NULL,
  dimension        integer NOT NULL,
  feature_vector   vector  NOT NULL,
  updated_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (image_id, feature_model_id),
  -- 次元数がモデルの定義と一致することを保証する
  FOREIGN KEY (feature_model_id, dimension)
    REFERENCES feature_models (feature_model_id, dimension),
  CHECK (vector_dims(feature_vector) = dimension)
);
CREATE INDEX ON image_features (feature_model_id);

-- ラベル: ラベルの定義と、画像への付与（多対多）
CREATE TABLE labels (
  label_id    integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  label_name  text NOT NULL UNIQUE,
  description text
);

CREATE TABLE image_labels (
  image_id   bigint  NOT NULL REFERENCES fits_images ON DELETE CASCADE,
  label_id   integer NOT NULL REFERENCES labels,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (image_id, label_id)
);
CREATE INDEX ON image_labels (label_id);
