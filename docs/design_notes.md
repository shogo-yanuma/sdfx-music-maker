# 設計メモ / 保留中の判断

## ミキサーのチャンネルごとに Bus を分ける方法（フェーズ5）

現在は SfxEngineStream が 1 本で、全部の音をステレオ 1 系統で出している。
チャンネルごとに Godot の Bus（＝ミキサートラック）へ送るには、次の 2 案がある。

1. **ミキサートラックごとに AudioStreamPlayer ＋ 出力専用ストリームを作る**。
   全ストリームが同じ EngineCore を共有し、`render(channel_mask)` で担当チャンネルだけを描く。
   各プレイバックの `_mix` は同じミックスブロックで 1 回ずつ呼ばれるので、
   「シーケンサーを進めるのはブロックごとに 1 回だけ」にすれば同期が保てる（要検証）。
2. エフェクトもエンジン内で自作して、出力は 1 本のままにする。オフライン書き出しが速くなるが、作る量が多い。

まずは案 1 を検証する。

## 書き出し

- いまの想定はリアルタイムでの録音（AudioEffectRecord）。曲の長さぶん時間がかかる。
- Godot 単体では OGG を書けない。ffmpeg か oggenc を同梱して変換する（フェーズ7でインストールが必要）。

## 同梱サンプルとエクスポート

- `FileAccess.get_file_as_bytes("res://...wav")` で生の WAV を読んでいる。エディタでは動くが、
  エクスポートしたアプリには `.wav` の原本が含まれない（インポート済みリソースだけになる）。
  エクスポートを作る前に、`samples/` の import 設定を「Keep File」にするか、export の include filter に `*.wav` を足す。
- ユーザーが追加する音源は `user://` か任意のパスから読むので、この問題は起きない。

## 音源の素材

- `samples/kit_basic` は数式で合成したつなぎの音源。
- 候補（2026-11-28 時点の調査。同梱前にライセンス本文を必ず確認する）
  - VCSL（Versilian Community Sample Library）: CC0、WAV、打楽器を含む幅広い楽器。容量が大きいので一部だけ同梱する想定
  - FreePats（Acoustic Grand Piano など）: CC0 と明記されたもの。SF2 版は由来が違うので注意
  - Karoryfer Samples の一部（Swirly Drums など）、SM Drums（Public Domain）: 生ドラム。いずれも大容量
  - MusicRadar の SampleRadar はロイヤリティフリーだが再配布不可なので同梱には使えない
- アプリに同梱して配布するので、差し替えるフリー素材は**再配布できるライセンス（CC0 が望ましい）**であることを確認する。
- OGG や FLAC の音源の読み込みは未対応（WAV のみ）。
