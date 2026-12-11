# SDFX Music Maker

自作リズムゲーム **SoundFreaX** 用の楽曲制作をきっかけに作っている、デスクトップ向けの汎用 DAW。
書き出しは一般的な OGG / WAV（特定のゲームの形式には依存しない）。

- Engine: **Godot 4.8**（UI・データは GDScript）
- 音声エンジン: **C++ GDExtension**（`gdextension/`、godot-cpp を submodule で同梱）
- 操作感の目標: FL Studio（モバイル版を含む）のパターン → プレイリストの流れ

![SDFX Music Maker の画面（macOS）](docs/images/screenshot.png)

## セットアップ

```bash
git clone --recursive <repo>        # 既に clone 済みなら: git submodule update --init
python tools/gen_kit_basic.py       # 検証用ドラムキットを合成（samples/kit_basic/）
python tools/make_analog_kit.py     # 808 / 909 タイプのアナログ風ドラムキットを合成（samples/analog_kit/、要 numpy）
tools/build_engine.sh               # 音声エンジンをビルド → bin/ に .dll（Windows）/ .dylib（macOS）
```

必要なもの: Godot 4.8、CMake 3.17+、Python 3 と、C++ コンパイラ。

| OS | C++ | 出力されるライブラリ |
|---|---|---|
| Windows | Visual Studio 2022 以降の C++ ツール（Git Bash などから `tools/build_engine.sh`） | `bin/sfx_engine.windows.template_*.x86_64.dll` |
| macOS | Xcode または Command Line Tools（`xcode-select --install`）。Ninja があれば使う（`brew install cmake ninja`） | `bin/sfx_engine.macos.template_*.universal.dylib`（Apple Silicon / Intel 両対応） |

ライブラリが無い状態で Godot エディタを開くと `SfxEngineStream` が見つからないエラーになる。

オーケストラ音源（任意、約 3.1GB）: `tools/fetch_vsco2.sh`。ギター・ベース（任意、約 650MB、要 7-Zip）: `tools/fetch_freepats.sh`。テスト: `tools/run_tests.sh`（Godot は環境変数 `GODOT` で指定。
無ければ PATH の `godot`、macOS は `/Applications/Godot*.app`、Windows は `~/tools/Godot_v4.8-stable_win64/` を探す）。

Windows の実行ファイルの書き出し: Godot に 4.8 のエクスポートテンプレートを入れ、`tools/build_engine.sh release` で
release 版の DLL を作ってから、エディタの「プロジェクト → エクスポート」（プリセット「Windows Desktop」）で書き出す。
書き出し先は `dist/`（git 管理外）。exe・.pck・DLL の 3 つを一緒に配る。オーケストラ・ギター・ベースの音源は入らない
（exe では「ツール → 音源の追加」でダウンロードする）。
アイコンは `app/icon/icon.svg`（16・24 px 用は `icon_small.svg`）。描き直したら `"$GODOT" --headless --path . -s res://tools/make_icon.gd` で exe 用の `icon.ico` を作り直す。

macOS ではショートカットの **Ctrl を Cmd に読み替える**（Cmd+S で保存、Cmd+ドラッグで範囲選択、Cmd+ホイールでズームなど）。
Ctrl+クリックは macOS では右クリックとして扱われるため。F5〜F12 はキーボードの設定によっては fn を押しながら使う。

## ディレクトリ構成

