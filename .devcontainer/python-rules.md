---
apiVersion: agent.meta/v1
kind: policy
id: python-rules
uid: 5b0c1a52-6a0e-4b57-9d0c-2f4f5f0a7c11
title: Python Rules
scope: path
activation:
    mode: trigger
paths:
    - "**/*.py"
    - "**/requirements*.txt"
---
# Python のルール (Python Rules)

本プロジェクトの言語の決まりは変えない。Python は、人が Python を使うと指示したときだけ使う。使うときは、次を守る。

- 部品（パッケージ）は、使うフォルダーの仮想環境に入れる。システムには入れず、`--break-system-packages` も使わない。
  - 作る: `python -m venv .venv`
  - 入れる: `.venv/bin/pip install -r requirements.txt`
- 直接使う部品は、版を固定して `requirements.txt` に書く（例: `requests==2.32.5`）。部品を足す・消す・版を変えるときは、同じコミットで直す。
- 新しい部品を足すときは、名前と理由を人に説明する。標準ライブラリで足りるなら足さない。
- `.venv/` はコミットしない。
