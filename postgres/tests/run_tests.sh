#!/bin/bash
# 03_test_spec.md の試験を一括で実行する
# 使い方: tests/run_tests.sh             T-01 から T-44 のすべて（3分ほど）
#         tests/run_tests.sh --no-perf   性能の試験（T-42、T-43）を除く。直しながら確かめるとき用
# 開発用とは別のプロジェクト名とポートで動かし、終わったら片付ける。1つでも失敗したら1で終了する
set -uo pipefail
cd "$(dirname "$0")/.."
PERF=1
case ${1:-} in
  "") ;;
  --no-perf) PERF=0 ;;
  *) echo "使えない指定です: $1" >&2; exit 2 ;;
esac

# 環境変数は .env より優先されるので、開発用の設定は使われない。backup.sh と restore.sh にも効く
export COMPOSE_PROJECT_NAME=fitsdb_test DB_PORT=55432
export POSTGRES_USER=fits_admin POSTGRES_DB=fitsdb
export POSTGRES_PASSWORD=pw_admin_7Kq2 LOADER_PASSWORD=pw_loader_9Xw4
export READER_PASSWORD=pw_reader_3Zt8 BACKUP_PASSWORD=pw_backup_5Vm1
NEW_READER_PASSWORD=pw_changed_6Hn3

WORK=$(mktemp -d)
export BACKUP_DIR=$WORK/backup
mkdir "$BACKUP_DIR"
DOC=docs/01_database_design.md
cleanup() { docker compose down -v --rmi local >/dev/null 2>&1; rm -rf "$WORK"; }
trap cleanup EXIT

# ---- 道具 ----------------------------------------------------------------

DB=$POSTGRES_DB
OUT=""; RC=0            # 直前の run の出力と終了コード
declare -A RESULT       # 試験番号ごとの結果
CUR=""

begin() { CUR=$1; RESULT[$CUR]=合格; echo "== $1 $2"; }
ng()    { RESULT[$CUR]=不合格; echo "   NG: $1"; }
ok()    { echo "   ok: $1"; }
eq()    { if [[ $2 == "$3" ]]; then ok "$1"; else ng "$1（期待: $3、実際: $2）"; fi; }
run()   { OUT=$("$@" 2>&1 </dev/null); RC=$?; }
succeeds() { local n=$1; shift; run "$@"; if ((RC == 0)); then ok "$n"; else ng "$n（終了コード $RC）"; echo "$OUT"; fi; }
# 失敗すること、期待した理由であること、どのテーブルの内容も変わらないことを確かめる
rejects() {
  local n=$1 pattern=$2 before; shift 2
  before=$(digest)
  run "$@"
  if ((RC == 0)); then ng "$n（エラーにならない）"
  elif ! grep -qE "$pattern" <<<"$OUT"; then ng "$n（エラーの理由が違う）"; echo "$OUT"
  elif [[ $(digest) != "$before" ]]; then ng "$n（データが変わった）"
  else ok "$n → $(grep -m1 -E "$pattern" <<<"$OUT")"; fi
}

as()  { local u=$1; shift; docker compose exec -T db psql -X -v ON_ERROR_STOP=1 -U "$u" -d "$DB" "$@"; }
val() { as "$POSTGRES_USER" -Atc "$1" </dev/null; }
owner() { as "$POSTGRES_USER" -c 'SET ROLE fits_owner' -c "$1"; }
import() { as fits_loader -v csv="$2" -f "/sql/import_$1.sql"; }
D=/tmp/data
put_data() { docker compose cp tests/data db:$D >/dev/null 2>&1; }

TABLES="storages telescopes instruments filters targets fits_images feature_models image_features labels image_labels"
# 全テーブルの件数と、全行の内容から計算したハッシュ
digest() {
  local t q=""
  for t in $TABLES; do
    q+="${q:+ UNION ALL }SELECT '$t', count(*), sum(hashtextextended(t::text, 0)::numeric) FROM $t t"
  done
  val "$q ORDER BY 1"
}
count() { val "SELECT count(*) FROM $1"; }
# 設計書の見出しの下にある、n番目のSQLを取り出す
doc_sql() { awk -v h="### $1 " -v n="$2" 'index($0,h)==1{f=1;next} f&&/^##/{exit} f&&/^```sql/{c++;g=1;next} /^```/{g=0} g&&c==n' $DOC; }