```
app/
├── autoload/     シングルトン
│   ├── undo_mgr.gd      Undo/Redo の履歴（UndoRedo のラッパー）
│   ├── project_mgr.gd   編集中のプロジェクト。編集・保存・読み込みの窓口
│   ├── audio_engine.gd  SfxEngineStream とトランスポート。プロジェクトの変更を音に反映
│   ├── live_input.gd    鍵盤での演奏と録音（MIDI キーボード・PC キーボード）
│   └── mcp_server.gd    MCP サーバー（127.0.0.1 の HTTP。AI から操作する）
├── audio/        エンジン周りの GDScript（キット定義など）
├── core/         画面に依存しないロジック
│   ├── model/    SongProject / ChannelData / PatternData / NoteData / ClipData / MixerTrackData / EffectData
│   ├── effect_catalog.gd     エフェクトの種類とパラメータ定義（エンジンから取得）・値の表示
│   ├── synth_catalog.gd      シンセのパラメータ定義（エンジンから取得）とプリセット
│   ├── song_renderer.gd      曲全体のオフライン描画（書き出し用）
│   ├── automation_target.gd  オートメーションの対象（何を動かすか・値の単位）
│   ├── audio_exporter.gd     描画した曲を OGG / WAV にする（ファイル名・品質）
│   ├── midi_file.gd          標準 MIDI ファイルの解析
│   ├── sfz_instrument.gd     SFZ（マルチサンプル楽器）の解析と、同梱オーケストラの一覧・日本語名
│   ├── channel_loader.gd     チャンネルの音（シンセ・SFZ・サンプル・編集したサンプル）をエンジンに読み込む（再生と書き出しで共通）
│   ├── midi_importer.gd      MIDI → チャンネル・パターン・クリップの組み立て
│   ├── sequence_compiler.gd  プロジェクト → エンジン用イベント列
│   └── path_util.gd          保存時の相対パス変換
├── mcp/          MCP のツール（McpTools: AI から呼べる操作の定義と実行）
├── scenes/main/  メイン画面（レイアウト・メニュー・ファイル操作）
└── ui/           transport_bar / channel_rack / piano_roll / playlist / mixer / synth / automation / export / midi / sample_editor / browser / common
bin/              GDExtension の .gdextension と、ビルドした DLL / dylib（git 管理外）
gdextension/
├── CMakeLists.txt
├── godot-cpp/    submodule（Godot の API 定義を同梱した master を固定。拡張は 4.7 の API でビルドし、4.7 以降で動く）
├── thirdparty/   submodule: libogg / libvorbis（曲の書き出しで OGG を作る）
└── src/
    ├── engine_core.*        Godot 非依存のエンジン本体（シーケンサー・ボイス・ミキサー）
    ├── effects.*            ミキサーのエフェクト（Godot 非依存）
    ├── synth.*              減算シンセ（Godot 非依存）
    ├── ogg_writer.*         OGG Vorbis エンコーダ（libvorbis）
    ├── sfx_engine_stream.*  AudioStream として Godot に公開するラッパー
    ├── wav_loader.*         WAV デコーダ
    └── sample_edit.*        サンプルの非破壊編集（切り取り・逆再生・フェード）・波形・立ち上がりの検出
samples/          同梱音源。各フォルダの samples.cfg に原音の鍵盤・ワンショット・リリースを書く
  vsco2/          オーケストラ音源 VSCO 2 CE（CC0、約 3.1GB）。git 管理外。tools/fetch_vsco2.sh で取得
  freepats/       ギター・ベース音源 FreePats（CC0、約 650MB）。git 管理外。tools/fetch_freepats.sh で取得
tests/            ヘッドレスで回す検証スクリプト（tools/run_tests.sh で一括実行）
tools/            ビルド・素材生成スクリプト
docs/             計画と設計メモ
```

## 操作（現時点）

| 操作 | キー |
|---|---|
| 再生 / 停止 | Space |
| 新規 / 開く / 保存 / 名前を付けて保存 | Ctrl+N / Ctrl+O / Ctrl+S / Ctrl+Shift+S |
| 最近使ったプロジェクト（5 件） | ファイル → 最近使ったプロジェクト。起動すると前回のプロジェクト（最後に開いた・保存したもの）を自動で開く（無ければ新規） |
| 音声ファイルに書き出し（OGG / WAV） | Ctrl+E（ファイル → 音声ファイルに書き出し） |
| 音声ファイルに書き出し（OGG / WAV） | Ctrl+Shift+E（保存するファイル名の拡張子で形式が決まる） |
| 元に戻す / やり直し | Ctrl+Z / Ctrl+Y（Ctrl+Shift+Z） |
| プレイリスト / チャンネルラック / ピアノロール / ブラウザ / ミキサー / シンセ / オートメーション / サンプル | F5 / F6 / F7 / F8 / F9 / F10 / F11 / F12 |
| ステップ入力 / 削除 | 左クリック・ドラッグ / 右クリック・ドラッグ |
| ステップのベロシティ | Alt+ホイール |
| ミュート / ソロ | LED をクリック / 右クリック |
| ノブ（パン・音量） | 上下ドラッグ（Ctrl で細かく）、ホイール、ダブルクリックで既定値 |
| チャンネルの操作 | チャンネル名を右クリック（名前・設定・サンプル差し替え・色・複製・移動・削除） |
| チャンネル追加 | 「＋ チャンネルを追加」→ サンプル（WAV）かシンセのプリセット。WAV はブラウザ／エクスプローラーからドロップでも |
| サンプル差し替え | WAV をチャンネル名の上にドロップ |

