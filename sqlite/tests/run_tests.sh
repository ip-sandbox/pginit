#!/bin/bash
# test_spec.md の試験 S-01 から S-13 を一括で実行する。使い方: tests/run_tests.sh
# 一時ファイルのDBを使い、fits.db には触れない。1つでも失敗したら1で終了する
set -uo pipefail
cd "$(dirname "$0")/.."
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
DB=$WORK/test.db
fail=0; CUR=""; BAD=0

finish() { [[ -z $CUR ]] && return; if ((BAD)); then echo "$CUR 不合格"; fail=$((fail+1)); else echo "$CUR 合格"; fi; }
begin() { finish; CUR=$1; BAD=0; echo "== $1 $2"; }
ok() { echo "   ok: $1"; }
ng() { echo "   NG: $1"; BAD=1; }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else ng "$1（期待: $3、実際: $2）"; fi; }

q() { sqlite3 "$DB" "PRAGMA foreign_keys = ON" "$1" 2>&1; }
import() { # import 種類 CSV
  sqlite3 "$DB" "DROP TABLE IF EXISTS stg" ".import --csv $2 stg" ".read import_$1.sql" 2>&1
}
# 作業用の stg を除く、全テーブルの内容
content() {
  local t
  for t in storages telescopes instruments filters targets fits_images feature_models image_features labels image_labels; do
    echo "$t"; sqlite3 "$DB" "SELECT * FROM $t ORDER BY 1, 2"
  done
}
# エラーで終わること、期待した理由であること、どのテーブルも変わらないことを確かめる
rejects() {
  local n=$1 pattern=$2 before out rc; shift 2
  before=$(content); out=$("$@"); rc=$?
  if ((rc == 0)); then ng "$n（エラーにならない）"
  elif ! grep -qE "$pattern" <<<"$out"; then ng "$n（エラーの理由が違う: $out）"
  elif [[ $(content) != "$before" ]]; then ng "$n（データが変わった）"
  else ok "$n（終了コード $rc） → $(grep -m1 -E "$pattern" <<<"$out")"; fi
}

begin S-01 "schema.sql を実行する"
sqlite3 "$DB" ".read schema.sql"; eq "終了コード" $? 0
eq "10テーブル" "$(q "SELECT count(*) FROM sqlite_schema WHERE type = 'table'")" 10
eq "初期データ" "$(q "SELECT storage_name, base_path FROM storages")" "main|/data/fits"

begin S-02 "サンプルの画像CSVを取り込む"
eq "3件登録" "$(import fits import/sample.csv)" "inserted=3 csv_rows=3"
eq "画像と関連するマスタ" "$(q "SELECT relative_path, telescope_name, instrument_name, filter_name, target_name, observed_at, exposure_sec, width_px, height_px, file_size_bytes, sha256 IS NULL
  FROM fits_images JOIN instruments USING (instrument_id) JOIN telescopes USING (telescope_id) JOIN filters USING (filter_id) LEFT JOIN targets USING (target_id) ORDER BY 1")" \
"2026/12/01/img_0001.fits|TEL-A|CAM-1|V|M31|2026-12-01T12:34:56.789Z|30.0|2048|2048|8392320|1
2026/12/01/img_0002.fits|TEL-A|CAM-1|R|M31|2026-12-01T12:36:10.000Z|30.0|2048|2048|8392320|1
2026/12/01/img_0003.fits|TEL-B|CAM-1|Clear||2026-12-01T13:00:00.000Z|5.5|1024|1024|2102400|1"

begin S-03 "同じCSVをもう一度取り込む"
before=$(content)
eq "登録0件" "$(import fits import/sample.csv)" "inserted=0 csv_rows=3"
eq "内容が変わらない" "$(content)" "$before"

begin S-04 "時差を付けた日時"
eq "2件登録" "$(import fits tests/data/images_timezone.csv)" "inserted=2 csv_rows=2"
eq "+09:00 はUTCに直り、表記なしはUTCとみなす" "$(q "SELECT relative_path, observed_at FROM fits_images WHERE relative_path LIKE 's04/%' ORDER BY 1")" "s04/jst.fits|2026-12-02T03:00:00.000Z
s04/none.fits|2026-12-02T12:00:00.000Z"

