# FITS画像管理データベース 作業計画書

対象: Claude Code on the web で作業するClaude、審査担当のサブエージェント、最後に確認する人
置き場所: リポジトリの `plan/00_plan.md`

## 1. 目的と範囲

FITS画像の情報を蓄積するPostgreSQLを、Docker上に構築する。勉強用のリポジトリなので、独自の工夫より一般的なDB設計の手順と書き方を優先する。

**守ること**

- FITSファイルの実体はDBに入れない。DBの外のストレージに置き、DBにはパスを登録する。
- 主テーブルから2つ以上のテーブルへ外部キーを張る。
- 画像ごとに、画像特徴量とラベルをそれぞれ複数登録できる。
- CSVのパスを1つ渡すだけで、関連するテーブルすべてに登録できる `.sql` を用意する。

**今回は作らないもの**

- FITSヘッダーを読んでCSVを作るプログラム
- 画像特徴量を計算するプログラム、ラベルを自動で付けるプログラム
- FITSファイルの存在確認やコピー（DBからはファイルが見えないため）
- Webアプリ、API
- バックアップの定期実行の登録、レプリケーション、任意の時点への復旧（検討した結果は設計書に書く）

## 2. 成果物

本体の `postgres/` と、学習用のおまけの `sqlite/` を最上位で分ける。互いのファイルは参照しない。

```
.
├── README.md                        入口。2つのディレクトリへの案内だけを書く
├── CLAUDE.md                        作業ルール（11章の内容）
├── .gitignore
├── .claude/agents/
│   └── stage-reviewer.md            審査担当のサブエージェント（9章）
├── plan/
│   ├── 00_plan.md                   この計画書
│   ├── 01_sqlite_plan.md            SQLite模擬版の計画書
│   └── reviews/                     段階ごとの審査記録（stage1.md から stage7.md）
│
├── postgres/                        ── 本体 ──
│   ├── README.md                    概要と最短の起動手順
│   ├── compose.yaml
│   ├── .env.example                 接続情報のひな形（.env はコミットしない）
│   ├── db/
│   │   ├── Dockerfile
│   │   ├── initdb/                  初回起動時に番号順で自動実行される
│   │   │   ├── 01_roles.sh          拡張機能とロール
│   │   │   ├── 02_schema.sql        テーブル、制約、索引
│   │   │   ├── 03_comments.sql      テーブルと列の説明（COMMENT ON）
│   │   │   ├── 04_grants.sql        権限
│   │   │   └── 05_seed.sql          初期データ
│   │   └── sql/
│   │       ├── import_fits.sql      画像の取り込み
│   │       ├── import_features.sql  画像特徴量の取り込み
│   │       └── import_labels.sql    ラベルの取り込み
│   ├── import/                      sample.csv、sample_features.csv、sample_labels.csv
│   ├── ops/                         backup.sh、restore.sh
│   ├── backup/                      バックアップの保存先（中身はコミットしない）
│   ├── tests/
│   │   ├── run_tests.sh             試験を一括で実行する
│   │   └── data/                    異常系を含む試験用CSV
│   └── docs/
│       ├── 01_database_design.md    データベース設計書
│       ├── 02_setup_guide.md        構築手順書
│       └── 03_test_spec.md          試験仕様書（結果の記入欄を含む）
│
└── sqlite/                          ── おまけ。中身は 01_sqlite_plan.md を参照 ──
```

**混ぜないための決まり**

- `postgres/` の中では、文書にもコードにもSQLiteの話を書かない。設計書はPostgreSQLの都合だけで書き切る。
- SQLiteとの違いの説明は、すべて `sqlite/README.md` に書く。
- SQLiteに合わせるために、本体の設計を変えない。

## 3. 決めたこと

| 項目 | 決定 | 理由 |
|---|---|---|
| DB | PostgreSQL 18と `pgvector`（イメージ `pgvector/pgvector:pg18`） | 公式の `postgres` イメージにベクトル検索の拡張を加えたもの。初期化の仕組みは公式と同じ |
| 正規化 | 第3正規形 | 望遠鏡名などの重複と表記ゆれを防ぐ |
| 主キー | `GENERATED ALWAYS AS IDENTITY` の代替キー | 名前が変わっても参照が壊れない。業務上の一意性はUNIQUE制約で守る |
| ファイルパス | `storages.base_path` と `fits_images.relative_path` に分ける | ストレージを移したときの変更が1行で済む |
| 日時 | `timestamptz`。CSVに時差表記がなければUTCとみなす | FITSの観測時刻はUTCで書かれることが多い |
| マスタの登録 | 望遠鏡、装置、フィルター、天体、特徴量の抽出モデル、ラベル名は、取り込み時に未登録なら自動で追加する | CSVを1つ渡すだけで済ませるため |
| ストレージの登録 | 自動では追加せず、未登録ならエラーにする | `base_path` がCSVにないため |
| 同じ画像、同じラベルの再取り込み | 上書きせずに飛ばし、件数を表示する | 同じCSVを二度流しても壊れない |
| 同じ特徴量の再取り込み | 新しい値で上書きし、`updated_at` を更新する | 計算し直した値を反映するため |
| 特徴量の持ち方 | 画像1枚と抽出モデル1つの組を1行とし、`vector` 型に全要素を入れる | 数百個の数値は常に一組で使い、距離の計算もそのまま行える |
| 特徴量の次元数 | モデルごとに登録し、違う次元数のベクトルは拒否する | 次元数が違うと比較できない。モデルごとに次元数が違ってもよい |
| ラベルの持ち方 | 画像とラベルの多対多 | 1枚に複数のラベルを付けられる |
| 画像の行を消したとき | その画像の特徴量とラベルも一緒に消す | 画像なしでは意味を持たないため |
| 取り込みのエラー | 1行でも不正なら全件を取り消す | 途中まで入った状態を残さない |

自動追加には、CSVの誤字がそのままマスタに入る弱点がある。そこで、新しく追加した名前を取り込みのたびに画面へ表示する。

## 4. データベース設計書の構成

設計書は、要件から概念、論理、物理の順に具体化し、その後に非機能と運用の設計を続ける。前の章で決めたことを次の章で詳しくし、各章に「なぜそうしたか」を書く。土台になる内容は、この計画書の5章から8章にある。