### プレイリスト（F5 で表示切り替え）

| 操作 | 入力 |
|---|---|
| クリップを置く / 移動 | 空きを左クリック（左のパターン一覧で選んだパターン）/ クリップを左ドラッグ（別トラックへも） |
| 長さを変える | クリップの右端をドラッグ。**パターンより長くすると繰り返して鳴る**（1 小節のパターンを 4 小節にすると 4 回。クリップの中に繰り返しの境目の線が出る）。短くすると途中で切れる |
| 削除 / 複製 | 右クリック・右ドラッグ、選択して Delete / Shift+ドラッグ |
| パターンを編集 | クリップをクリックするとそのパターンが選択され、チャンネルラック・ピアノロールで編集できる |
| パターンの並べ替え / 色 | 左のパターン一覧をドラッグ（右クリック →「上へ移動」「下へ移動」）/ 右クリック →「色」（クリップの色も変わる） |
| 範囲選択 / 全選択 / 解除 | Ctrl+ドラッグ / Ctrl+A / Esc |
| 再生開始位置 | ルーラーをクリック（緑の三角）。SONG モードで再生するとそこから始まり、停止で戻る |
| ループ範囲 | ルーラーをドラッグ（右クリックで解除）。無ければ曲全体をループ |
| トラックのミュート | トラック名の右の ● |
| トラックの名前 | トラック名をダブルクリック（右クリック →「名前の変更」） |
| トラックの順番 | トラック名をドラッグ（右クリック →「上へ移動」「下へ移動」） |
| トラックの追加・挿入・削除 | いちばん下の「＋ トラックを追加」/ 右クリック →「上に挿入」「トラックを削除」（上限なし） |
| スクロール / ズーム | ホイール・Shift+ホイール・中ボタンドラッグ / Ctrl+ホイール |

### ミキサー（F9。チャンネルラックのトラック番号 →「ミキサーで表示」でも）

| 操作 | 入力 |
|---|---|
| 音量 | フェーダーを上下ドラッグ（Ctrl で細かく）、ホイール、ダブルクリックで 0dB |
| パン | ノブ |
| ミュート / ソロ | 右上の LED をクリック / 右クリック |
| 名前・色・チャンネルの割り当て | 名前をダブルクリック / 右クリックメニュー |
| エフェクト | トラックを選ぶと右に表示。「+ エフェクトを追加」、☑ で有効/無効、▲▼ で順番、× で外す |
| エフェクトのコピー / 貼り付け | エフェクトの ⧉（1 つ）か下の「すべてコピー」→ 別のトラックで「貼り付け」（設定ごと・並び順のまま）。ミキサーのトラックの右クリックメニューからも |
| チャンネルの送り先 | チャンネルラックのトラック番号をクリックして一覧から選ぶ（M = マスター）。近道: ホイール・上下ドラッグ、Ctrl+L で空いているトラックへ |

エフェクトの種類: フィルター / EQ / ディレイ / リバーブ / コンプレッサー（サイドチェイン）/ ディストーション / リミッター /
**コーラス**（広がり）/ **フランジャー**（ジェット音）/ **フェイザー**（4・8・12 段）/ **ビットクラッシャー**（ビット数とサンプルレート）/
**トランスゲート**（曲の拍に合わせて刻む。1/4〜1/32・3 連・付点、長さ・なめらかさ・深さ）。

### オートメーション（F11。再生中に値を動かす）

