# 構築手順書

FITS画像管理データベースを構築し、使い、保守する手順を示す。コマンドはすべて `postgres/` で実行する。上から順に実行すれば、構築から作り直しまでひととおり試せる。

**9章の最後の「作り直し」は、登録済みのデータをすべて消す。** 使い始めた後に、試しに実行しないこと。

## 1. 前提

| 項目 | 内容 |
|---|---|
| 必要なもの | Docker Engine 24以降、またはDocker Desktop（どちらもDocker Compose v2を含む）。bash |
| 確認した環境 | Linux、Docker Engine 29、Docker Compose v2.29.7、v2.40.3、v5.8.1 |
| ディスクの空き | 5GB以上（画像10万件とバックアップ7日分の目安） |
| ポート | PCの5432番。使われていたら2章で変える |

```bash
docker version
docker compose version
```

`Server` の情報が出なければ、Dockerが動いていない。先に起動する。

## 2. 環境変数

ひな形を写し、所有者だけが読めるようにする。

```bash
cp .env.example .env
chmod 600 .env
```

パスワードを自分の値に替える。エディターで書き換えるか、次のコマンドで乱数にする。英数字だけを使う（`$` や `#` は別の意味に解釈されることがある）。

```bash
for name in POSTGRES LOADER READER BACKUP; do
  sed -i.bak "s/^${name}_PASSWORD=.*/${name}_PASSWORD=$(openssl rand -hex 16)/" .env
done
rm .env.bak
```

| 変数 | 用途 |
|---|---|
| `POSTGRES_USER`、`POSTGRES_PASSWORD` | 管理者。構築と復元だけに使う |
| `POSTGRES_DB` | データベース名 |
| `LOADER_PASSWORD` | `fits_loader`（CSVの取り込み） |
| `READER_PASSWORD` | `fits_reader`（検索） |
| `BACKUP_PASSWORD` | `fits_backup`（バックアップ） |
| `DB_PORT` | PCの側のポート番号 |

- `DB_PORT` 以外の値が使われるのは、最初の起動のときだけである。後から変えるときは7章の手順による。
- `.env` はGitの対象外で、バックアップにも含まれない。別に保管する。

## 3. 起動

FITSファイルの置き場所が `/data/fits` でないなら、先に `db/initdb/05_seed.sql` の `base_path` を直す（起動した後でも5.4で直せる）。

```bash
docker compose up -d --build --wait
docker compose ps
```

`STATUS` が `healthy` になれば起動している。初回だけ、テーブル、ロール、権限、初期データが自動で作られる。

## 4. 接続の確認

コンテナの中の `psql` で、テーブルが10個あることを確かめる。

```bash
docker compose exec -T db sh -c 'psql -X -U fits_reader -d "$POSTGRES_DB"' <<'SQL'
\dt
SELECT * FROM storages;
SQL
```

対話して使うときは、次のように入る（`\q` で終わる）。

```text
docker compose exec db sh -c 'psql -U fits_reader -d "$POSTGRES_DB"'
```

PCに入れた `psql` などの道具からは、次の情報でつなぐ。パスワードには `.env` の `READER_PASSWORD` を使う。

| 項目 | 値 |
|---|---|
| ホスト、ポート | `127.0.0.1`、`DB_PORT` の値 |
| データベース | `POSTGRES_DB` の値 |
| ユーザー | `fits_reader`（検索）、`fits_loader`（取り込み） |

```text
psql -h 127.0.0.1 -p 5432 -U fits_reader -d fitsdb
```

## 5. CSVの取り込み

### 5.1 取り込む

CSVを `import/` に置き、コンテナ内のパス（`/import/ファイル名`）を渡す。**画像を最初に取り込む。** 特徴量とラベルの順番は問わない。CSVの形式は設計書の12章にある。

```bash
# 画像
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample.csv -f /sql/import_fits.sql'
# 特徴量
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample_features.csv -f /sql/import_features.sql'
# ラベル
docker compose exec -T db sh -c \
  'psql -X -U fits_loader -d "$POSTGRES_DB" -v csv=/import/sample_labels.csv -f /sql/import_labels.sql'
```

それぞれ3件が登録される。表示の見方は次のとおり。

- **新規登録されたマスタ**: 今回初めて出てきた望遠鏡やラベルなどの名前。心当たりのない名前があれば、CSVの誤字を疑う（直し方は5.4）。
- **取り込み結果**: `csv_rows` はCSVの行数、`inserted` は登録した数、`skipped` は登録済みで飛ばした数、`saved` は登録または上書きした数。