| 章 | 書くこと |
|---|---|
| 1 はじめに | 目的、範囲、用語、前提 |
| 2 要件 | 機能要件、データ量と利用者数の想定、非機能の目標値（この計画書の8章の表） |
| 3 概念設計 | 業務で扱うもの（エンティティ）と関係、業務のルール、概念ER図。型、主キー、製品の都合は書かない |
| 4 論理設計 | 属性、主キーと外部キー、多対多の分解、正規化の過程、論理ER図、NULLの方針、どの処理がどの表を読み書きするかの表（CRUD図） |
| 5 物理設計 | 命名規則、データ型とその理由、テーブル定義、制約、索引と対象の検索、削除時の動作、容量の見積もり、文字コード、設定値 |
| 6 性能設計 | 主な検索と目標時間、実行計画の確認結果、件数が増えたときの対策 |
| 7 可用性設計 | 停止の許容範囲、障害ごとの影響と復旧方法、採用しない構成とその理由 |
| 8 ユーザーと権限の設計 | ロールの一覧、権限の表、パスワードの管理 |
| 9 セキュリティ設計 | 守る対象、想定する脅威と対策、残るリスク |
| 10 バックアップと復旧の設計 | 対象、方式、頻度、保存期間、復元手順、復元の確認方法 |
| 11 運用と保守の設計 | 監視項目、ログ、統計情報の更新、バージョンの更新、テーブル変更の進め方 |
| 12 外部との受け渡し | CSVの列とテーブルの対応、エラー時の動作、検索の例 |
| 13 要件との対応表 | 要件、設計の章、試験番号の対応。漏れがないかを確かめる |

**概念、論理、物理で特に示すこと**

- **概念設計**: 「画像は1台の装置で撮影される」「1枚の画像に複数のラベルが付く」のような文で関係を表す。画像とラベル、画像と抽出モデルは、この段階では多対多のまま描く。
- **論理設計**: この計画書の6章の画像CSVを正規化前の表とみなし、第1、第2、第3正規形へ分ける過程を実例で示す。多対多は `image_labels` と `image_features` に分解する。
- **物理設計**: ここで初めてPostgreSQLの型、代替キー、索引、`vector` 型を決める。`dimension` の重複のように、正規形から意図して外した点と理由も書く。

ER図は、概念（エンティティ名と関係だけ）、論理（属性とキーまで）、物理（テーブル名、列名、型）の3つを分けて描く。

## 5. テーブル設計

```mermaid
erDiagram
    storages    ||--o{ fits_images : "保管する"
    instruments ||--o{ fits_images : "撮影する"
    filters     ||--o{ fits_images : "使われる"
    targets     |o--o{ fits_images : "写る"
    telescopes  ||--o{ instruments : "搭載する"
    fits_images ||--o{ image_features : "値を持つ"
    feature_models ||--o{ image_features : "抽出する"
    fits_images ||--o{ image_labels : "付けられる"
    labels      ||--o{ image_labels : "使われる"
```

| テーブル | 役割 | 一意にする列 |
|---|---|---|
| `fits_images` | 主テーブル。画像1枚が1行 | `storage_id` と `relative_path` |
| `storages` | ファイル置き場と基準パス | `storage_name` |
| `telescopes` | 望遠鏡と設置場所 | `telescope_name` |
| `instruments` | 望遠鏡に付くカメラなどの装置 | `telescope_id` と `instrument_name` |
| `filters` | フィルター。なしの場合は `Clear` | `filter_name` |
| `targets` | 撮影対象の天体。画像側はNULL可 | `target_name` |
| `feature_models` | 特徴量の抽出モデルと次元数 | `model_name` |
| `image_features` | 画像ごとの特徴ベクトル | `image_id` と `feature_model_id` |
| `labels` | ラベルの名前と説明 | `label_name` |
| `image_labels` | 画像に付けたラベル | `image_id` と `label_id` |

主テーブルは4つのテーブルを直接参照する。望遠鏡は装置から決まるので、`fits_images` には持たせない。参照されているマスタの行は消せない。画像を消したときは、その特徴量とラベルだけを連動して消す（`ON DELETE CASCADE`）。

### 特徴量とラベルの使い分け

- **特徴量**は、深層学習の埋め込みのように、数百個の数値を一組で扱うベクトル。モデルや重みを変えたら、`resnet50_v2` のように別のモデル名にする。
- **ラベル**は画像の分類で、`good`、`cloudy` などを入れる。

次元数の一致は、`image_features` にも `dimension` を持たせ、CHECK制約と複合外部キーを組み合わせて保証する。`dimension` はモデルから決まる値なので正規化の面では重複だが、トリガーを使わずに制約だけで守れる利点を取る。この判断を設計書に書く。

近似検索の索引（HNSW）は、今回は作らない。索引なしでも正確な結果が得られ、件数が増えて遅くなってから、モデルごとに次元数を固定した部分索引として追加できる。

### 02_schema.sql

```sql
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
```

### 05_seed.sql

```sql
SET ROLE fits_owner;

INSERT INTO storages (storage_name, base_path) VALUES ('main', '/data/fits');
```

## 6. CSV取り込み

CSVは3種類あり、それぞれ専用の `.sql` に渡す。特徴量とラベルは画像より後から決まることが多く、1枚に付く数も決まらないため、画像のCSVとは分ける。

| 順番 | SQL | CSVの1行 |
|---|---|---|
| 1 | `import_fits.sql` | 画像1枚 |
| 2 | `import_features.sql` | 画像1枚と抽出モデル1つの特徴ベクトル |
| 2 | `import_labels.sql` | 画像1枚のラベル1つ |

画像を先に登録する。未登録の画像を指した特徴量やラベルはエラーにする。

### 画像のCSV

3種類とも文字コードはUTF-8、1行目は見出しとし、列名と順番を固定する。

```csv
storage_name,relative_path,telescope_name,instrument_name,filter_name,target_name,observed_at,exposure_sec,width_px,height_px,file_size_bytes,sha256
main,2026/12/01/img_0001.fits,TEL-A,CAM-1,V,M31,2026-12-01T12:34:56.789,30,2048,2048,8392320,
main,2026/12/01/img_0002.fits,TEL-A,CAM-1,R,M31,2026-12-01T12:36:10.000,30,2048,2048,8392320,
main,2026/12/01/img_0003.fits,TEL-B,CAM-1,Clear,,2026-12-01T13:00:00.000,5.5,1024,1024,2102400,
```