| 操作 | 入力 |
|---|---|
| 作る | エフェクト・シンセのつまみを右クリック、ミキサーのトラック（音量・パン）やチャンネル名（音量・ピッチ）の右クリックメニュー →「オートメーションを作る」 |
| 曲線を描く | 「オートメーション」タブで、空きを左クリックで点を追加（そのままドラッグ）、点をドラッグ（Ctrl で細かく）、右クリックで削除 |
| 長さ・スナップ | タブの上の「長さ」「スナップ」 |
| プレイリストに置く | 左の一覧でオートメーションを選んでから空きをクリック。クリップをクリックすると編集を開く |

- SONG モードで再生したときだけかかる（停止すると元の値に戻る）。書き出しにもかかる。
- 同じ対象のクリップが離れて置いてあるときは、間は前のクリップの最後の値を保つ。
- プレイリストでクリップをオートメーションの長さより長く伸ばすと、**曲線を繰り返す**（1 拍の山を描いて伸ばせばワブルになる）。

### サンプルの編集・声ネタのチョップ（F12。チャンネルの右クリック →「サンプルを編集」でも）

WAV のチャンネルを、元のファイルを変えずに（非破壊で）加工する。どの操作も Ctrl+Z で戻せ、プロジェクトに保存される。

| 操作 | 入力 |
|---|---|
| 切り取り | 波形の上の ▼（緑: 始まり / 赤: 終わり）をドラッグ |
| 逆再生 | 全体:「逆再生」にチェック / 一部: チョップした断片を右クリック →「断片を逆再生」 |
| ピッチ・音量・フェード | つまみ（ピッチは ±24 半音の早回し・遅回し） |
| 鳴らし方 | 「最後まで鳴らす」オン: ノートの長さに関係なく最後まで / オフ: ノートを離したら止める |
| チョップ | 「言葉の頭で切る」（音の立ち上がりを自動で。粗く・ふつう・細かく）、「等分」、「拍で」（曲のテンポ）。ダブルクリックで切れ目を足す、ドラッグで動かす、右クリックで消す |
| 鍵盤 | 断片 1 が C4、断片 2 が C#4 … （ピアノロールの鍵盤に「断片1」…と出る） |
| ピアノロールに並べる | 断片を元のタイミングどおりにノートとして並べる → 並べ替えて新しいフレーズに |
| 試聴 | 波形をクリック（チョップしていればその断片） |

### オーケストラ（生楽器のマルチサンプル）

ブラウザの「オーケストラ（VSCO 2）」に、弦・金管・木管・鍵盤・打楽器の 67 種類（楽器 × 奏法）が並ぶ。
クリックで試聴、チャンネルラックへドラッグでチャンネルになる（名前は「トランペット: ロングトーン」のような日本語）。

- 音域ごと・強さ（ベロシティ）ごとに別の録音を鳴らし、同じ音の連打では録音を切り替える（ラウンドロビン）ので、
  1 つの録音の高さをずらすより自然に鳴る。ピアノロールのベロシティで、弱く・強く吹いた録音が切り替わる。
- 中身は SFZ 形式（`.sfz`）。ほかの SFZ 音源も、フォルダをブラウザに追加すれば同じように使える（対応する opcode は `SfzInstrument` の説明）。
- 音源は大きいので git に入れていない。別の PC では `tools/fetch_vsco2.sh` で取得する。

ブラウザの「ギター・ベース（FreePats）」には、エレキギター（クリーン。強さ 2 段階・同じ音でも 4 種類の録音からランダム）と、
エレキベース（指弾き・ピック）が並ぶ。使い方はオーケストラと同じ。`tools/fetch_freepats.sh` で取得する（7z 形式なので 7-Zip が必要）。

### 音源の追加（ツール → 音源の追加）

オーケストラ・ギター・ベースの音源を、アプリの中でダウンロードして入れる（Python や 7-Zip は不要。Godot の HTTPRequest と ZIPReader だけ）。
エクスポートした exe ではこれで入れる。ブラウザに「＋ 音源を追加...」が出ているときは、それを押しても開く。

