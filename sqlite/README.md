# SQLite模擬版

Dockerが使えない環境でも、テーブルを作り、CSVを取り込み、検索するまでの流れを体験するための、学習用のおまけ。本体（`../postgres/`）と同じ品質や機能は目指していない。

必要なものは `sqlite3` コマンドだけ。3.33以降を使う（`.import` の `--csv` と `.mode` の表示のため。確認した版は3.45.1）。Ubuntuなら `apt-get install sqlite3` で入る。Windowsでは確認していない。

## 使い方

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

- 取り込みのたびに、`inserted=3 csv_rows=3` のように、登録した数とCSVの行数を表示する。特徴量では `saved=3 csv_rows=3` と表示し、上書きした数も含む。
- 画像を最初に取り込む。特徴量とラベルの順番は問わない。CSVの形式は `import/` のサンプルを参照。
- パスに空白があるときは、`".import --csv 'my data.csv' stg"` のように `'` で囲む。
- 自分でつないで行を直したり消したりするときは、最初に `PRAGMA foreign_keys = ON;` を実行する。忘れると、存在しない相手への参照や、消した画像の特徴量が残る。

## 本体との違い

テーブル名、列名、CSVの形式は本体と同じ。違うのは次の点。

| 項目 | 本体 | SQLite版 |
|---|---|---|
| 特徴ベクトル | `vector` 型 | JSON配列の文字列 |
| 類似検索 | コサイン距離 | ユークリッド距離の2乗をSQLで計算する。順位が本体と変わることがある |
| 日時 | `timestamptz` 型 | UTCにそろえた文字列 |
| 型の検査 | 型が合わない値は必ずエラー | 検査が緩いため、主な列だけCHECK制約で補う。たとえば `file_size_bytes` には、数字でない文字列も入り、`sha256` は長さしか調べない |
| 外部キー | 常に有効 | 接続のたびに `PRAGMA foreign_keys = ON;` が必要 |
| 取り込み用の表 | 一時テーブル | 普通のテーブル `stg`。失敗すると残るが、次の取り込みで消える |
| 新しいマスタの表示 | 追加した名前を表示する | 表示しない |
| エラーの表示 | 未登録の名前を示す | 制約違反としてだけ表示する |
| CSVの列順 | 固定 | 列名で対応させるので、順番は問わない |
| 特徴量のCSVに、同じ画像と同じモデルの行が2つあるとき | エラー | 後の行で上書きする |
| ロールと権限、バックアップ | ある | ない。DBは1つのファイルなので、使っていないときに写せばバックアップになる |

どちらも、取り込みに失敗したら全件を取り消す。

## ファイル

| ファイル | 内容 |
|---|---|
| `schema.sql` | テーブル、索引、初期データ |
| `import_fits.sql`、`import_features.sql`、`import_labels.sql` | 画像、特徴量、ラベルの取り込み |
| `queries.sql` | 検索の例 |
| `import/` | サンプルCSV。本体のものの写しで、本体を変えても自動では変わらない |
| `tests/` | 試験。`tests/run_tests.sh` で一括実行する。項目と結果は `tests/test_spec.md` |
