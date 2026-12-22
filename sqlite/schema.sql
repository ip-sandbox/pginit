-- テーブル、索引、初期データを作る。使い方: sqlite3 fits.db ".read schema.sql"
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