- 置き場所はユーザーのデータフォルダ（`user://sound_packs/<id>`、Windows では `%APPDATA%\Godot\app_userdata\SDFX Music Maker\sound_packs`）。
  入れた音源は画面の「消す」で消せる。
- 曲には `res://samples/<id>/...` のパスを保存し、読むときに実際の場所へ読み替える（`SoundPacks.resolve()`）。
  開発用に `samples/` に置いた音源（`tools/fetch_*.sh`）とダウンロードした音源のどちらでも、同じ曲が開ける。
- ギター・ベースは FreePats の GitHub リポジトリから FLAC のまま落とす（約 130MB。音質は WAV と同じ）。
  サンプルは WAV のほか FLAC も読める（ブラウザ・ファイルの選択・ドラッグ）。
- 入れていない音源を使う曲を開くと、ステータスに入れ方を出す。

### 鍵盤での演奏と録音（上のバーの ● と「入力 ▼」）

- MIDI キーボードはつなぐだけで、選択中のチャンネルが鳴る（起動後につないだら「入力 ▼」→「MIDI キーボードを再検出」）。
- 「入力 ▼」→「PC のキーボードで演奏する」をオンにすると、下の段 `Z S X D C V …` と上の段 `Q 2 W 3 E R …` が鍵盤になる。
  オクターブも同じメニューで変える。オンの間は文字キーが鍵盤として優先される（Ctrl 付きのショートカットはそのまま）。
- **● 録音**をオンにして **PAT で再生**すると、弾いた音が今のパターン（選択中のチャンネル）に書き込まれる。
  既定で 16 分音符に合わせる（「入力 ▼」で切り替え）。停止すると 1 回の「元に戻す」にまとまる。SONG の再生中は書き込まない。
- 録音で再生を始めると、**1 小節カウント**してから始まる（位置の表示が「カウント 4…1」になる。「入力 ▼」で切り替え）。
  カウント中に弾いた音はパターンの先頭に入る。
- **♩**（▶ の右）でメトロノーム。再生中に拍ごとにクリックが鳴る（小節の頭は高い音）。書き出しには入らない。
- 「入力 ▼」の「MIDI キーボードの強さ」で、鍵盤の強さの感じ方を選べる（そのまま / 強め / とても強め / いつも最大）。最後に弾いた強さ（0〜127）もそこに出る。
  ピアノロールの鍵盤のクリックは最大の強さで鳴るので、MIDI キーボードで同じ大きさにしたいときは「強め」か「いつも最大」。
- 弾いている音はピアノロールの鍵盤が光る。

### MIDI ファイルの読み込み（Ctrl+I、または .mid をウィンドウにドロップ）

- パート（MIDI のトラック × チャンネル）ごとに新しいシンセのチャンネルを作る（音の高さと和音の多さからプリセットを選ぶ）か、
  選択中のチャンネルにまとめる。
- 曲を 4〜64 小節ごとのパターンに分け、**中身が同じ区間は同じパターンを使い回す**。プレイリストの空いているトラックに並べる。
- テンポを MIDI に合わせるかを選べる。読み込み全体が 1 回の「元に戻す」。

### AI から操作する（MCP。ツール → MCP サーバー）

1. アプリの「ツール」→「MCP サーバー（Claude などの AI から操作）」をオンにする（次回からも自動で起動）。
2. 「ツール」→「Claude Code への登録コマンドをコピー」で出るコマンドを、ターミナルで 1 回だけ実行する:
   `claude mcp add --transport http --scope user sdfx-music-maker http://127.0.0.1:47820/mcp`（どのフォルダからでも使える）
3. Claude Code から「Wobble Bass で 2 小節のベースを作って」などと頼むと、アプリの画面で曲が組み上がっていく。

- 127.0.0.1（この PC）からだけ接続できる。ブラウザから他のサイト経由で呼ばれないよう、Origin も確かめる。
- AI の操作も普通の編集と同じく **Ctrl+Z で戻せる**（ステータスバーに AI が呼んだ操作が出る）。
- ツール: 曲の取得・部品の一覧、テンポ、チャンネル（シンセ / サンプル）、シンセの音色、パターン、ノート（音名・16 分単位でも書ける）、
  プレイリストのクリップとトラック、ミキサー・エフェクト、オートメーション（実際の単位で指定・あとから曲線や周期を変更・繰り返し）、再生・停止、Undo / Redo、
  保存、OGG / WAV への書き出し、MIDI の読み込み。