- `target_name`、`file_size_bytes`、`sha256` は空欄にできる。ほかは必須。
- `relative_path` は基準パスからの相対パス。先頭の `/` と `..` は使えない。

### 特徴量のCSV

```csv
storage_name,relative_path,model_name,feature_vector
main,2026/12/01/img_0001.fits,demo_v1,"[0.12,0.80,0.05,0.31]"
main,2026/12/01/img_0002.fits,demo_v1,"[0.10,0.78,0.07,0.35]"
main,2026/12/01/img_0003.fits,demo_v1,"[0.90,0.02,0.44,0.01]"
```

全列が必須。サンプルは見やすさのため4次元にしている。

- ベクトルは `[` と `]` で囲み、要素をカンマで区切る。カンマを含むので、全体を `"` で囲む。
- `NaN` と無限大は登録できない。
- 新しいモデル名は、そのベクトルの長さを次元数として自動登録する。
- 登録済みのモデルと次元数が違う行や、同じ画像と同じモデルの行が2つあるCSVは、エラーにする。

### ラベルのCSV

```csv
storage_name,relative_path,label_name
main,2026/12/01/img_0001.fits,good
main,2026/12/01/img_0001.fits,has_star
main,2026/12/01/img_0002.fits,cloudy
```

全列が必須。付け間違えたラベルを外すときは、`fits_loader` で `image_labels` の行を `DELETE` する。

### 使い方

CSVを `postgres/import/` に置き、`postgres/` で実行する。取り込み専用の `fits_loader` を使う。

```bash
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample.csv -f /sql/import_fits.sql'
```

特徴量とラベルでは、`csv=` のパスと `-f` のファイル名を替える。渡すのはコンテナ内のパス（`/import/ファイル名`）になる。`psql` を入れたPCから直接つなぐ場合は、そのPCのパスを渡せる。

### import_fits.sql

```sql
-- 使い方: psql -X -v csv=/import/sample.csv -f import_fits.sql
\set ON_ERROR_STOP on
\if :{?csv}
\else
  \warn 'CSVのパスを -v csv=... で指定してください'
  SELECT 1/0 AS csv_path_required;
\endif

BEGIN;
SET LOCAL timezone = 'UTC';   -- FITSのDATE-OBSに合わせ、時差表記のない時刻はUTCとみなす

CREATE TEMP TABLE stg (
  storage_name    text NOT NULL,
  relative_path   text NOT NULL,
  telescope_name  text NOT NULL,
  instrument_name text NOT NULL,
  filter_name     text NOT NULL,
  target_name     text,
  observed_at     timestamptz NOT NULL,
  exposure_sec    double precision NOT NULL,
  width_px        integer NOT NULL,
  height_px       integer NOT NULL,
  file_size_bytes bigint,
  sha256          text
) ON COMMIT DROP;

-- \copy は変数を展開しないので、コマンド全体を変数に組み立てて実行する
-- FORCE_NULL * は、引用符付きの空欄（""）もNULLとして扱う指定
\set copy_cmd '\\copy stg FROM ' :'csv' ' WITH (FORMAT csv, HEADER match, ENCODING ''UTF8'', FORCE_NULL *)'
:copy_cmd

-- 未登録のストレージは自動登録せず、エラーにして全体を取り消す
DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(DISTINCT storage_name, ', ') INTO v
  FROM stg WHERE storage_name NOT IN (SELECT storage_name FROM storages);
  IF v IS NOT NULL THEN
    RAISE EXCEPTION '未登録のストレージです: %', v;
  END IF;
END $$;

\echo '--- 新規登録されたマスタ（表記ゆれがないか確認） ---'
INSERT INTO telescopes (telescope_name)
SELECT DISTINCT telescope_name FROM stg
ON CONFLICT DO NOTHING RETURNING telescope_name;

INSERT INTO instruments (telescope_id, instrument_name)
SELECT DISTINCT t.telescope_id, s.instrument_name
FROM stg s JOIN telescopes t USING (telescope_name)
ON CONFLICT DO NOTHING
RETURNING (SELECT telescope_name FROM telescopes t
           WHERE t.telescope_id = instruments.telescope_id) AS telescope_name, instrument_name;

INSERT INTO filters (filter_name)
SELECT DISTINCT filter_name FROM stg
ON CONFLICT DO NOTHING RETURNING filter_name;

INSERT INTO targets (target_name)
SELECT DISTINCT target_name FROM stg WHERE target_name IS NOT NULL
ON CONFLICT DO NOTHING RETURNING target_name;

\echo '--- 取り込み結果 ---'
WITH ins AS (
  INSERT INTO fits_images (storage_id, instrument_id, filter_id, target_id,
    relative_path, observed_at, exposure_sec, width_px, height_px,
    file_size_bytes, sha256)
  SELECT st.storage_id, i.instrument_id, f.filter_id, tg.target_id,
    s.relative_path, s.observed_at, s.exposure_sec, s.width_px, s.height_px,
    s.file_size_bytes, s.sha256
  FROM stg s
  JOIN storages    st USING (storage_name)
  JOIN telescopes  t  USING (telescope_name)
  JOIN instruments i  ON i.telescope_id = t.telescope_id
                     AND i.instrument_name = s.instrument_name
  JOIN filters     f  USING (filter_name)
  LEFT JOIN targets tg USING (target_name)
  ON CONFLICT (storage_id, relative_path) DO NOTHING
  RETURNING 1
)
SELECT (SELECT count(*) FROM stg) AS csv_rows,
       (SELECT count(*) FROM ins) AS inserted,
       (SELECT count(*) FROM stg) - (SELECT count(*) FROM ins) AS skipped;

COMMIT;
```

### import_features.sql