1行でも不正があれば、全件が取り消される。直してから同じCSVを取り込み直せばよい。

PCに `psql` を入れているなら、`import/` に置かずにPCのパスを渡せる。

```text
psql -X -h 127.0.0.1 -p 5432 -U fits_loader -d fitsdb -v csv=/home/me/my.csv -f db/sql/import_fits.sql
```

### 5.2 大量に取り込んだ後

1万件を超えるような取り込みの後は、統計情報を更新する。検索の速さが安定する。

```bash
docker compose exec -T db sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "ANALYZE"'
```

### 5.3 検索する

```bash
docker compose exec -T db sh -c 'psql -X -U fits_reader -d "$POSTGRES_DB"' <<'SQL'
-- good のラベルが付いた、2026年12月の画像
SELECT st.base_path || '/' || im.relative_path AS file_path, im.observed_at
FROM fits_images im
JOIN storages     st USING (storage_id)
JOIN image_labels il USING (image_id)
JOIN labels       l  USING (label_id)
WHERE l.label_name = 'good'
  AND im.observed_at >= '2026-12-01T00:00:00Z'
  AND im.observed_at <  '2027-01-01T00:00:00Z'
ORDER BY im.observed_at;
SQL
```

特徴が近い画像の検索は、設計書の12.6にある。

### 5.4 登録した内容を直す

付け間違えたラベルは、`fits_loader` で外す。次の例は、`img_0002` から `cloudy` を外す。

```bash
docker compose exec -T db sh -c 'psql -X -U fits_loader -d "$POSTGRES_DB"' <<'SQL'
DELETE FROM image_labels il
USING fits_images im, labels l
WHERE il.image_id = im.image_id AND il.label_id = l.label_id
  AND im.relative_path = '2026/12/01/img_0002.fits'
  AND l.label_name = 'cloudy';
SQL
```

マスタの修正、ストレージの追加、画像の削除は、管理者が所有者（`fits_owner`）に切り替えて行う。`base_path` の末尾に `/` を付けないこと。

```bash
docker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' <<'SQL'
SET ROLE fits_owner;

-- ストレージを移したとき、基準パスを直す
UPDATE storages SET base_path = '/data/fits' WHERE storage_name = 'main';

-- ストレージを追加する
INSERT INTO storages (storage_name, base_path) VALUES ('archive', '/mnt/archive/fits');

-- 自動で追加された望遠鏡に、設置場所を補う
UPDATE telescopes SET latitude_deg = 35.0, longitude_deg = 135.0, altitude_m = 400
WHERE telescope_name = 'TEL-A';

-- 誤って登録した画像を消す（特徴量とラベルも消える。ファイルは消えない）
DELETE FROM fits_images WHERE relative_path = '2026/12/01/img_wrong.fits';
SQL
```

誤字のまま追加されたマスタは、名前を `UPDATE` で直す。正しい名前もすでにあるなら、誤った名前を使う画像を消して登録し直してから、マスタの行を消す。

## 6. バックアップと復元

### 6.1 バックアップ

```bash
ops/backup.sh
```

`backup/fitsdb_年月日_時分秒.dump` ができ、8日以上前のものは自動で消える。稼働したまま実行できる。

**定期実行は登録されていない。** 1日1回の設定をするまでは、失うデータを24時間分までに抑えられない。`cron` を使うなら、`crontab -e` で次のように書く（毎日3時。パスは自分の環境に合わせる）。

```text
0 3 * * * cd /home/me/pginit/postgres && ops/backup.sh >> backup/backup.log 2>&1
```

ディスクの故障に備え、別の機器にも写す。バックアップは暗号化されていないので、信頼できる機器に限る。

```text
rsync -a --include='fitsdb_*.dump' --exclude='*' backup/ backup-host:fitsdb_backup/
```

FITSファイルはバックアップに含まれない。守るなら、データベース、FITSファイルの順にバックアップする。

### 6.2 復元

元のデータベースには触れず、別名のデータベースに復元する。次の例は、最新のバックアップを `fits_restored` に復元する。

```bash
dump=$(ls -t backup/fitsdb_*.dump | head -1)
ops/restore.sh "$dump" fits_restored
```

件数と、いつまでのデータが戻ったかを確かめる。

```bash
docker compose exec -T db psql -X -U fits_reader -d fits_restored <<'SQL'
SELECT (SELECT count(*) FROM fits_images)    AS images,
       (SELECT count(*) FROM image_features) AS features,
       (SELECT count(*) FROM image_labels)   AS labels,
       (SELECT max(created_at) FROM fits_images) AS last_created;
SQL
```

