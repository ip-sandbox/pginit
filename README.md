# FITS画像管理データベース

FITS画像の情報を蓄積し、検索するデータベース。勉強用のリポジトリで、2つのディレクトリに分かれている。

| ディレクトリ | 内容 | 必要なもの |
|---|---|---|
| [postgres/](postgres/README.md) | 本体。PostgreSQL 18をDockerで動かす。設計書、手順書、試験を含む | Docker |
| [sqlite/](sqlite/README.md) | 学習用のおまけ。Dockerなしで、同じ流れを体験できる | `sqlite3` コマンド |

どちらも単独で動き、互いのファイルは参照しない。初めて読むなら、[本体のREADME](postgres/README.md)から始める。

作業計画と審査の記録は `plan/` にある。