```sql
-- 使い方: psql -X -v csv=/import/sample_features.csv -f import_features.sql
\set ON_ERROR_STOP on
\if :{?csv}
\else
  \warn 'CSVのパスを -v csv=... で指定してください'
  SELECT 1/0 AS csv_path_required;
\endif

BEGIN;

CREATE TEMP TABLE stg (
  storage_name  text NOT NULL,
  relative_path text NOT NULL,
  model_name     text NOT NULL,
  feature_vector vector NOT NULL,
  UNIQUE (storage_name, relative_path, model_name)
) ON COMMIT DROP;

\set copy_cmd '\\copy stg FROM ' :'csv' ' WITH (FORMAT csv, HEADER match, ENCODING ''UTF8'', FORCE_NULL *)'
:copy_cmd

-- 未登録の画像があれば、エラーにして全体を取り消す
DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(DISTINCT s.storage_name || ':' || s.relative_path, ', ') INTO v
  FROM stg s
  WHERE NOT EXISTS (
    SELECT 1 FROM fits_images im JOIN storages st USING (storage_id)
    WHERE st.storage_name = s.storage_name AND im.relative_path = s.relative_path);
  IF v IS NOT NULL THEN
    RAISE EXCEPTION '未登録の画像です: %', v;
  END IF;
END $$;

\echo '--- 新規登録された抽出モデル（名前と次元数を確認） ---'
INSERT INTO feature_models (model_name, dimension)
SELECT DISTINCT model_name, vector_dims(feature_vector) FROM stg
ON CONFLICT (model_name) DO NOTHING RETURNING model_name, dimension;

\echo '--- 取り込み結果 ---'
-- 計算し直したベクトルで上書きする。次元数がモデルと違えばCHECK違反になる
WITH up AS (
  INSERT INTO image_features
    (image_id, feature_model_id, dimension, feature_vector, updated_at)
  SELECT im.image_id, m.feature_model_id, m.dimension, s.feature_vector, now()
  FROM stg s
  JOIN storages       st USING (storage_name)
  JOIN fits_images    im ON im.storage_id = st.storage_id
                        AND im.relative_path = s.relative_path
  JOIN feature_models m  USING (model_name)
  ON CONFLICT (image_id, feature_model_id) DO UPDATE
    SET feature_vector = EXCLUDED.feature_vector, updated_at = EXCLUDED.updated_at
  RETURNING 1
)
SELECT (SELECT count(*) FROM stg) AS csv_rows,
       (SELECT count(*) FROM up)  AS saved;

COMMIT;
```

### import_labels.sql

```sql
-- 使い方: psql -X -v csv=/import/sample_labels.csv -f import_labels.sql
\set ON_ERROR_STOP on
\if :{?csv}
\else
  \warn 'CSVのパスを -v csv=... で指定してください'
  SELECT 1/0 AS csv_path_required;
\endif

BEGIN;

CREATE TEMP TABLE stg (
  storage_name  text NOT NULL,
  relative_path text NOT NULL,
  label_name    text NOT NULL
) ON COMMIT DROP;

\set copy_cmd '\\copy stg FROM ' :'csv' ' WITH (FORMAT csv, HEADER match, ENCODING ''UTF8'', FORCE_NULL *)'
:copy_cmd

-- 未登録の画像があれば、エラーにして全体を取り消す
DO $$
DECLARE v text;
BEGIN
  SELECT string_agg(DISTINCT s.storage_name || ':' || s.relative_path, ', ') INTO v
  FROM stg s
  WHERE NOT EXISTS (
    SELECT 1 FROM fits_images im JOIN storages st USING (storage_id)
    WHERE st.storage_name = s.storage_name AND im.relative_path = s.relative_path);
  IF v IS NOT NULL THEN
    RAISE EXCEPTION '未登録の画像です: %', v;
  END IF;
END $$;

\echo '--- 新規登録されたラベル名（表記ゆれがないか確認） ---'
INSERT INTO labels (label_name)
SELECT DISTINCT label_name FROM stg
ON CONFLICT DO NOTHING RETURNING label_name;

\echo '--- 取り込み結果 ---'
WITH ins AS (
  INSERT INTO image_labels (image_id, label_id)
  SELECT im.image_id, m.label_id
  FROM stg s
  JOIN storages    st USING (storage_name)
  JOIN fits_images im ON im.storage_id = st.storage_id
                     AND im.relative_path = s.relative_path
  JOIN labels      m  USING (label_name)
  ON CONFLICT DO NOTHING
  RETURNING 1
)
SELECT (SELECT count(*) FROM stg) AS csv_rows,
       (SELECT count(*) FROM ins) AS inserted,
       (SELECT count(*) FROM stg) - (SELECT count(*) FROM ins) AS skipped;

COMMIT;
```

### 検索の例

設計書にも載せる。

```sql
-- good のラベルが付いた画像
SELECT st.base_path || '/' || im.relative_path AS file_path
FROM fits_images im
JOIN storages     st USING (storage_id)
JOIN image_labels il USING (image_id)
JOIN labels       l  USING (label_id)
WHERE l.label_name = 'good';
```

```sql
-- img_0001 に特徴が近い画像を、近い順に5件（コサイン距離）
SELECT st.base_path || '/' || im.relative_path AS file_path,
       round((f.feature_vector <=> q.feature_vector)::numeric, 4) AS distance
FROM image_features q
JOIN image_features f  ON f.feature_model_id = q.feature_model_id
                      AND f.image_id <> q.image_id
JOIN fits_images    im ON im.image_id = f.image_id
JOIN storages       st USING (storage_id)
JOIN feature_models m  ON m.feature_model_id = q.feature_model_id
JOIN fits_images    qi ON qi.image_id = q.image_id
WHERE m.model_name = 'demo_v1'
  AND qi.relative_path = '2026/12/01/img_0001.fits'
ORDER BY f.feature_vector <=> q.feature_vector
LIMIT 5;
```

## 7. Docker構成

ファイルはすべて `postgres/` に置き、`docker compose` もそこで実行する。

### db/Dockerfile

```dockerfile
FROM pgvector/pgvector:pg18
COPY initdb/ /docker-entrypoint-initdb.d/
COPY sql/ /sql/
```

### compose.yaml

