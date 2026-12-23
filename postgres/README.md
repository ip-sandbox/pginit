# FITS画像管理データベース

FITS画像の情報（保存場所、撮影の条件、特徴量、ラベル）を蓄積して検索する、PostgreSQL 18のデータベース。Dockerで動く。FITSファイルの実体は入れず、パスだけを登録する。

- CSVのパスを1つ渡すだけで、関連するテーブルすべてに登録できる
- 画像ごとに、特徴量（ベクトル）とラベルをそれぞれ複数付けられる
- ラベルや期間での検索と、特徴が近い画像の検索ができる

## 最短の起動手順

DockerとDocker Composeが必要。`postgres/` で実行する。

```bash
# 1. 接続情報を用意する（試すだけなら仮の値のままでもよい。使い続けるならパスワードを替える）
cp .env.example .env
chmod 600 .env

# 2. 起動する
docker compose up -d --build --wait

# 3. サンプルを取り込む
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample.csv -f /sql/import_fits.sql'
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample_features.csv -f /sql/import_features.sql'
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample_labels.csv -f /sql/import_labels.sql'

# 4. 検索する（good のラベルが付いた画像）
docker compose exec -T db sh -c 'psql -X -U fits_reader -d "$POSTGRES_DB"' <<'SQL'
SELECT st.base_path || '/' || im.relative_path AS file_path
FROM fits_images im
JOIN storages     st USING (storage_id)
JOIN image_labels il USING (image_id)
JOIN labels       l  USING (label_id)
WHERE l.label_name = 'good';
SQL
```

`/data/fits/2026/12/01/img_0001.fits` が表示されれば成功。止めるときは `docker compose down`（データは残る）。

## 文書

| 文書 | 内容 |
|---|---|
| [docs/01_database_design.md](docs/01_database_design.md) | データベース設計書 |
| [docs/02_setup_guide.md](docs/02_setup_guide.md) | 構築手順書。取り込み、バックアップと復元、監視、困ったとき |
| [docs/03_test_spec.md](docs/03_test_spec.md) | 試験仕様書と結果 |
| [docs/guidebook/guidebook.pdf](docs/guidebook/guidebook.pdf) | 説明冊子「テーブルを作った、そのあとの話」。設計から運用までを絵で説明する。ブラウザー用は `docs/guidebook/index.html` |

## ファイル

| 場所 | 内容 |
|---|---|
| `compose.yaml`、`.env.example` | コンテナの構成と、接続情報のひな形 |
| `db/initdb/` | 初回の起動で自動実行される、テーブルや権限の定義 |
| `db/sql/` | CSVの取り込みSQL |
| `import/` | 取り込むCSVの置き場所。サンプル入り |
| `ops/` | バックアップと復元のスクリプト |
| `backup/` | バックアップの保存先 |
| `tests/` | 試験。`tests/run_tests.sh` で一括実行する |