wait_healthy() {
  for _ in $(seq 60); do
    [[ $(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -aq db)") == healthy ]] && return 0
    sleep 1
  done
  return 1
}
seconds() { # コマンドの所要時間（秒）を SEC に入れる
  local s; s=$(date +%s%N); run "$@"; SEC=$(awk -v a="$s" -v b="$(date +%s%N)" 'BEGIN{printf "%.2f",(b-a)/1e9}')
}
within() { if ((RC == 0)) && awk -v a="$SEC" -v b="$2" 'BEGIN{exit !(a<=b)}'; then ok "$1: ${SEC}秒（目標 $2秒以内）"; else ng "$1: ${SEC}秒（目標 $2秒以内、終了コード $RC）"; echo "$OUT" | tail -5; fi; }

# ---- 構築と画像の取り込み --------------------------------------------------

docker compose down -v >/dev/null 2>&1

begin T-01 "空の状態から起動する"
succeeds "起動してhealthyになる" docker compose up -d --build --wait
((RC == 0)) || { echo "起動できないので中止します"; exit 1; }
eq "10テーブル" "$(val "SELECT count(*) FROM pg_tables WHERE schemaname='public' AND tableowner='fits_owner'")" 10
eq "4つのロール" "$(val "SELECT string_agg(rolname, ',' ORDER BY rolname) FROM pg_roles WHERE rolname ~ '^fits_' AND NOT rolsuper")" "fits_backup,fits_loader,fits_owner,fits_reader"
eq "初期データ" "$(val "SELECT storage_name || ' ' || base_path FROM storages")" "main /data/fits"
put_data

begin T-06 "サンプルCSVを取り込む"
succeeds "取り込み" import fits /import/sample.csv
eq "登録3件、飛ばし0件" "$(grep -cE '^ +3 \| +3 \| +0$' <<<"$OUT")" 1
eq "新しい装置が望遠鏡名と共に表示される" "$(grep -cE '^ TEL-[AB] +\| CAM-1' <<<"$OUT")" 2
eq "画像と関連するマスタ" "$(val "SELECT relative_path, telescope_name, instrument_name, filter_name, target_name, exposure_sec, width_px, height_px, file_size_bytes, sha256 IS NULL
  FROM fits_images JOIN instruments USING (instrument_id) JOIN telescopes USING (telescope_id) JOIN filters USING (filter_id) LEFT JOIN targets USING (target_id) ORDER BY 1")" \
"2026/12/01/img_0001.fits|TEL-A|CAM-1|V|M31|30|2048|2048|8392320|t
2026/12/01/img_0002.fits|TEL-A|CAM-1|R|M31|30|2048|2048|8392320|t
2026/12/01/img_0003.fits|TEL-B|CAM-1|Clear||5.5|1024|1024|2102400|t"

begin T-07 "同じCSVをもう一度取り込む"
before=$(digest)
succeeds "取り込み" import fits /import/sample.csv
eq "登録0件、飛ばし3件" "$(grep -cE '^ +3 \| +0 \| +3$' <<<"$OUT")" 1
eq "内容が変わらない" "$(digest)" "$before"

begin T-18 "base_path と relative_path をつなぐ"
eq "完全なパス" "$(val "SELECT base_path || '/' || relative_path FROM fits_images JOIN storages USING (storage_id) ORDER BY 1 LIMIT 1")" /data/fits/2026/12/01/img_0001.fits

# ---- 特徴量とラベルの取り込み、検索の例 --------------------------------------

begin T-19 "特徴量のサンプルCSVを取り込む"
succeeds "取り込み" import features /import/sample_features.csv
eq "3件登録" "$(count image_features)" 3
eq "モデル名と次元数" "$(val "SELECT model_name, dimension FROM feature_models")" "demo_v1|4"

begin T-23 "ラベルのサンプルCSVを取り込む"
succeeds "取り込み" import labels /import/sample_labels.csv
eq "登録3件、飛ばし0件" "$(grep -cE '^ +3 \| +3 \| +0$' <<<"$OUT")" 1
eq "1枚の画像に2つのラベル" "$(val "SELECT string_agg(label_name, ',' ORDER BY label_name) FROM image_labels JOIN labels USING (label_id) JOIN fits_images USING (image_id) WHERE relative_path LIKE '%img_0001.fits'")" "good,has_star"

begin T-24 "同じラベルのCSVをもう一度取り込む"
before=$(digest)
succeeds "取り込み" import labels /import/sample_labels.csv
eq "登録0件、飛ばし3件" "$(grep -cE '^ +3 \| +0 \| +3$' <<<"$OUT")" 1
eq "内容が変わらない" "$(digest)" "$before"

begin T-28 "設計書の検索の例を実行する"
Q_GOOD=$(doc_sql 12.6 1); Q_NEAR=$(doc_sql 12.6 2); Q_PERIOD=$(doc_sql 6.1 1)
eq "good の画像のパス" "$(as fits_reader -Atc "$Q_GOOD" </dev/null)" /data/fits/2026/12/01/img_0001.fits
eq "特徴が近い順" "$(as fits_reader -Atc "$Q_NEAR" </dev/null | cut -d'|' -f1)" "/data/fits/2026/12/01/img_0002.fits
/data/fits/2026/12/01/img_0003.fits"
eq "ラベルと期間" "$(as fits_reader -Atc "$Q_PERIOD" </dev/null)" "/data/fits/2026/12/01/img_0001.fits|2026-12-01 12:34:56.789+00"
eq "期間の外なら0件" "$(as fits_reader -Atc "${Q_PERIOD//2026-12-01T/2026-12-02T}" </dev/null)" ""

# ---- コンテナの作り直し ------------------------------------------------------

begin T-02 "コンテナを作り直す"
docker compose logs --no-color db > "$WORK/log_first.txt" 2>&1   # 初期化のログは T-44 で調べる
before=$(digest); old=$(docker compose ps -q db)
succeeds "削除して作り直す" docker compose down
succeeds "起動" docker compose up -d --wait
[[ $(docker compose ps -q db) != "$old" ]] && ok "別のコンテナになった" || ng "コンテナが変わっていない"
eq "データが残る" "$(digest)" "$before"
put_data

# ---- 制約 ------------------------------------------------------------------

INS="INSERT INTO fits_images (storage_id, instrument_id, filter_id, relative_path, observed_at, exposure_sec, width_px, height_px)"
begin T-03 "参照先のない instrument_id で登録する"
rejects "外部キー違反" fits_images_instrument_id_fkey as fits_loader -c "$INS VALUES (1, 99999, 1, 't03.fits', now(), 1, 1, 1)"

begin T-04 "使われている望遠鏡を削除する"
rejects "外部キー違反" instruments_telescope_id_fkey owner "DELETE FROM telescopes WHERE telescope_name = 'TEL-A'"

begin T-05 "必須列をNULLで登録する"
cols=(storage_id instrument_id filter_id relative_path observed_at exposure_sec width_px height_px)
for i in "${!cols[@]}"; do
  v=(1 1 1 "'t05.fits'" "now()" 1 1 1); v[i]=NULL
  rejects "${cols[i]}" "null value in column \"${cols[i]}\"" as fits_loader -c "$INS VALUES ($(IFS=,; echo "${v[*]}"))"
done
succeeds "（対照）NULLがなければ登録できる" as fits_loader -c "$INS VALUES (1, 1, 1, 't05.fits', now(), 1, 1, 1)"

# ---- 画像のCSVのいろいろな場合 ------------------------------------------------

begin T-08 "別の望遠鏡に同じ装置名"
succeeds "取り込み" import fits $D/images_same_instrument.csv
eq "装置が2件に分かれる" "$(val "SELECT telescope_name FROM instruments JOIN telescopes USING (telescope_id) WHERE instrument_name = 'CAM-X' ORDER BY 1")" "TEL-C
TEL-D"

begin T-09 "天体名が空欄の行"
succeeds "取り込み" import fits $D/images_blank_target.csv
eq "引用符の有無によらず target_id がNULL" "$(val "SELECT count(*) FROM fits_images WHERE relative_path LIKE 't09/%' AND target_id IS NULL")" 2
eq "空の名前の天体ができない" "$(val "SELECT count(*) FROM targets WHERE target_name = ''")" 0

begin T-10 "時差表記のない日時"
succeeds "PC側の時間帯が日本でも取り込める" docker compose exec -T -e PGTZ=Asia/Tokyo db psql -X -U fits_loader -d "$DB" -v csv=$D/images_timezone.csv -f /sql/import_fits.sql
eq "表記なしはUTC、+09:00 はUTCに換算" "$(val "SELECT relative_path, observed_at AT TIME ZONE 'UTC' FROM fits_images WHERE relative_path LIKE 't10/%' ORDER BY 1")" "t10/jst.fits|2026-12-02 03:00:00
t10/none.fits|2026-12-02 12:00:00"

begin T-11 "未登録のストレージ名"
rejects "エラー" "未登録のストレージです: nowhere" import fits $D/images_unknown_storage.csv

begin T-12 "露光時間が負、または NaN"
rejects "負" fits_images_exposure_sec_check import fits $D/images_negative_exposure.csv
rejects "NaN" fits_images_exposure_sec_check import fits $D/images_nan_exposure.csv

begin T-13 "列名が違うCSV"
rejects "エラー" 'column name mismatch' import fits $D/images_wrong_header.csv

begin T-14 ".. を含むパス"
rejects "CHECK違反" fits_images_relative_path_check import fits $D/images_parent_path.csv

begin T-15 "同じファイルが2行あるCSV"
succeeds "取り込み" import fits $D/images_duplicate_file.csv
eq "登録1件、飛ばし1件" "$(grep -cE '^ +2 \| +1 \| +1$' <<<"$OUT")" 1
eq "1件だけある" "$(val "SELECT count(*) FROM fits_images WHERE relative_path = 't15/a.fits'")" 1

begin T-16 "存在しないCSV、パスの指定なし"
for k in fits features labels; do
  rejects "$k: 存在しない" 'No such file' import $k /import/none.csv
  rejects "$k: 指定なし" 'CSVのパスを' as fits_loader -f "/sql/import_$k.sql"
done

begin T-17 "空白や引用符を含むパス"
odd="$D/it's a \"test\" file.csv"
{ head -1 tests/data/images_timezone.csv; echo 'main,t17/a.fits,TEL-A,CAM-1,V,,2026-12-02T00:00:00,10,100,100,,'; } > "$WORK/odd.csv"
docker compose exec -T db sh -c 'cat > "$1"' sh "$odd" < "$WORK/odd.csv"
succeeds "取り込み" import fits "$odd"
eq "登録される" "$(val "SELECT count(*) FROM fits_images WHERE relative_path = 't17/a.fits'")" 1

# ---- 特徴量とラベルのいろいろな場合 --------------------------------------------

begin T-20 "値を変えた特徴量を取り込む"
old=$(val "SELECT max(updated_at) FROM image_features")
succeeds "取り込み" import features $D/features_updated.csv
eq "上書きされ、件数は3のまま" "$(val "SELECT feature_vector FROM image_features JOIN fits_images USING (image_id) ORDER BY relative_path")" "[0.5,0.5,0.5,0.5]
[0.6,0.6,0.6,0.6]
[0.7,0.7,0.7,0.7]"
eq "updated_at が新しくなる" "$(val "SELECT min(updated_at) > '$old' FROM image_features")" t

begin T-21 "NaN を含むベクトル"
rejects "エラー" 'NaN not allowed in vector' import features $D/features_nan.csv

begin T-22 "同じ画像と同じモデルの行が2つ"
rejects "エラー" 'duplicate key value .*stg_' import features $D/features_duplicate.csv

begin T-25 "未登録の画像を指す特徴量とラベル"
rejects "特徴量" '未登録の画像です: main:t25/none.fits' import features $D/features_unknown_image.csv
rejects "ラベル" '未登録の画像です: main:t25/none.fits' import labels $D/labels_unknown_image.csv

begin T-29 "登録済みのモデルと次元数が違う"
rejects "CHECK違反" image_features_check import features $D/features_wrong_dimension.csv

begin T-30 "1つのCSVの中で次元数が食い違う"
rejects "CHECK違反" image_features_check import features $D/features_mixed_dimension.csv

begin T-31 "次元数が違う別のモデルを追加する"
succeeds "取り込み" import features $D/features_other_model.csv
eq "同じ画像に両方のモデル" "$(val "SELECT model_name, vector_dims(feature_vector) FROM image_features JOIN feature_models USING (feature_model_id) JOIN fits_images USING (image_id) WHERE relative_path LIKE '%img_0001.fits' ORDER BY 1")" "demo_v1|4
demo_v2|2"

begin T-32 "512次元のベクトル"
awk 'BEGIN{print "storage_name,relative_path,model_name,feature_vector"; printf "main,2026/12/01/img_0001.fits,model_512,\"["; for(i=1;i<=512;i++) printf "%s%.4f",(i>1?",":""),i/512; print "]\""}' > "$WORK/f512.csv"
docker compose cp "$WORK/f512.csv" db:$D/f512.csv >/dev/null 2>&1
succeeds "取り込み" import features $D/f512.csv
eq "512次元で登録される" "$(val "SELECT dimension, vector_dims(feature_vector) FROM image_features JOIN feature_models USING (feature_model_id, dimension) WHERE model_name = 'model_512'")" "512|512"

# ---- 権限 ------------------------------------------------------------------

begin T-33 "fits_loader の権限"
P='permission denied|must be owner'
rejects "画像の更新" "$P" as fits_loader -c "UPDATE fits_images SET width_px = 1"
rejects "画像の削除" "$P" as fits_loader -c "DELETE FROM fits_images"
rejects "テーブルの作成" "$P" as fits_loader -c "CREATE TABLE t33 (a int)"
rejects "テーブルの削除" "$P" as fits_loader -c "DROP TABLE labels CASCADE"
rejects "storages への登録" "$P" as fits_loader -c "INSERT INTO storages (storage_name, base_path) VALUES ('x', '/x')"
succeeds "ラベルの取り外し" as fits_loader -c "DELETE FROM image_labels USING labels l WHERE l.label_id = image_labels.label_id AND l.label_name = 'cloudy'"
eq "cloudy だけが外れる" "$(val "SELECT string_agg(label_name, ',' ORDER BY label_name) FROM image_labels JOIN labels USING (label_id)")" "good,has_star"

begin T-34 "fits_reader の権限"
eq "参照できる" "$(as fits_reader -Atc "SELECT count(*) FROM storages" </dev/null)" 1
RW='SET default_transaction_read_only = off'
rejects "既定では読み取り専用" 'read-only transaction' as fits_reader -c "INSERT INTO labels (label_name) VALUES ('x')"
rejects "設定を外しても登録できない" 'permission denied for table labels' as fits_reader -c "$RW" -c "INSERT INTO labels (label_name) VALUES ('x')"
rejects "設定を外しても一時テーブルを作れない" 'permission denied to create temporary tables' as fits_reader -c "$RW" -c "CREATE TEMP TABLE t34 (a int)"

begin T-35 "コンテナの外からの接続"
outside() { # 同じネットワークの別のコンテナから、パスワードを使って接続する
  docker run --rm --network "${COMPOSE_PROJECT_NAME}_default" -e PGPASSWORD="$2" "${COMPOSE_PROJECT_NAME}-db" \
    psql -X -w -h db -U "$1" -d "$DB" -Atc "SELECT current_user"
}
eq "公開先は127.0.0.1だけ" "$(docker compose port db 5432)" "127.0.0.1:$DB_PORT"
succeeds "（対照）正しいパスワードなら接続できる" outside fits_reader "$READER_PASSWORD"
rejects "誤ったパスワード" 'password authentication failed' outside fits_reader wrong
rejects "fits_owner" 'password authentication failed|not permitted to log in' outside fits_owner "$POSTGRES_PASSWORD"

begin T-36 "fits_owner が作った新しいテーブル"
succeeds "作成" owner "CREATE TABLE t36_new (a int)"
succeeds "fits_reader で参照できる" as fits_reader -c "SELECT * FROM t36_new"
succeeds "片付け" owner "DROP TABLE t36_new"

# ---- 削除時の動作 ------------------------------------------------------------

begin T-26 "画像を1件削除する"
others="SELECT (SELECT count(*) FROM fits_images), (SELECT count(*) FROM image_features), (SELECT count(*) FROM image_labels),
  (SELECT count(*) FROM labels), (SELECT count(*) FROM feature_models), (SELECT count(*) FROM instruments)"
IFS='|' read -r a b c d e f <<<"$(val "$others")"
eq "削除前に特徴量3件、ラベル2件がある" "$(val "SELECT (SELECT count(*) FROM image_features WHERE image_id = i.image_id), (SELECT count(*) FROM image_labels WHERE image_id = i.image_id) FROM fits_images i WHERE relative_path LIKE '%img_0001.fits'")" "3|2"
succeeds "削除" owner "DELETE FROM fits_images WHERE relative_path = '2026/12/01/img_0001.fits'"
eq "その画像の分だけが消え、マスタは残る" "$(val "$others")" "$((a-1))|$((b-3))|$((c-2))|$d|$e|$f"
import fits /import/sample.csv >/dev/null 2>&1; import features /import/sample_features.csv >/dev/null 2>&1; import labels /import/sample_labels.csv >/dev/null 2>&1

begin T-27 "使われているラベルを削除する"
rejects "外部キー違反" image_labels_label_id_fkey owner "DELETE FROM labels WHERE label_name = 'good'"

# ---- バックアップと復元 --------------------------------------------------------

begin T-37 "バックアップと復元"
succeeds "backup.sh" ops/backup.sh
dump=$(tail -1 <<<"$OUT")
eq "所有者だけが読める" "$(ls -l "$dump" | cut -c1-10)" "-rw-------"
eq "backup/ の中身と .env はGitの対象外" "$(git check-ignore backup/fitsdb_x.dump backup/fitsdb_x.dump.part .env | wc -l)" 3
before=$(digest)
succeeds "restore.sh" ops/restore.sh "$dump" fits_restored
eq "全テーブルの件数と内容が一致する" "$(DB=fits_restored digest)" "$before"
DB=fits_restored
succeeds "復元先で fits_loader が取り込める" import fits $D/images_same_instrument.csv
succeeds "復元先で fits_reader が参照できる" as fits_reader -c "$Q_GOOD"
DB=$POSTGRES_DB

begin T-40 "既にあるDB名を指定して復元する"
rejects "エラー" 'already exists' ops/restore.sh "$dump" "$POSTGRES_DB"

begin T-38 "接続できない状態でバックアップする"
touch -d '9 days ago' "$BACKUP_DIR/fitsdb_old.dump"
before=$(ls -la "$BACKUP_DIR" | tail -n +4)
docker compose stop db >/dev/null 2>&1
run ops/backup.sh
((RC != 0)) && ok "エラーで終わる（終了コード $RC）" || ng "エラーにならない"
eq "壊れたファイルも途中のファイルも残らず、古いものも消えない" "$(ls -la "$BACKUP_DIR" | tail -n +4)" "$before"
docker compose up -d --wait >/dev/null 2>&1

begin T-39 "8日以上前のバックアップがある"
touch -d '6 days ago' "$BACKUP_DIR/fitsdb_recent.dump"
succeeds "backup.sh" ops/backup.sh
[[ ! -e $BACKUP_DIR/fitsdb_old.dump ]] && ok "9日前のものが消える" || ng "9日前のものが残っている"
[[ -e $BACKUP_DIR/fitsdb_recent.dump && -e $dump && -e $(tail -1 <<<"$OUT") ]] && ok "6日前と今日のものは残る" || ng "残るはずのものが消えた"

# ---- 異常終了とログ ------------------------------------------------------------

begin T-41 "DBのプロセスを強制終了する"
before=$(digest)
CP="SELECT pid FROM pg_stat_activity WHERE backend_type = 'checkpointer'"
pid=$(val "$CP")
succeeds "子プロセス（checkpointer、PID $pid）にSIGKILLを送る" docker compose exec -T db kill -9 "$pid"
new=""
for _ in $(seq 30); do new=$(val "$CP" 2>/dev/null) && [[ -n $new && $new != "$pid" ]] && break; sleep 1; done
[[ -n $new && $new != "$pid" ]] && ok "自動で回復し、新しいプロセス（PID $new）に替わった" || ng "プロセスが替わっていない（$pid → $new）"
eq "SIGKILLによる停止がログにある" "$(docker compose logs --no-color db 2>&1 | grep -cE "\(PID $pid\) was terminated by signal 9")" 1
eq "データが残る" "$(digest)" "$before"
cid=$(docker compose ps -q db); n=$(docker inspect -f '{{.RestartCount}}' "$cid")
docker compose exec -T db kill -QUIT 1     # 後始末なしで即座に止まる。PID 1 には、コンテナの中からSIGKILLが効かない
sleep 2
wait_healthy && ok "healthyに戻る" || ng "healthyに戻らない"
eq "親プロセスの停止後、コンテナが自動で再起動した" "$(docker inspect -f '{{.RestartCount}}' "$cid")" "$((n+1))"
eq "データが残る" "$(digest)" "$before"

begin T-44 "ログの記録"
as fits_reader -c "SELECT pg_sleep(1.2)" >/dev/null </dev/null
owner "CREATE TABLE t44_ddl (a int)" >/dev/null; owner "DROP TABLE t44_ddl" >/dev/null
printf '%s\n%s\n' "$NEW_READER_PASSWORD" "$NEW_READER_PASSWORD" | as "$POSTGRES_USER" -c '\password fits_reader' >/dev/null 2>&1
succeeds "\\password で変えたパスワードで接続できる" outside fits_reader "$NEW_READER_PASSWORD"
docker compose logs --no-color db > "$WORK/log_second.txt" 2>&1
has() { grep -qE "$2" "$WORK/log_second.txt" && ok "$1" || ng "$1"; }
has "接続" 'connection authorized: user=fits_reader'
has "切断" 'disconnection: .*user=fits_reader'
has "テーブルの変更" 'statement: CREATE TABLE t44_ddl'
has "1秒を超える検索" 'duration: 1[0-9]{3}\.[0-9]+ ms .*pg_sleep'
grep -q 'database system is ready' "$WORK/log_first.txt" && ok "初期化のログを取得できている" || ng "初期化のログがない"
eq "パスワードが記録されない（初期化、変更を含む）" "$(cat "$WORK"/log_*.txt | grep -cF -e "$POSTGRES_PASSWORD" -e "$LOADER_PASSWORD" -e "$READER_PASSWORD" -e "$BACKUP_PASSWORD" -e "$NEW_READER_PASSWORD")" 0

# ---- 性能 ------------------------------------------------------------------

if ((PERF)); then

begin T-42 "10万件、512次元での性能"
succeeds "乱数の10万件を作る" owner "
  INSERT INTO fits_images (storage_id, instrument_id, filter_id, target_id, relative_path, observed_at, exposure_sec, width_px, height_px, file_size_bytes)
    SELECT 1, 1 + g % 2, 1 + g % 3, 1, format('perf/img_%s.fits', lpad(g::text, 6, '0')), '2026-01-01Z'::timestamptz + g * interval '5 min', 30, 2048, 2048, 8392320 FROM generate_series(1, 100000) g;
  INSERT INTO feature_models (model_name, dimension) VALUES ('perf_512', 512);
  INSERT INTO image_features (image_id, feature_model_id, dimension, feature_vector)
    SELECT i.image_id, m.feature_model_id, 512, (SELECT array_agg((random() - 0.5)::real) FROM generate_series(1, 512) WHERE i.image_id > 0)::vector
    FROM fits_images i, feature_models m WHERE i.relative_path LIKE 'perf/%' AND m.model_name = 'perf_512';
  INSERT INTO labels (label_name) VALUES ('perf_a'), ('perf_b');
  INSERT INTO image_labels (image_id, label_id)
    SELECT image_id, label_id FROM fits_images, labels WHERE relative_path LIKE 'perf/%' AND (label_name = 'perf_a' OR label_name = 'perf_b' AND image_id % 2 = 0);
  ANALYZE fits_images, image_features, labels, image_labels, feature_models"
eq "特徴量が10万件ある" "$(val "SELECT count(*) FROM image_features JOIN feature_models USING (feature_model_id) WHERE model_name = 'perf_512'")" 100000
echo "   容量（索引を含む）: $(val "SELECT string_agg(t || ' ' || pg_size_pretty(pg_total_relation_size(t::regclass)), '、') FROM unnest(ARRAY['fits_images','image_features','image_labels']) t")"
Q_PERIOD=${Q_PERIOD/\'good\'/\'perf_b\'}; Q_PERIOD=${Q_PERIOD/2026-12-01T/2026-06-01T}; Q_PERIOD=${Q_PERIOD/2027-01-01T/2026-07-01T}
Q_NEAR=${Q_NEAR/demo_v1/perf_512}; Q_NEAR=${Q_NEAR/2026\/12\/01\/img_0001/perf\/img_050000}
eq "類似検索が5件を返す" "$(as fits_reader -Atc "$Q_NEAR" </dev/null | wc -l)" 5
eq "ラベルと期間の検索が1か月分の半数を返す" "$(as fits_reader -Atc "$Q_PERIOD" </dev/null | wc -l)" 4320
for i in 1 2 3; do seconds as fits_reader -c "$Q_PERIOD"; within "ラベルと期間での検索 $i回目" 1; done
for i in 1 2 3; do seconds as fits_reader -c "$Q_NEAR"; within "類似画像の検索 $i回目" 2; done
echo "   実行計画:"; as fits_reader -c "EXPLAIN (ANALYZE, BUFFERS) $Q_PERIOD" -c "EXPLAIN (ANALYZE, BUFFERS) $Q_NEAR" </dev/null
awk 'BEGIN{print "storage_name,relative_path,telescope_name,instrument_name,filter_name,target_name,observed_at,exposure_sec,width_px,height_px,file_size_bytes,sha256"
  for(i=1;i<=10000;i++) printf "main,bulk/img_%05d.fits,TEL-%d,CAM-%d,F%d,T%d,2026-11-01T%02d:%02d:%02d,30,2048,2048,8392320,\n",i,i%3,i%5,i%7,i%50,i/3600,i/60%60,i%60}' > "$WORK/bulk.csv"
awk 'BEGIN{srand(1); print "storage_name,relative_path,model_name,feature_vector"
  for(i=1;i<=10000;i++){printf "main,bulk/img_%05d.fits,perf_512,\"[",i; for(j=1;j<=512;j++) printf "%s%.6f",(j>1?",":""),rand()-0.5; print "]\""}}' > "$WORK/bulk_features.csv"
docker compose cp "$WORK/bulk.csv" db:$D/ >/dev/null 2>&1; docker compose cp "$WORK/bulk_features.csv" db:$D/ >/dev/null 2>&1
seconds import fits $D/bulk.csv; within "画像のCSV 1万件の取り込み" 10
eq "1万件登録" "$(val "SELECT count(*) FROM fits_images WHERE relative_path LIKE 'bulk/%'")" 10000
seconds import features $D/bulk_features.csv; within "特徴量のCSV 1万件（512次元）の取り込み" 10
eq "1万件登録" "$(val "SELECT count(*) FROM image_features JOIN fits_images USING (image_id) WHERE relative_path LIKE 'bulk/%'")" 10000

begin T-43 "大きなデータのバックアップと復元"
seconds ops/backup.sh; dump=$(tail -1 <<<"$OUT"); within "バックアップ（$(du -h "$dump" | cut -f1)）" 3600
seconds ops/restore.sh "$dump" fits_restored_big; within "復元" 3600
eq "全テーブルの件数と内容が一致する" "$(DB=fits_restored_big digest)" "$(digest)"

fi

# ---- まとめ ----------------------------------------------------------------

echo; echo "== 結果 $(date +%F) $(val 'SHOW server_version')"
fail=0; pass=0
for i in $(seq -w 1 44); do
  if ((!PERF)) && [[ $i == 42 || $i == 43 ]]; then echo "T-$i 対象外（--no-perf）"; continue; fi
  r=${RESULT[T-$i]:-未実行}; echo "T-$i $r"
  if [[ $r == 合格 ]]; then pass=$((pass+1)); else fail=$((fail+1)); fi
done
echo "合格 $pass、不合格または未実行 $fail"
((fail == 0))