```yaml
services:
  db:
    build: ./db
    restart: unless-stopped
    environment:
      POSTGRES_USER: ${POSTGRES_USER:?}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?}
      POSTGRES_DB: ${POSTGRES_DB:?}
      LOADER_PASSWORD: ${LOADER_PASSWORD:?}
      READER_PASSWORD: ${READER_PASSWORD:?}
      BACKUP_PASSWORD: ${BACKUP_PASSWORD:?}
      POSTGRES_INITDB_ARGS: "--encoding=UTF8 --locale=C.UTF-8 --auth-host=scram-sha-256"
    command:
      - postgres
      - -c
      - log_connections=on
      - -c
      - log_disconnections=on
      - -c
      - log_statement=ddl
      - -c
      - log_min_duration_statement=1000
    ports:
      - "127.0.0.1:${DB_PORT:-5432}:5432"
    volumes:
      - db_data:/var/lib/postgresql      # 18以降はこの位置（末尾に /data を付けない）
      - ./import:/import:ro              # 取り込むCSVの置き場所
    shm_size: 256mb
    logging:
      driver: json-file
      options:
        max-size: 10m
        max-file: "5"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U $$POSTGRES_USER -d $$POSTGRES_DB"]
      interval: 5s
      timeout: 3s
      retries: 20
volumes:
  db_data:
```

### つまずきやすい点

- **ボリュームの位置**: PostgreSQL 18のイメージ（`pgvector` 版も同じ）から `/var/lib/postgresql` に変わった。17以前の記事にある `/var/lib/postgresql/data` を使うと起動に失敗する。
- **初期化SQLの実行**: データが空のときだけ動く。SQLを直したら `docker compose down -v` で作り直す。このコマンドは登録済みのデータをすべて消すので、手順書に警告を書く。
- **起動の判定**: 初期化中の仮のサーバーはTCPで待ち受けない。`pg_isready` に `-h 127.0.0.1` を付け、初期化が終わる前に正常と判定されるのを防ぐ。
- **FITSの置き場所**: DBはファイルを読まないので、FITSのフォルダーはコンテナにマウントしない。

## 8. 非機能、権限、バックアップの設計

ここに挙げる値を設計書に書き、実装と試験の基準にする。1台のPCで動かす勉強用の規模に合わせた値とする。

### 想定する規模と目標

| 項目 | 値 |
|---|---|
| 画像の件数 | 10万件 |
| 特徴量 | 512次元、1モデル |
| 同時に使う人 | 10人まで |
| ラベルと期間での検索 | 1秒以内 |
| 類似画像の検索（10万件から5件） | 2秒以内 |
| CSV 1万件の取り込み | 10秒以内 |
| 失ってもよいデータの範囲（RPO） | 直近24時間分 |
| 復旧にかける時間（RTO） | 1時間以内 |

参考として、PostgreSQL 16の2コア環境で、乱数の10万件を使って測った値を示す。設計書には、段階5でコンテナを使って測り直した値を載せる。

| 測定 | 結果 |
|---|---|
| 容量（索引を含む） | 画像23MB、特徴量276MB、ラベル9MB |
| ラベルと期間での検索 | 0.01秒 |
| 類似画像の検索（索引なし） | 0.55秒 |
| CSV 1万件の取り込み | 0.4秒 |
| バックアップ、復元 | 32秒（218MB）、10秒 |

### 可用性

- 1台構成とし、`restart: unless-stopped` で異常終了から自動で復帰させる。計画停止は認める。
- コンテナの作り直しではデータを失わない。ディスクの故障と誤操作には、バックアップで備える。
- レプリケーションと、任意の時点へ戻す方式（PITR）は採用しない。設計書には、それぞれが防ぐ障害、必要な構成、目標値に照らして不要とした理由を書く。

### 性能と拡張

- 索引は、対象の検索を言えるものだけを作る。主な検索は `EXPLAIN (ANALYZE, BUFFERS)` で実行計画を確かめる。
- メモリーなどの設定は既定値のままで始め、目標を超えたときに変える。
- 類似検索が目標を超えたら、近似検索の索引（HNSW）を検討する。画像の表の分割（パーティション）は、この規模では行わない。
- 次元数の違うベクトル同士を比べるとエラーになる。検索では必ず同じモデル同士に絞る。

### ロールと権限

| ロール | 用途 | できること |
|---|---|---|
| 管理者（`POSTGRES_USER`） | 構築、復元 | すべて。日常の作業では使わない |
| `fits_owner` | テーブルの所有者 | テーブルの変更、マスタの修正、画像の削除。ログイン不可で、管理者が `SET ROLE` で切り替える |
| `fits_loader` | CSVの取り込み | 参照と登録、特徴量の上書き、付けたラベルの取り外し |
| `fits_reader` | 検索、分析 | 参照だけ。1回の検索は30秒まで |
| `fits_backup` | バックアップ | 参照だけ |

`fits_loader` は `storages` に登録できない。ファイル置き場の追加は管理作業とする。

### セキュリティ

| 脅威 | 対策 |
|---|---|
| 外部からの接続 | ポートを `127.0.0.1` だけに公開する |
| なりすまし | ネットワーク経由の接続はすべてパスワード（SCRAM-SHA-256）で認証する |
| 権限の使いすぎ | 用途別のロールに分け、必要な操作だけを許す |
| パスワードの漏えい | `.env` に置いてコミットしない。`.env.example` には仮の値だけを書く |
| サーバー上のファイルの読み取り | 取り込みは `\copy` を使い、サーバーのファイルを読む権限を与えない |
| バックアップの持ち出し | 所有者だけが読める権限で保存し、コミットしない |
| 不正な操作の見落とし | 接続、テーブル定義の変更、1秒を超える処理をログに残す |

残るリスクとして、次の3点を設計書に書く。

- コンテナの中からはパスワードなしで接続できる。`docker` を操作できる人は管理者と同じとみなす。
- 通信は暗号化しない。別のPCに公開するなら、先にTLSを設定する。
- バックアップは暗号化しない。別の場所に送るなら、先に暗号化する。

### バックアップと復旧