### 音声ファイルに書き出し（Ctrl+E）

曲全体（プレイリストの最後のクリップまで＋残響）を描画して、1 つの音声ファイルに保存する。
- 形式: **OGG Vorbis**（音質: 標準 約 160kbps / 高音質 約 192kbps / 最高 約 320kbps）か **WAV 16bit**（無圧縮）。拡張子で決まる。
- 保存先のフォルダと音質は PC ごとに覚える（初回は「ミュージック」フォルダ）。
- ミキサーのミュート・ソロ・エフェクトはそのまま反映される（再生と同じエンジンで描画する）。

### シンセ（F10。シンセのチャンネルを選ぶと編集できる）

| 操作 | 入力 |
|---|---|
| 音色を作る | 見出し（オシレーター・フィルター・EG・LFO など）ごとのつまみ。つまみはドラッグ・ホイール・ダブルクリックで既定値 |
| プリセット | 「プリセット ▼」（Supersaw Lead / Wobble Bass / Reese Bass / Pluck / Pad / Sub Bass / Chip Square / Future Bass Chord / Growl Bass / Hoover / Brass Stab / Arp Pluck / Noise Riser） |
| 試聴 | C2〜C5・和音のボタン |
| ワブルベース | LFO の「→ 周波数」を上げ、「速さ」で 1/8 や 1/16 を選ぶ（「拍に合わせる」なら曲の拍とそろう） |

### ピアノロール（F7。チャンネル名の右クリック →「ピアノロールで開く」でも）

| 操作 | 入力 |
|---|---|
| ツール | 上の「✏ 描く」(P) / 「⬚ 選択」(B)。選択ツールでは空きのドラッグが範囲選択になり、ノートを置かない |
| ノートを置く / 移動 | （描く）空きを左クリック（そのままドラッグで移動）/ ノートを左ドラッグ（選択中はまとめて動く） |
| 長さを変える | ノートの右端をドラッグ（次に置くノートもその長さになる） |
| 削除 | 右クリック・右ドラッグ、選択して Delete |
| 複製 | Shift+ドラッグ |
| 範囲選択 / 選択の追加 / 全選択 / 解除 | （選択）空きをドラッグ・Shift で追加、（描く）空きを長押し（0.4 秒。輪が一周すると範囲選択）、（どちらでも）Ctrl+ドラッグ / Ctrl+クリック / Ctrl+A / Esc |
| 切り取り / コピー / 貼り付け / 複製 | 上のボタン、または Ctrl+X / C / V / D。貼り付けはボタンなら続きの位置、Ctrl+V ならマウスの位置。別のパターン・チャンネルにも貼れる |
| 左右にずらす | ←→（スナップ単位、Shift で 1 小節） |
| パターンの長さで音を止める | チャンネルラックの「長さで音を止める」（既定オン）。PAT の繰り返しの切れ目で鳴っている音を止め、はみ出したノートを終わりで切る（SONG のクリップの繰り返しでも切る） |
| ノートごとの逆再生 | ノートを選んで「↺ 逆再生」（R）。サンプル・チョップの断片を、同じ断片でもノートごとに順再生／逆再生（紫の斜線と ↺）。もともと逆再生の断片は順方向に戻る |
| 移調 | ↑↓（Shift で 1 オクターブ） |
| ベロシティ | 下の欄をドラッグ、またはノート上で Alt+ホイール |
| スクロール / ズーム | ホイール・Shift+ホイール・中ボタンドラッグ / Ctrl+ホイール |
| 試聴 | 左の鍵盤をクリック（●は原音の鍵盤） |
| 和音の試聴 | Alt+クリック（その位置で鳴っているノートをまとめて鳴らす）。Alt+ドラッグで和音が変わるたびに鳴らし直す |

## プロジェクトファイル（.sfxproj）