begin S-05 "不正な値を含む画像CSV"
rejects "未登録のストレージ名" 'NOT NULL constraint failed: fits_images.storage_id' import fits tests/data/images_unknown_storage.csv
rejects "負の露光時間" 'CHECK constraint failed.*exposure_sec' import fits tests/data/images_negative_exposure.csv
rejects "数字でない露光時間" 'CHECK constraint failed.*exposure_sec' import fits tests/data/images_text_exposure.csv
rejects ".. を含むパス" 'CHECK constraint failed.*relative_path' import fits tests/data/images_parent_path.csv

begin S-06 "列名が違うCSV、存在しないCSV"
rejects "列名が違う" 'no such column' import fits tests/data/images_wrong_header.csv
rejects "存在しない" 'cannot open' import fits tests/data/none.csv

begin S-07 "特徴量のサンプルCSVを取り込む"
eq "3件登録" "$(import features import/sample_features.csv)" "saved=3 csv_rows=3"
eq "モデル名と次元数" "$(q "SELECT model_name, dimension FROM feature_models")" "demo_v1|4"
sample=$(q "SELECT image_id, feature_vector FROM image_features ORDER BY 1")
eq "2回目（値を変えたCSV）" "$(import features tests/data/features_updated.csv)" "saved=3 csv_rows=3"
eq "上書きされ、件数は3のまま" "$(q "SELECT feature_vector FROM image_features JOIN fits_images USING (image_id) ORDER BY relative_path")" "[0.5,0.5,0.5,0.5]
[0.6,0.6,0.6,0.6]
[0.7,0.7,0.7,0.7]"
import features import/sample_features.csv >/dev/null
eq "元のCSVを取り込むと元の値に戻る" "$(q "SELECT image_id, feature_vector FROM image_features ORDER BY 1")" "$sample"

begin S-08 "モデルと次元数が違うベクトル"
rejects "エラー" 'CHECK constraint failed.*feature_vector' import features tests/data/features_wrong_dimension.csv

begin S-09 "ラベルのサンプルCSVを取り込む"
eq "3件登録" "$(import labels import/sample_labels.csv)" "inserted=3 csv_rows=3"
eq "2回目は登録0件" "$(import labels import/sample_labels.csv)" "inserted=0 csv_rows=3"
eq "3件のまま" "$(q "SELECT count(*) FROM image_labels")" 3

begin S-10 "未登録の画像を指す特徴量とラベル"
rejects "特徴量" 'NOT NULL constraint failed: image_features.image_id' import features tests/data/features_unknown_image.csv
rejects "ラベル" 'NOT NULL constraint failed: image_labels.image_id' import labels tests/data/labels_unknown_image.csv

rejects "（追加）空欄のモデル名" 'NOT NULL constraint failed: image_features.feature_model_id' import features tests/data/features_blank_model.csv

begin S-11 "queries.sql を実行する"
out=$(sqlite3 "$DB" ".read queries.sql" 2>&1); eq "終了コード" $? 0
eq "good の画像と、特徴が近い順の画像" "$(grep -oE '(/data/fits/)?2026/12/01/img_[0-9]+\.fits' <<<"$out")" "/data/fits/2026/12/01/img_0001.fits
2026/12/01/img_0002.fits
2026/12/01/img_0003.fits"

begin S-12 "使われているラベルを消す"
rejects "外部キー違反" 'FOREIGN KEY constraint failed' q "DELETE FROM labels WHERE label_name = 'good'"

begin S-13 "画像を1件消す"
eq "削除前の特徴量とラベル" "$(q "SELECT (SELECT count(*) FROM image_features), (SELECT count(*) FROM image_labels)")" "3|3"
q "DELETE FROM fits_images WHERE relative_path = '2026/12/01/img_0001.fits'"
eq "その画像の特徴量1件とラベル2件だけが消える" "$(q "SELECT (SELECT count(*) FROM image_features), (SELECT count(*) FROM image_labels), (SELECT count(*) FROM labels)")" "2|1|3"

finish
echo; echo "== $(date +%F) SQLite $(sqlite3 --version | cut -d' ' -f1): 合格 $((13-fail))、不合格 $fail"
((fail == 0))