| 項目 | 決定 |
|---|---|
| 方式 | `pg_dump` のカスタム形式。稼働したまま取得できる |
| 頻度と保存期間 | 1日1回、7日分。定期実行は登録せず、`cron` の設定例を手順書に載せる |
| 保存先 | `postgres/backup/`。ディスクの故障に備え、別の機器へのコピーを手順書で勧める |
| 復元 | 別名の新しいDBに復元し、件数を確かめてから切り替える。元のDBには触れない |
| ロール | バックアップに含めない。`01_roles.sh` で作り直す |
| FITSファイル | DBのバックアップには含まれない。別に保存する |

FITSファイルも守るときは、DB、FITSファイルの順にバックアップする。ファイルを先に置いてからDBに登録する運用なら、この順番で「DBにあるのにファイルがない」状態を避けられる。

### 運用と保守

- 大量に取り込んだ後は `ANALYZE` を実行する。不要領域の回収は自動バキュームに任せる。
- 監視項目は、起動状態、ディスクの空き、DBの容量、接続数、遅い検索、最後のバックアップの日時とする。確認用のSQLを手順書に載せる。
- 小さな更新はイメージの作り直しで行う。PostgreSQLの大きな版の更新は、バックアップと復元で行う。
- 稼働後にテーブルを変えるときは、初期化SQLに加えて、既存のDBに当てる変更用SQLも用意する。

### 01_roles.sh

```bash
#!/bin/bash
# 拡張機能とロールを作る。管理者（POSTGRES_USER）として実行される
set -euo pipefail
export LOADER_PASSWORD READER_PASSWORD BACKUP_PASSWORD

psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<'SQL'
\getenv loader_pw LOADER_PASSWORD
\getenv reader_pw READER_PASSWORD
\getenv backup_pw BACKUP_PASSWORD

CREATE EXTENSION IF NOT EXISTS vector;

-- compose.yaml の log_statement=ddl は初期化中にも効く。パスワードをログに残さないよう、この接続だけ止める
SET log_statement = 'none';
SET log_min_duration_statement = -1;
SET log_min_error_statement = 'panic';

CREATE ROLE fits_owner  NOLOGIN;                                -- テーブルの所有者
CREATE ROLE fits_loader LOGIN PASSWORD :'loader_pw' CONNECTION LIMIT 5;
CREATE ROLE fits_reader LOGIN PASSWORD :'reader_pw' CONNECTION LIMIT 20;
CREATE ROLE fits_backup LOGIN PASSWORD :'backup_pw' CONNECTION LIMIT 2;
GRANT pg_read_all_data TO fits_backup;

ALTER ROLE fits_reader SET default_transaction_read_only = on;  -- 誤操作の予防（本来の防御は権限）
ALTER ROLE fits_reader SET statement_timeout = '30s';

ALTER SCHEMA public OWNER TO fits_owner;
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT            ON DATABASE :"DBNAME" TO fits_reader, fits_backup;
GRANT CONNECT, TEMPORARY ON DATABASE :"DBNAME" TO fits_loader;  -- 取り込みで一時テーブルを使う
SQL
```

### 04_grants.sql

```sql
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
```

### ops/backup.sh

```bash
#!/bin/bash
# DBをバックアップする。使い方: ops/backup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
KEEP_DAYS=${KEEP_DAYS:-7}
OUT_DIR=${BACKUP_DIR:-./backup}
mkdir -p "$OUT_DIR"
out="$OUT_DIR/fitsdb_$(date +%Y%m%d_%H%M%S).dump"

# 途中で失敗したファイルを正常なものと取り違えないよう、完了してから名前を変える
trap 'rm -f "$out.part"' EXIT
docker compose exec -T db sh -c 'pg_dump -U fits_backup -d "$POSTGRES_DB" -Fc' > "$out.part"
docker compose exec -T db pg_restore --list < "$out.part" > /dev/null   # 目次が読めることを確認
mv "$out.part" "$out"
echo "$out"

# 新しいバックアップができた後で、古いものを消す
find "$OUT_DIR" -name 'fitsdb_*.dump' -mtime +"$KEEP_DAYS" -delete
```

### ops/restore.sh

```bash
#!/bin/bash
# バックアップを新しいDBに復元する。既存のDBには触れない
# 使い方: ops/restore.sh backup/fitsdb_YYYYMMDD_HHMMSS.dump 復元先のDB名
set -euo pipefail
dump=$(realpath "${1:?バックアップファイルを指定してください}")
target=${2:?復元先のDB名を指定してください}
[[ $target =~ ^[a-z][a-z0-9_]*$ ]] || { echo "DB名には英小文字、数字、_ を使ってください" >&2; exit 1; }
cd "$(dirname "$0")/.."

docker compose exec -T db sh -c 'createdb -U "$POSTGRES_USER" -T template0 "$1"' sh "$target"
docker compose exec -T db sh -c \
  'pg_restore -U "$POSTGRES_USER" -d "$1" --exit-on-error --single-transaction' sh "$target" < "$dump"

# DB自体への権限は pg_dump に含まれないため付け直す
docker compose exec -T db sh -c 'psql -X -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1"' sh "$target" <<'SQL'
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT            ON DATABASE :"DBNAME" TO fits_reader, fits_backup;
GRANT CONNECT, TEMPORARY ON DATABASE :"DBNAME" TO fits_loader;
ANALYZE;
SQL
echo "復元しました: $target"
```

## 9. 作業の進め方

段階1から7までを、人の承認を待たずに続けて進める。段階ごとにOpusのサブエージェントが審査し、合格したら次へ進む。人が確認するのは、最後にまとめて作るPRだけとする。

| 段階 | 作るもの | 完了の条件 |
|---|---|---|
| 1 概念設計と論理設計 | `CLAUDE.md`、`stage-reviewer.md`、設計書の1章から4章 | 概念から論理への流れがたどれ、正規化の過程が実例で示されている。この計画書の5章と矛盾しない |
| 2 物理設計と非機能設計 | 設計書の5章から13章 | 全テーブルの列定義がそろい、この計画書の4章の構成をすべて満たす。この計画書の8章の決定と一致し、要件との対応表に漏れがない |
| 3 構築 | Dockerfile、`compose.yaml`、`.env.example`、`.gitignore`、初期化用のファイル | 空の状態から `docker compose up -d --build --wait` が成功し、10テーブルと4つのロールができる |
| 4 取り込みとバックアップ | 取り込みSQL 3本、サンプルCSV 3つ、`backup.sh`、`restore.sh` | 画像、特徴量、ラベルが3件ずつ入る。2回目は画像とラベルが飛ばされ、特徴量は件数が増えない。別のDBに復元でき、件数が一致する |
| 5 試験 | 試験仕様書、`run_tests.sh`、試験用CSV | 10章の試験がすべて合格し、結果が仕様書に記録されている。測定値を設計書に反映している |
| 6 手順書 | 構築手順書、`postgres/README.md` | 手順書のコマンドを上から順に実行し、最後まで通る |
| 7 SQLite模擬版 | `sqlite/` 一式、最上位の `README.md` | `01_sqlite_plan.md` の試験がすべて合格する。`grep -ri sqlite postgres/` の結果が0件 |