### 6.3 復元したデータベースに切り替える

名前を入れ替える。元のデータベースは `fitsdb_old` として残る。つながっている接続は切られる。

`POSTGRES_DB` を `fitsdb` から変えているなら、読み替える（以下同じ）。

```bash
docker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres' <<'SQL'
SELECT count(pg_terminate_backend(pid)) AS disconnected
FROM pg_stat_activity WHERE datname IN ('fitsdb', 'fits_restored');
ALTER DATABASE fitsdb RENAME TO fitsdb_old;
ALTER DATABASE fits_restored RENAME TO fitsdb;
SQL
```

問題がないと分かったら、元のデータベースを消す。**消すと戻せない。**

```bash
docker compose exec -T db sh -c 'dropdb -U "$POSTGRES_USER" fitsdb_old'
```

3か月に1回を目安に、6.2までを試し、復元できることを確かめる。試した後は `dropdb` で `fits_restored` を消す。

### 6.4 すべてを失ったとき

ボリュームやディスクごと失ったときは、次の順で戻す。9章の「作り直し」で同じ手順を試せる。

1. 保管していた `.env` を置き、3章の手順で起動する
2. バックアップを `backup/` に置き、6.2の手順で復元する
3. 6.3の手順で切り替える

## 7. パスワードの変更

`.env` を書き換えるだけでは変わらない。データベースの側を `\password` で変えてから、`.env` も同じ値に直す。例は `fits_reader` のもの。新しいパスワードを2回聞かれる。

```bash
docker compose exec db sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "\password fits_reader"'
```

`ALTER ROLE ... PASSWORD '...'` を直接書かないこと。パスワードが平文でログに残る。

## 8. 監視

| 項目 | 目安 |
|---|---|
| 起動状態 | `healthy` |
| ディスクの空き | 5GB以上 |
| DBの容量 | 画像10万件、512次元の特徴量1モデルで約310MB |
| 接続数 | `fits_loader` は5、`fits_reader` は20、`fits_backup` は2が上限 |
| 遅い検索 | 1秒を超えたものがログに残る |
| 最後のバックアップ | 24時間以内 |

```bash
# 起動状態
docker compose ps

# ディスクの空き
df -h .
docker compose exec -T db df -h /var/lib/postgresql

# DBの容量、テーブルごとの容量、接続数
docker compose exec -T db sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB"' <<'SQL'
SELECT pg_size_pretty(pg_database_size(current_database())) AS database_size;

SELECT relname AS table_name, pg_size_pretty(pg_total_relation_size(oid)) AS size
FROM pg_class WHERE relkind = 'r' AND relnamespace = 'public'::regnamespace
ORDER BY pg_total_relation_size(oid) DESC;

SELECT usename, state, count(*) FROM pg_stat_activity
WHERE usename IS NOT NULL GROUP BY 1, 2 ORDER BY 1, 2;
SQL

# 1秒を超えた処理と、30秒の制限で打ち切られた検索
docker compose logs --no-color db | grep -E 'duration:|statement timeout' || echo '1秒を超えた処理はない'

# 最後のバックアップ
ls -lt backup/ | head -3
```

## 9. 停止、再開、作り直し

### 停止と再開

`stop` は一時的に止め、`down` はコンテナを消す。どちらも**データは残る**。

```bash
docker compose stop
docker compose up -d --wait

docker compose down
docker compose up -d --wait
```

PCを再起動したときは、Dockerの起動と共に自動で起動する（`stop` や `down` で止めていた場合を除く）。

### イメージの更新

PostgreSQL 18の小さな更新を取り込む。先にバックアップを取る。

```bash
ops/backup.sh
docker compose build --pull
docker compose up -d --wait
docker compose exec -T db sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "ALTER EXTENSION vector UPDATE"'
```

18から19のような大きな更新では、データの形式が変わるため、この方法は使えない。設計書の11.4による。

### 作り直し（全データを消す）

初期化SQL（`db/initdb/`）は、データが空のときだけ動く。直した内容を反映するには、ボリュームごと消して作り直す。

> **警告**: `docker compose down -v` は、登録済みのデータをすべて消す。元に戻せない。残したいデータがあれば、必ず先に `ops/backup.sh` を実行し、成功したことを確かめる。

```bash
ops/backup.sh && docker compose down -v    # バックアップに失敗したら消さない
docker compose up -d --build --wait
```