JSON。`format: "sfxproj"` と `version` を持ち、新しい version のファイルは読み込みを拒否する。
音源のパスは `res://`（同梱）、`./`（プロジェクトと同じフォルダ以下）、絶対パスのいずれか。

## 音声エンジンの使い方（GDScript）

```gdscript
var engine := SfxEngineStream.new()
engine.load_sample(0, "res://samples/kit_basic/kick.wav", 60, true)  # id, path, 原音の鍵盤, one_shot
engine.set_tempo(120.0)
engine.set_ppq(96)
engine.set_sequence([{"tick": 0, "sample": 0}, {"tick": 96, "sample": 0}])
engine.set_loop(0, 384, true)

var player := AudioStreamPlayer.new()
player.stream = engine
add_child(player)
player.play()              # ストリームは常時再生しておく
engine.transport_play()    # 再生・停止はエンジン側のトランスポートで行う
```

イベントの Dictionary: `tick`, `length`（tick）, `sample`, `key`（MIDI 番号）, `velocity`, `pan`, `channel`,
`track`（送り先のミキサートラック。0 = マスター）。

```gdscript
# ミキサー（トラック 0 = マスター、1..32 = インサート）
engine.set_track_params(1, 0.8, -0.2, false)            # 音量（線形）, パン, ミュート
engine.set_track_effects(1, [{"id": 10, "type": "reverb", "enabled": true, "params": {"wet": 0.3}}])
engine.set_effect_param(10, "size", 0.8)                 # 再生中に変えてよい
var peak: Vector2 = engine.get_track_peak(1)             # 前回からのピーク（読むとリセット）
engine.get_effect_catalog()                              # 種類とパラメータの定義
```

`set_track_effects` は同じ id・同じ種類のエフェクトを作り直さないので、パラメータを変えても残響などが途切れない。

```gdscript
# シンセ（id はサンプルと同じ空間。load_sample で同じ id を使うとサンプラーに置き換わる）
engine.set_synth(7, {"osc1_wave": 0, "osc1_unison": 7, "cutoff": 3000.0})   # 無ければ作る
engine.set_synth_param(7, "cutoff", 800.0)                                  # 再生中に変えてよい
engine.get_synth_catalog()                                                  # パラメータの定義（group で見出し）
```

## ライセンス

このプロジェクトのコードは [MIT License](LICENSE)。同梱・取得する外部のものは、それぞれのライセンスに従う（下の表）。

## 外部アセット

| アセット | 出典 | ライセンス |
|---|---|---|
| `samples/kit_basic/*` | `tools/gen_kit_basic.py` で合成（自作） | CC0 |
| `samples/analog_kit/*` | `tools/make_analog_kit.py` で合成（自作。808 / 909 タイプの音を一から合成し、実機の録音は使っていない） | CC0 |
| `samples/vcsl/*` | [VCSL](https://github.com/sgossner/VCSL)（一覧は `samples/vcsl/README.md`） | CC0 |
| `samples/vsco2/*`（`tools/fetch_vsco2.sh` で取得。リポジトリには含まない） | [VSCO 2 Community Edition](https://github.com/sgossner/VSCO-2-CE) | CC0 |
| `samples/freepats/*`（`tools/fetch_freepats.sh` で取得。リポジトリには含まない） | [FreePats](https://freepats.zenvoid.org/ElectricGuitar/)（Electric Guitar FSBS Clean #1、Bass Guitar YR） | CC0 |
| `gdextension/godot-cpp` | [godot-cpp](https://github.com/godotengine/godot-cpp)（submodule） | MIT |
| `gdextension/thirdparty/dr_libs/dr_flac.h` | [dr_libs](https://github.com/mackron/dr_libs)（dr_flac、FLAC の読み込み） | パブリックドメイン / MIT-0 |
| `gdextension/thirdparty/ogg` | [libogg](https://github.com/xiph/ogg) v1.3.5（submodule） | BSD 3-Clause（配布時は `COPYING` を同梱） |
| `gdextension/thirdparty/vorbis` | [libvorbis](https://github.com/xiph/vorbis) v1.3.7（submodule） | BSD 3-Clause（配布時は `COPYING` を同梱） |