本体を段階6までで完成させてから、段階7に進む。

構築や試験で設計と違う点が見つかったら、同じ段階のうちに設計書も直す。

### 1段階の流れ

1. 成果物を作り、完了の条件を自分で確かめてからコミットする。
2. `stage-reviewer` を新しく起動し、段階の番号と、その段階を始める前のコミットを渡す。作った経緯や自己評価は渡さない。
3. 不合格なら「必須」の指摘を直してコミットし、もう一度審査を受ける。「任意」の指摘は、採否と理由を記録すればよい。
4. 判定、指摘、対応を `plan/reviews/stageN.md` に記録し、コミットしてプッシュする。
5. 合格したら、報告や確認を挟まずに次の段階へ進む。

全段階を同じブランチで行う。段階7に合格したら、審査記録の要約を付けてPRを1つ作る。マージは人が行う。

### 止まって人に聞く場合

次のときだけ作業を止め、状況と選択肢を示す。

- 同じ段階で3回続けて不合格になった
- 1章の「守ること」、2章の「混ぜないための決まり」、3章か8章の決定のどれかを変えないと進めない
- `pgvector/pgvector:pg18` を取得できない、Dockerが動かないなど、環境のせいで完了の条件を確かめられない
- Opusの審査担当を起動できない（自己審査や別のモデルで代用しない）

審査の指摘が計画書と食い違うときは、計画書を優先する。計画書の誤りが明らかで、「守ること」、3章、8章に関わらなければ、計画書を直して進める。

### 途中で切れたとき

利用上限などで中断したら、`plan/reviews/` とコミット履歴を見て、合格していない最初の段階から再開する。

### .claude/agents/stage-reviewer.md

````markdown
---
name: stage-reviewer
description: 計画書の1段階が終わるたびに成果物を審査し、合否を判定する
tools: Read, Grep, Glob, Bash
model: opus
---

あなたは審査担当です。作成者の説明をうのみにせず、自分で確かめて判定します。

1. `plan/00_plan.md` を読み、指定された段階の成果物と完了の条件を確認する。
2. 渡された基準コミットからの `git diff` と、成果物の全文を読む。
3. 完了の条件にあるコマンドを自分で実行する。作成者が貼った結果で代用しない。
4. 次の観点で調べる。
   - 計画書の要件を満たしているか。勝手に範囲を広げたり省いたりしていないか
   - SQL、設計書、手順書、試験仕様書の間に食い違いがないか
   - 設計書が概念、論理、物理の順に具体化され、章の間に食い違いがないか
   - 正規化、キー、制約、索引が一般的な設計に沿っているか
   - 権限が用途に対して広すぎないか。バックアップから実際に復元できるか
   - 試験が本当に期待結果を確かめているか。通すために条件を緩めていないか
   - パスワードなどの秘密情報が含まれていないか
   - `postgres/` の中にSQLiteの話が混ざっていないか

リポジトリのファイルは変更しない。コンテナを使う確認は
`postgres/` で `DB_PORT=55433 docker compose -p fitsdb_review` を使い、終わったら `down -v` で片付ける。

最後に次の形式で報告する。

- 判定: 合格 / 不合格（「必須」の指摘が1件でもあれば不合格）
- 必須: 要件違反、誤り、動かないもの。場所、理由、直し方を書く
- 任意: 好みや軽微な改善
- 実行したコマンドと結果
- 確認できなかったこと
````

### 各文書に書くこと

- **データベース設計書**: 4章の構成に従う
- **構築手順書**: 前提、環境変数、起動、接続確認、CSV取り込み、バックアップと復元、監視、パスワードの変更、停止、作り直し、よくあるエラーと対処
- **試験仕様書**: 試験の環境、番号、目的、手順、期待結果、実施日、結果

## 10. 試験項目