ロールも作り直されるので、パスワードは `.env` の値に戻る（7章で `.env` も直していれば同じ値になる）。

空のデータベースに、バックアップを戻す。6.2と6.3と同じ手順である。初期化SQLでテーブルの形を変えた場合、復元で戻るのは変更前の形なので、復元の代わりにCSVを取り込み直す。

```bash
dump=$(ls -t backup/fitsdb_*.dump | head -1)
ops/restore.sh "$dump" fits_restored
docker compose exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres' <<'SQL'
SELECT count(pg_terminate_backend(pid)) AS disconnected
FROM pg_stat_activity WHERE datname IN ('fitsdb', 'fits_restored');
ALTER DATABASE fitsdb RENAME TO fitsdb_old;
ALTER DATABASE fits_restored RENAME TO fitsdb;
SQL
docker compose exec -T db sh -c 'dropdb -U "$POSTGRES_USER" fitsdb_old'
docker compose exec -T db sh -c 'psql -X -U fits_reader -d "$POSTGRES_DB" -c "SELECT count(*) FROM fits_images"'
```

## 10. よくあるエラーと対処

### 起動

| 表示 | 原因と対処 |
|---|---|
| `required variable ... is missing a value` | `.env` がないか、`postgres/` の外で実行している |
| `port is already allocated`、`address already in use` | ポートが使われている。`.env` の `DB_PORT` を変えて `docker compose up -d --wait` をやり直す |
| `container ... is unhealthy` | `docker compose logs db` で原因を見る。初期化SQLの誤りなら、直してから9章の「作り直し」を行う |
| 初期化SQLを直したのに反映されない | データが空のときだけ動く。9章の「作り直し」を行う |
| ログに `in 18+, these Docker images are configured to store database data in a ...` | ボリュームの位置が古い書き方（`/var/lib/postgresql/data`）になっている。`compose.yaml` を元に戻す |

### 接続

| 表示 | 原因と対処 |
|---|---|
| `password authentication failed` | パスワードが違う。`.env` を後から変えた場合は、7章の手順でデータベースの側も変える。`fits_owner` ではログインできない |
| `too many connections for role` | ロールの接続数の上限に達した。使い終わった接続を閉じる |
| `canceling statement due to statement timeout` | `fits_reader` の検索が30秒を超えた。条件を絞る |

### 取り込み

| 表示 | 原因と対処 |
|---|---|
| `CSVのパスを -v csv=... で指定してください`（続けて `division by zero`） | `-v csv=` がない。`division by zero` は、処理を止めるためにわざと起こしたエラーである |
| `No such file or directory` | コンテナ内のパス（`/import/ファイル名`）を渡す。CSVは `import/` に置く |
| `column name mismatch in header line` | 列名か順番が違う。見た目が正しいのに1列目で出るときは、ファイルの先頭にBOMがある。BOMなしのUTF-8で保存し直す（Excelの「CSV UTF-8」はBOMが付く） |
| `invalid byte sequence for encoding "UTF8"` | 文字コードがUTF-8でない。UTF-8で保存し直す |
| `null value in column ...` | 必須の列が空欄になっている |
| `未登録のストレージです` | 5.4の手順でストレージを追加するか、CSVの誤字を直す |
| `未登録の画像です` | 先に画像のCSVを取り込む。パスの誤字も確かめる |
| `violates check constraint "fits_images_relative_path_check"` | パスの先頭に `/` があるか、`..` を含む |
| `violates check constraint "image_features_check"` | ベクトルの次元数が、登録済みのモデルと違う。別のモデルなら、別の名前にする |
| `duplicate key value violates unique constraint "stg_..."` | 特徴量のCSVに、同じ画像と同じモデルの行が2つある |
| `permission denied for table ...` | そのロールに許していない操作である。5.4を見る |

### 検索

| 表示 | 原因と対処 |
|---|---|
| `different vector dimensions` | 次元数の違うモデル同士を比べている。`feature_model_id` が同じもの同士に絞る |

### バックアップと復元

| 表示 | 原因と対処 |
|---|---|
| `service "db" is not running` | 起動していない。`docker compose up -d --wait` を実行する |
| `database "..." already exists` | 復元先の名前が使われている。別の名前にする。前回の復元が途中で失敗すると、空のデータベースが残る。中身が要らないことを確かめてから、下のコマンドで消す |
| `database "..." is being accessed by other users` | 名前の入れ替えの直前に、別の接続ができた。もう一度実行する |

```text
docker compose exec -T db sh -c 'dropdb -U "$POSTGRES_USER" fits_restored'
```
