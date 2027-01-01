---
id: gitlab-and-company-network
knowledge_id: gitlab-and-company-network
title: GitLab and Company Network（会社のネットワーク）
status: current
category_path: gitlab-and-network
created_at: 2027-01-01T06:42:10.504619925Z
last_updated: 2027-01-01T06:42:10.504619925Z
source_event_ids: []
---

# GitLab と会社のネットワーク

## 通信の中身を検査するネットワーク

- 会社によっては、独自の証明書で通信を検査している。Windows は信用していても、Ubuntu とコンテナは知らないため、証明書のエラーになる。
- 先に Windows の証明書を Ubuntu、Docker、開発コンテナへ渡す。エラーを無視する設定は最後の手段とし、対象をその GitLab だけに絞り、危険を説明してから選んでもらう。
- VS Code の拡張機能の追加と Python も、それぞれ証明書の指定が要る。1 つ通っても、ほかが通るとは限らない。

## WSL のネットワーク

- VPN などで WSL からつながらない場合、`networkingMode=virtioproxy` で直ることがある。WSL の再起動が要り、ほかの作業も止まるので、ボタンを押す前に説明する。

## GitLab の権限

- 初期設定では、Developer は保護された `main` に最初の push ができない。作成先には、Maintainer 以上のグループだけを出す。
- Web の確認画面を使えない GitLab もあるため、ログインはアクセストークンで行う。値は本人が入力し、チャットやファイルに書かない。

## GitHub の回数制限

- ログインしていないと、同じ回線の全員で 1 時間に 60 回まで。社内では、ほかの人の分で使い切ることがある。ログインしていれば、その資格を使う。

## GitLab は手元で試せる

- 使い捨ての GitLab CE を Docker で立てると、証明書、権限、入れ子のグループまで試せる。メモリは約 4 GB。`glab` の細かい動きは、実物で確かめる。

## GitLab の URL にポート番号があるとき

- `glab api --hostname` は、`gitlab.example.com:8929` のような名前を断る（invalid hostname）。環境変数 `GITLAB_HOST` なら受け付けるので、`glab api` にはこれで渡す。
- `glab auth login --hostname` と `glab config --host`、git の認証は、ポート番号付きでも動く。
- 使い捨ての GitLab は、`external_url` にポート番号を付けた形でも試す。付けないと、この不具合は見つからない。