| 番号 | 内容 | 期待結果 |
|---|---|---|
| T-01 | 空の状態から起動する | 正常に起動し、10テーブルと初期データがある |
| T-02 | 登録後にコンテナを作り直す（ボリュームは残す） | データが残っている |
| T-03 | 参照先のない `instrument_id` で画像を登録する | 外部キー違反 |
| T-04 | 使われている望遠鏡を削除する | 外部キー違反 |
| T-05 | 必須列をNULLで登録する | NOT NULL違反 |
| T-06 | サンプルCSVを取り込む | 3件登録。関連するマスタも登録される |
| T-07 | 同じCSVをもう一度取り込む | 登録0件、飛ばし3件 |
| T-08 | 別の望遠鏡に同じ装置名があるCSV | 装置が2件に分かれて登録される |
| T-09 | 天体名が空欄の行 | `target_id` がNULLで登録される |
| T-10 | 時差表記のない日時 | UTCとして登録される |
| T-11 | 未登録のストレージ名 | エラー。1件も登録されない |
| T-12 | 露光時間が負、または `NaN` の行を含む | エラー。新しいマスタも含めて1件も残らない |
| T-13 | 列名が違うCSV | エラー。1件も登録されない |
| T-14 | `..` を含むパス | CHECK違反。1件も登録されない |
| T-15 | 同じファイルが2行あるCSV | 1件登録、1件飛ばし |
| T-16 | 存在しないCSV、またはパスの指定なし | エラーで終わり、終了コードが0以外 |
| T-17 | 空白や引用符を含むCSVのパス | 正常に取り込める |
| T-18 | `base_path` と `relative_path` をつなぐ | ファイルの完全なパスが得られる |
| T-19 | 特徴量のサンプルCSVを取り込む | 3件登録。モデル名と次元数も登録される |
| T-20 | 値を変えた特徴量のCSVを取り込む | ベクトルが上書きされ、件数は変わらない |
| T-21 | `NaN` を含むベクトル | エラー。1件も登録されない |
| T-22 | 同じ画像と同じモデルの行が2つあるCSV | エラー。1件も登録されない |
| T-23 | ラベルのサンプルCSVを取り込む | 3件登録。1枚の画像に2つのラベルが付く |
| T-24 | 同じラベルのCSVをもう一度取り込む | 登録0件、飛ばし3件 |
| T-25 | 未登録の画像を指す特徴量とラベル | どちらもエラー。1件も登録されない |
| T-26 | 画像を1件削除する | その画像の特徴量とラベルだけが消える |
| T-27 | 使われているラベルを削除する | 外部キー違反 |
| T-28 | 6章の「検索の例」を実行する | `good` の画像のパスと、特徴が近い順の画像が得られる |
| T-29 | 登録済みのモデルと次元数が違うベクトル | CHECK違反。1件も登録されない |
| T-30 | 1つのCSVの中で、同じ新モデルの次元数が食い違う | CHECK違反。モデル名も含めて1件も残らない |
| T-31 | 次元数が違う別のモデルの特徴量を追加する | 同じ画像に両方のモデルの特徴量が登録される |
| T-32 | 512次元のベクトルを取り込む | 正常に登録される |
| T-33 | `fits_loader` で、画像の更新と削除、テーブルの作成と削除、`storages` への登録を試す。付けたラベルの取り外しも試す | ラベルの取り外しだけできる。ほかはすべて権限エラー |
| T-34 | `fits_reader` で参照し、読み取り専用の設定を外してから登録と一時テーブルの作成を試す | 参照だけできる |
| T-35 | コンテナの外から、誤ったパスワードと `fits_owner` で接続する | どちらも認証エラー |
| T-36 | `fits_owner` で新しいテーブルを作り、`fits_reader` で参照する | 権限を付け直さずに参照できる |
| T-37 | `backup.sh` を実行し、`restore.sh` で別のDBに復元する | 件数とベクトルが一致する。`fits_loader` で取り込みもできる。バックアップは所有者だけが読め、Gitの対象にならない |
| T-38 | 接続できない状態で `backup.sh` を実行する | エラーで終わり、壊れたファイルも途中のファイルも残らない |
| T-39 | 8日以上前のバックアップがある状態で `backup.sh` を実行する | 成功した後に、古いものだけが消える |
| T-40 | 既にあるDB名を指定して `restore.sh` を実行する | エラー。既存のDBは変わらない |
| T-41 | DBのプロセスを強制終了する | 自動で再起動し、登録済みのデータが残る |
| T-42 | 10万件、512次元のデータを入れて測る | 8章の検索と取り込みの目標を満たす |
| T-43 | T-42のデータをバックアップし、復元する | 1時間以内に復元できる |
| T-44 | 接続、テーブルの変更、1秒を超える検索を行う | ログに記録される。パスワードは記録されない |

`run_tests.sh` は開発用と別のプロジェクト名（`docker compose -p fitsdb_test`）とポート（`DB_PORT=55432`）で動かし、開発用のデータに触れないようにする。1つでも失敗したら0以外で終了する。

## 11. 作業ルール（CLAUDE.md に書く内容）

- 作業の前に `plan/00_plan.md` を読み、9章の流れで段階7まで進める。段階7では `plan/01_sqlite_plan.md` も読む。
- 段階を飛ばさない。審査に合格するまで次の段階に手を付けない。
- 5章から8章のコードを土台にする。変える必要があれば、理由を審査記録に書き、計画書も直す。
- テーブルを変えたら、初期化SQL、設計書、試験仕様書を同じ段階のうちに直す。
- 実際に動かして確かめてから完了とする。動かせなかったものは「未確認」と書き、試験結果を推測で埋めない。
- パスワード、`.env`、バックアップをコミットしない。
- `postgres/` の中にSQLiteの話を書かない。
- 名前は英小文字のスネークケース、テーブル名は複数形、文書は日本語にする。

## 12. Claude Code on the web の使い方

- **ネットワーク**: 環境の設定は既定のTrustedでよい。Docker Hubからイメージを取得できる。
- **Docker**: 導入済み。動いていなければ、Claudeに `dockerd` を起動させる。コンテナはセッションごとに起動し直す。
- **導入済みのPostgreSQL**: バージョンは16。試験には使わず、必ず `pgvector/pgvector:pg18` のコンテナで行う。

- **モデル**: 審査担当は `model: opus` で指定する。作業側のモデルはセッションの設定に従う。審査の分だけ利用量が増える。

### 開始の指示文

```
plan/00_plan.md を読み、9章の流れで段階1から段階7まで自律的に進めてください。
段階ごとに stage-reviewer サブエージェント（Opus）の審査を受け、合格したら私の承認を待たずに次へ進んでください。
止まるのは、計画書の「止まって人に聞く場合」に当たるときだけです。
すべて合格したらPRを1つ作ってください。マージはしないでください。
```

### 再開の指示文

```
plan/00_plan.md と plan/reviews/ を読み、合格していない最初の段階から同じ流れで再開してください。
```

## 13. この計画書のコードの確認状況

| 対象 | 状況 |
|---|---|
| テーブル定義、初期データ、取り込みSQL | PostgreSQL 16で実行済み。T-04とT-06からT-32に当たる動作を確認した（`pgvector` は0.6.0） |
| `compose.yaml` | 構文だけ確認済み |
| 審査担当のサブエージェント | 未実行。段階1の審査で初めて動かす |
| Dockerイメージのビルド、PostgreSQL 18での動作 | 未確認。段階3と4で確認する |
| ロールと権限、`backup.sh`、`restore.sh` | PostgreSQL 16で実行済み。T-33からT-40に当たる動作を確認した。`docker compose exec` の部分は、同じコマンドを直接実行する形で代用した。T-42とT-43は8章の参考値のとおり |
| T-41、T-44 | 未確認。段階5で確認する |
| SQLite模擬版 | 3.34.1と3.45.1で実行済み。詳細は `01_sqlite_plan.md` |
