# CLAUDE.md

> **返答は必ず日本語で書く**（ユーザーへの説明・質問・報告のすべて。コミットメッセージも日本語）。
> 長い作業の後やツールの結果が英語のときに英語に戻りやすいので、毎回の返答の前に確かめること。

SDFX Music Maker — デスクトップの汎用 DAW（Godot 4.8 ＋ C++ GDExtension）。SoundFreaX（SDFX2、`../sdfx2/sdfx-2-client`）の
楽曲づくりがきっかけだが、特定のゲームに特化させない方針（2026-11-30 にユーザー判断で SDFX 曲フォルダ・KSH の書き出しを外した）。
書き出しは一般的な OGG / WAV。2026-12-24 にユーザーの希望で、譜面づくり用の KSH（OGG ＋ 空の小節とテンポの切り替えだけの .ksh）を形式の 1 つとして戻した。

| ファイル | 内容 |
|---|---|
| `README.md` | セットアップ・構成・エンジン API の概要 |
| **`CLAUDE.md`（この文書）** | 毎回必要な環境・検証手順・落とし穴 |
| `docs/plan.md` | 実装計画（フェーズ分け）と進捗 |
| `docs/design_notes.md` | 保留中の判断・設計メモ |

## 環境

- Windows と macOS の両方で開発する。`tools/build_engine.sh` は OS を見てジェネレータを切り替える
- Godot: Windows は `%USERPROFILE%\tools\Godot_v4.8-stable_win64\`、macOS は `/Applications/Godot*.app`
  （`tools/run_tests.sh` は環境変数 `GODOT`、無ければ PATH の `godot`、その次にこれらを使う）
- C++: Windows は MSVC（VS 2022 / Build Tools 2026）、macOS は Apple Clang ＋ Ninja。どちらも CMake。
  **SCons は入れていない**（godot-cpp は CMake でビルド）
- macOS のライブラリは arm64 + x86_64 のユニバーサル（`CMAKE_OSX_ARCHITECTURES`）。`.gdextension` の `macos.*` がこれを指す
- CMake 4 以降は libogg の古い `cmake_minimum_required` を拒否するので、CMakeLists.txt で `CMAKE_POLICY_VERSION_MINIMUM` を一時的に設定している
- godot-cpp: submodule。版ごとのブランチが無いため master を固定し、`GODOTCPP_API_VERSION=4.7` で同梱 API を使う。
  2026-12-12 に Godot 4.8 へ移ったが、拡張は 4.7 の API のままビルドしている（4.7 以降ならそのまま読み込める。4.8 の全テストで確認済み）。
  4.8 の新しい API が必要になったら 4.8 に上げる（同梱の extension_api-4-8.json がある。`compatibility_minimum` も 4.8 に）
- libogg / libvorbis: submodule（`gdextension/thirdparty/`、リリースタグに固定）。libvorbis は CMake を使わずソースを直接ビルド
- 開発用 DLL（`build_engine.sh` の debug）は RelWithDebInfo で最適化している（Debug だとシンセの再生・書き出しが重い）
- Android（2027-01-01 に試作を始めた。スマホ用の画面は同じリポジトリに別のシーンとして作る方針）:
  `tools/build_engine.sh android [debug|release]` で NDK（SDK の `ndk/` のいちばん新しい版）と SDK 付属の ninja を使い、実機の arm64 とエミュレーターの x86_64 を作る。
  **Android の .so は名前が `lib` で始まらないと書き出しに入らない**（`libsfx_engine.android.<target>.<arch>.so`。CMakeLists.txt で PREFIX を変えている）。
  書き出しのプリセットは「Android」（`dist/android/`）。Android の書き出しには `textures/vram_compression/import_etc2_astc` が要る。
  Godot の Android は MIDI 入力に対応していない（`LiveInput.rescan_midi` がエラーを出すだけで動く）。
  エミュレーターは `%LOCALAPPDATA%\Android\Sdk\emulator\emulator -avd <名前> -gpu swiftshader_indirect`、入れるのは `adb install -r`。CPU の重さと音の遅れは実機でしか測れない。
  **GPU の描画（既定の host）だと、起動し直したときに画面が灰色のまま映らないことがあった**（タップと音は効く）。ソフトウェア描画（swiftshader_indirect）なら映る。
  スマホ用の画面（`app/scenes/mobile/`・`app/ui_mobile/`）は `run/main_scene.mobile` で開く。曲は `MobileFiles.songs_dir`（user://songs/）に名前で保存し、裏に回るときに自動保存する（テストでは tests/out に向ける）。メニューなどは PopupMenu ではなく指で押しやすい `MobileSheet` を重ねる。
  **Android は端末のルート証明書を使う**ので、古い端末では新しい認証局（GM 音源の配布元の SSL.com 2022 など）の https に失敗する（`TLS handshake error: -9984`）。
  `network/tls/certificate_bundle_override.android` で同梱の Mozilla の一覧（`app/certs/cacert.pem`、curl の配布、MPL 2.0）を使う。リリースの前に https://curl.se/ca/cacert.pem で差し替えると安心。
  **Android の既定のフォントは英字用**で、英数字の隣の全角記号（（）＋ など）が □ になる。スマホ用の画面は端末の Noto Sans CJK を既定のフォントにしている（`_system_cjk_font`）。
  **PC のテストでは通るのに、書き出したアプリでは型の推論（`:=`）がエラーになることがあった**（Variant と比べた bool など）。Android に入れたら logcat の `SCRIPT ERROR` を確かめる。
  スマホ版の「音源の追加」は GM 音源だけ（`MOBILE_PACKS`。SFZ の楽器はまだスマホ版で選べない）。
  書き出しは `MobileFiles.exports_dir`（user://exports/）。渡すのは `OS.shell_open`（Android は FileProvider の「表示」で開くアプリを選ぶ）。「送信」の共有メニューは Godot の標準に無く、出すには Android のプラグインが要る。Android の文字に無い記号（全角の「＋」など）は □ になるので、半角や一般的な記号を使う

## ビルドと検証

```bash
GODOT=$HOME/tools/Godot_v4.8-stable_win64/Godot_v4.8-stable_win64_console.exe

tools/build_engine.sh            # C++ を変えたら必ず
tools/run_tests.sh               # tests/test_*.gd を全部（引数で絞り込み: tools/run_tests.sh project）
"$GODOT" --path . -s res://tests/helpers/capture_scene.gd -- res://app/scenes/main/main.tscn res://tests/out/x.png  # 見た目
```

| テスト | 内容 |
|---|---|
| `test_engine_offline` | 発音位置・ループ・音程・ゲート・テンポ |
| `test_engine_realtime` | AudioServer → AudioEffectRecord 経由の録音 |
| `test_project` | モデルの往復・相対パス・シーケンス展開・Undo/Redo・保存と読み込み |
| `test_edit_ops` | チャンネル・パターン・ベロシティ・ソロの編集操作と Undo |
| `test_piano_roll` | ピアノロールの配置・移動・長さ・削除・複製・範囲選択・選択ツール・切り取り/コピー/貼り付け・移調・ベロシティ・ズーム・チャンネルの一覧での切り替え |
| `test_playlist` | プレイリストの配置・移動・長さ・複製・削除・範囲選択・パターンの並べ替えと色・開始位置・ループ範囲・トラックのミュート・名前・並べ替え・追加／挿入／削除・クリップの分割と結合（前後で鳴る音が変わらないこと）・SONG 再生 |
| `test_mixer_engine` | エンジン単体のミキサー（振り分け・音量・パン・メーター）と各エフェクト（コーラス・フランジャー・フェイザー・ビットクラッシャー・トランスゲート・ボコーダーを含む）・サイドチェイン |
| `test_mixer` | ミキサー画面の操作・エフェクトのコピーと貼り付け・Undo・再生中のメーター・保存と読み込み |
| `test_synth_engine` | エンジン単体のシンセ（音程・リリース・フィルター・ユニゾン・オシレーター 3・パン・位相・AM・LFO 同期・モノとグライド・全プリセットが鳴って発散しないこと） |
| `test_synth` | シンセのプリセットをメニューで選んでいる間の試聴・チャンネルの追加・つまみと Undo・プリセット・再生・保存 |
| `test_export` | 曲の描画・OGG/WAV・KSH（譜面の土台の中身・既にある譜面は上書きしない）・ファイル名・ソロ・書き出し画面（書き出し先は tests/out） |
| `test_automation_engine` | エンジン単体のオートメーション（音量・パン・エフェクト・シンセ・チャンネルの音量とピッチ） |
| `test_automation` | オートメーションの作成・曲線の編集と Undo・プレイリスト・再生・つまみの色と再生中の表示・保存・書き出し |
| `test_live_input` | 鍵盤の演奏（PC キーボード・MIDI）・録音と Undo・カウントイン・メトロノーム・トランスポートの ● と入力メニュー |
| `test_midi_import` | MIDI の解析（フォーマット 0/1・ランニングステータス）・パターンへの分割と使い回し・取り込みと Undo・ダイアログ、書き出し（`MidiWriter`: トラック・テンポ・拍子・GM の楽器番号と 10 ch・繰り返し・ミュート・読み直し・メニュー） |
| `test_mcp` | MCP の JSON-RPC（initialize・tools/list・通知・エラー）と全ツールでの曲づくり・保存・書き出し、HTTP（Origin・GET・壊れた JSON） |
| `test_sfz` | SFZ の解析（見出しの上書き・同じ行の opcode・音名・キースイッチ）、同梱オーケストラとギター・ベースの一覧・表示名・ブラウザ・チャンネル・書き出し・保存（音源が無ければ一部を飛ばす） |
| `test_sample_edit` | サンプルの編集: エンジンの切り取り・逆再生・音量・ピッチ・チョップ・波形・立ち上がり・ノートごとの逆再生・音程補正（ケロケロ）・長さを保つピッチ・長さの伸び縮み・曲のテンポに合わせる（`TempoFit`）、画面の操作・Undo・ピアノロールへ並べる・保存・差し替えでリセット |
| `test_voice_edit` | 歌を 1 音ずつ直す: 音の分かれ方・1 音だけの音程／長さ／タイミング、位置の計算（`VoiceNotes`）、「歌」のタブの操作・拍合わせ・分ける／つなぐ・Undo・保存 |
| `test_vocoder` | ボコーダーの一式（`VocoderSetup` / `ProjectMgr.add_vocoder`）: トラック分け・仮の和音・Undo・保存・書き出しの音、ミキサーの案内 |
| `test_arp` | アルペジエーター: エンジンの刻み（並び方・速さ・長さ・オクターブ・曲の拍・止まっているときの鍵盤）、チャンネルの設定・保存・書き出し、ピアノロールの設定の行と Undo |
| `test_layer` | チャンネルを重ねる: 曲の展開（ミュート・ソロ・1 段だけ・音量のオートメーション）・保存・鍵盤の演奏・ピアノロールの「⧉ 重ねる」と Undo・書き出しの音 |
| `test_tempo` | 曲の途中のテンポの切り替え: エンジンの発音位置・またぐノートの長さ・ループ・途中から再生、`TempoMap` の計算、置く／変える／消す・ドラッグと Undo・保存、書き出しの長さ、MIDI のテンポ、プレイリストのテンポの行、書き出しのテンポの切り替え表 |
| `test_recording` | マイクの録音: 曲との位置合わせ・無音の切り取り・音量・レートの補正、録音の画面・追加・配置・Undo（偽のマイク `tests/helpers/fake_mic.gd` を使い、本物のマイクは開かない） |
| `test_gm` | GM 音源（SoundFont）: エンジンの SF2 / SF3 の読み込みと鳴り方（音程・ループ・エンベロープ・パン・scaleTuning・プリセットの値の足し算・exclusiveClass・ドラムのワンショット）、1 つのファイルの音源の追加、チャンネルの追加・楽器の切り替え・Undo・保存、メニュー・チャンネル設定・MIDI の楽器で読み込む・書き出し（SoundFont はテストの中で `tests/helpers/sf2_builder.gd` で作る） |
| `test_sound_packs` | FLAC の読み込み・音源の置き場所の読み替え・zip からの展開（軽量版を除く）・失敗と取り消し・削除・「音源の追加」画面・ブラウザの案内・使っている音源が無い曲の案内（ダウンロードはしない） |
| `test_mobile` | スマホ用の画面（試作）: 組み立てと拡大・ステップのタップ／なぞり（飛ばしたマスも埋める）と Undo・テンポ・パターンの切り替えと追加・16 マスごとのページ・再生、画面の切り替え、ピアノロール（置く・伸ばす・消す・動かす・長さ・表示の移動・2 本指・長さの単位・チャンネル）、メニューとファイル（保存・開く・新規・自動保存。保存先は tests/out）、チャンネルの追加（シンセ・同梱サンプル。GM 音源は無い扱い）と名前・並べ替え・複製・削除、ピアノロールの試聴の帯（和音・なぞる）、ソング（置く・消す・動かす・長さ・再生位置・ミュート・トラックの追加・SONG 再生）、ピアノロールとソングの選択（タップ・囲む・まとめて動かす・複製・削除）、ピアノロールの鍵盤（横一列を光らせる・ドラッグで上下に動かす）、パターンのメニュー（長さ・名前・複製・削除）、音源の追加（入れる・消す・GM の楽器とドラムセット）、このアプリについて（ライセンス）、チャンネルとパターンの一覧から選ぶ、書き出し（OGG・WAV・MIDI・一覧・空のソング。書き出し先は tests/out）、スライダー（`MobileSlider`）とチャンネルの音量・パン・ミュート・ソロ・行のランプ、シンセの音作り（`MobileSynthEditor`: かんたん・タブ・種類のボタン・プリセット・鍵盤・Undo） |
| `test_ui_main` | メイン画面を組み立て、ステップのドラッグ・ノブ・ドロップ・ソロ・ベロシティ → Undo、起動時に前回のプロジェクトを開く |

- テストは `extends TestBase`（`tests/helpers/test_base.gd`）にして `_run()` だけを書く。`_check` / `_wait_until`、最後の `RESULT: PASS` / `FAIL` と終了は TestBase が行う
  （`_run` は 1 フレーム後に呼ばれるので autoload を使ってよい。`test_engine_realtime` だけは録音の都合で SceneTree のまま）。
- テストは最後に `RESULT: PASS` / `FAIL` を出す。出力物は `tests/out/`（git 管理外）。
  補助スクリプトは `tests/helpers/` に置く（`test_` 始まりにすると run_tests.sh が拾ってしまう）。
- `-s` のテストスクリプトは autoload より先にコンパイルされる。**autoload を参照する UI クラス
  （StepRow など）を型注釈に書くとコンパイルエラーで止まり、終了もしない**。型を付けずに扱う。
- autoload を使うテストは `_run` の先頭で `TestUtil.isolate_settings()` を呼ぶ。呼ばないと、保存・読み込みのテストが
  本物の user://settings.cfg（最近使ったプロジェクトなど）を書き換えてしまう。
- ヘッドレスはフレームが非常に速く回り、Dummy ドライバのミックスの進みも不規則。再生位置を確かめるときは
  フレーム数で待たず、条件が満たされるまで時間で待つ（test_playlist の `_wait_until`）。
- 終了時の `1 ObjectDB instance was leaked` はヘッドレス終了時の定型警告で無視してよい。
- Godot エディタでこのプロジェクトを開いていると、`--import` 時に DLL のコピー（`~sfx_engine...dll`）で
  エラーが出ることがある。エディタ側が掴んでいるだけで、テストの結果には影響しない。
- ヘッドレスでも Dummy ドライバがミックスするので、録音テストはヘッドレスで回る（44.1kHz）。
  ウィンドウ付きだと WASAPI の 48kHz になる。**サンプルレートは固定で考えないこと**。
- Godot エディタを開いたまま DLL を再ビルドすると、ファイルロックで失敗することがある。
  使用中の DLL は別名（`bin/old_in_use.tmp` など。bin は git 管理外）に変えられるので、動いているアプリを止めずに作り直せる（動いているほうは古いまま）。
- macOS には `timeout` が無いので、`run_tests.sh` は `gtimeout` か perl の alarm で代わりにする。

## リリース（GitHub Actions）

- `.github/workflows/release.yml`: `v*` のタグを push すると Windows 版と macOS 版（ユニバーサル）をビルドし、Releases に**下書き**で載せる
  （リリースノートを書いて Publish するのは手で行う）。Actions の「Run workflow」で手動実行すると、zip を Artifacts に置くだけ。
- タグと `config/version` が違うと止まる。先に版を上げてコミットしてからタグを付ける。
- zip は `tools/package_release.py windows|macos` で作る（手元でも同じ。中身の案内は `tools/release/readme_windows.txt`）。
- Godot の版は workflow の `GODOT_VERSION`。Godot を上げたらここも変える（テンプレートはキャッシュのキーに版が入っている）。
- 署名・公証はしていない（Windows は SmartScreen、macOS は「開発元を確認できない」が出る）。Linux 版は確かめる環境が無いので作っていない。

## アプリ側の約束ごと

- UI はモデル（`app/core/model`）を直接書き換えない。**必ず `ProjectMgr` の編集メソッドを通す**
  （Undo 登録と `project_changed` 通知をそこで行い、AudioEngine がそれを受けて音に反映する）。
- ドラッグのような連続操作は、その場に反映する `apply_notes_live()` / `preview_channel_values()` を使い、
  離したときに `edit_notes(..., p_already_applied=true)` / `update_channel(..., p_old)` で 1 つの Undo にまとめる。
- ポップアップメニューは `UiUtil.popup_at_mouse()` で出す（サブウィンドウ埋め込みの有無で座標系が変わるため）。
- 設定（PC ごと。ブラウザのフォルダなど）は `AppSettings`（user://settings.cfg）。プロジェクトに入れない。
- `UndoRedo.MERGE_ENDS` は「同じ名前の直前の操作」とまとめる。対象が違う操作がまとまらないよう、
  名前に対象（チャンネル名など）を含める。
- 色は `AppTheme` の定数を使う。
- アプリのバージョンは `project.godot` の `config/version` だけに書き、`AppInfo` で読む（exe を書き出すときに上げる）。
  曲ファイルの形式の番号（`SongProject.FORMAT_VERSION`）とは別。ライブラリを足したら `app/ui/about/licenses/` と `AboutDialog.LICENSES` にも足す。
- Ctrl 付きの操作は `ctrl_pressed` ではなく `is_command_or_control_pressed()` で判定する（macOS では Cmd）。
  ショートカットやテストで作るイベントは `command_or_control_autoremap = true` にする（`ctrl_pressed` を直接立てない）。
  macOS の Godot は Ctrl+クリックを右クリックに変えるので、Ctrl のままだとマウス操作が効かない。
- MIDI 入力: macOS の CoreMIDI ドライバは `OS.close_midi_inputs()` の後に開き直せない。`LiveInput.rescan_midi()` は macOS では最初の 1 回だけ開く。
- メニューバーは `prefer_global_menu = false`（macOS でもウィンドウ内に出す）。
- テストや書き出し確認の出力は tests/out に置く（ユーザーのフォルダや本物の SDFX2 のユーザー曲フォルダに書かない）。
- 音量・エフェクトは**エンジン内のミキサー**で処理する（書き出しと同じ音にするため）。Godot の AudioBus には何も挿さない。
  エフェクトのつまみはドラッグ中 `preview_effect_param()`、離したら `set_effect_param(..., p_old)`。
- シンセの音色（`ChannelData.synth`）や Undo に渡す辞書・配列は**その場で書き換えない**。複製して差し替える
  （Undo の履歴が同じ辞書を参照しているため。実際にプレビューで履歴が壊れかけた）。
- シンセのパラメータ定義は C++ の `synth_params()`（並びは `SynthParam` と同じ。オシレーター 1〜3 は同じ並びで `OSC_PARAMS` 個ずつ）、プリセットは `SynthCatalog.PRESETS`（既定値からの差分）。
- エフェクトの種類・パラメータの定義は C++ の `effect_catalog()` が正本。GDScript は `EffectCatalog` 経由で読む。
  エフェクトを足すときは `effects.cpp` のカタログと `create_effect()` に追加し、`test_mixer_engine` に検証を足す。
- クリップの分割・結合（`ClipTools` → `ProjectMgr.split_clips` / `join_clips`）は、クリップで鳴るノート（繰り返し・途中で切った分を反映）を新しいパターンに写す。
  クリップには「パターンの途中から鳴らす」位置が無いため。元のパターンは、どのクリップからも使われなくなったときだけ一覧から外す。
  ノートの長さはそのまま写すので、「長さで音を止める」がオンだと、境目をまたぐ長い音は分割した所で切れるようになる。
- アルペジエーターはチャンネルの設定（`ChannelData.arp_*` → エンジンの `set_arp`）。エンジンの `trigger()` の入口でノートを横取りし、
  押さえている音を覚えて刻む（`arp_*`。ピアノロールのノートも鍵盤の演奏も同じ所を通る）。再生中は曲の拍に、止まっているときは押さえた所からそろえる。
  設定は `main_arps` に持ち、楽器を読み直しても残る（`set_sample` などで外したときだけ消える）。音を読み直さずに変えられるので、AudioEngine は `_arps` で別に比べる。
- チャンネルを重ねる（`ChannelData.layers`、FL の Layer）はエンジンを使わず、**音を出す側で配る**: 曲の展開（`SequenceCompiler._channel_map`）・鍵盤（`LiveInput.note_on`）・試聴（`AudioEngine.preview_channel`）。
  重ねる先は `SongProject.layer_channels()` で求める（今あるもの・自分以外・ミュート以外・1 段だけ）。ノートは元のチャンネルにしか無いので、録音も元のチャンネルに入る。
- ボコーダーは**シンセのトラック**に挿し、声はサイドチェインと同じ `key_l/r`（エフェクト・音量・ミュートの前の音）で受け取る。
  だから声のトラックをミュートしても届く（チャンネルラックでミュートすると届かない）。声のトラックの EQ なども反映されない。
  エフェクトのパラメータは 8 個まで（`Effect::MAX_PARAMS`）。ボコーダーは使い切っている。
- オートメーションの今の値（つまみの表示用）は、GDScript でエンジンと同じ計算をする（`AutomationTarget.eval_points` / `AudioEngine.live_values`）。
  つまみは `Knob.automation_key` を付けるだけで、色と再生中の表示が付く。`Knob` は autoload を名前で参照しない（テストが `var k: Knob` と書いているため。`/root/AudioEngine` を探す）。
- **MCP のツール（`McpTools`）も `ProjectMgr` だけを使う**。UI クラスを呼ばない（ヘッドレスのテストと同じ経路で動くように）。
  ツールを足したら `test_mcp` に検証を足す。手動確認は `tests/helpers/mcp_serve.gd`（設定を汚さずに起動）＋ curl。
- オーケストラ音源（`samples/vsco2`、VSCO 2 CE）は**git 管理外**で `.gdignore` を置いている（3000 個の WAV を Godot に取り込ませない）。
  WAV は `FileAccess` で直接読むので動くが、**エクスポートしたアプリには入らない**（配布するときは別の扱いが必要）。
  マルチサンプルは `SfzInstrument` → エンジンの `load_multisample()`。同じ WAV は `load_wav_cached` で共有する。
  ギター・ベース（`samples/freepats`、FreePats、`tools/fetch_freepats.sh`）も同じ扱い（git 管理外・`.gdignore`・エクスポートに入らない）。
- 音源は「ツール → 音源の追加」（`SoundPacks` / `SoundPackInstaller` / `SoundPackDialog`）で `user://sound_packs/<id>` に入れ、Godot 起動と exe で共有する
  （2026-12-13 に統一。`samples/` にも置くとそちらが優先されて二重になるので、`tools/fetch_*.sh` は普段使わない）。
  **曲に保存するパスは常に `res://samples/<id>/...`**。読むときは `SoundPacks.resolve()` を通す（`SfzInstrument.parse_file`・`ChannelLoader` は済み）。
  テストでは `SoundPacks.user_root` / `dev_root` を tests/out に向ける（本物の user://sound_packs を触らない）。本当のダウンロードの確認は `tests/helpers/download_pack.gd`。
- GM 音源（`GmCatalog`、MuseScore General の SF3）は、チャンネルの `sample_path` が SoundFont（`res://samples/musescore_general/MuseScore_General.sf3`）で、
  `sf_bank` / `sf_program` がプリセット（bank 128 はドラムセット）。エンジンの `load_soundfont()` が C++ の `SoundFont`（`sf2.cpp`）でプリセットの区画を作る。
  ファイルは再生と書き出しのエンジンで共有し、録音は使う区画の分だけ展開する（SF3 は同梱の libvorbis の vorbisfile で）。
  区画（`SampleZone`）のループ・エンベロープ・パン・scaleTuning・exclusiveClass は SFZ でも使える（今は SF2 だけが設定する）。
  音量は FluidSynth と同じく initialAttenuation を 0.4 倍して使う。ドラムセットはループしない区画をワンショットにする（ステップの短いノートで切れないように）。
  ステレオの録音は左右 2 つの区画（パン -1 と 1）として鳴らすので、声を 2 つ使う。
  サンプルの編集・ボコーダーの対象かどうかは `ChannelData.has_sample_file()` で見る（SFZ・GM 音源・シンセは対象外）。
- サンプルの読み込みは `decode_audio()`（先頭の `fLaC` で FLAC、それ以外は WAV）。FLAC は `thirdparty/dr_libs/dr_flac.h`（1 ファイルをそのまま置いている）。
  テスト用の FLAC は `tools/make_test_flac.py` で作る（`tests/fixtures/`）。
- チャンネルの音の読み込みは `ChannelLoader.load()` に一本化している（AudioEngine と SongRenderer の両方から）。
  サンプルの編集（`ChannelData` の sample_start / slices など）は非破壊で、エンジンの `load_sample_edit()` が加工した写しを作る。
  `slices` は配列なので、変えるときは `duplicate(true)` してから `update_channel` に渡す（Undo の履歴と共有しない）。
- 音程補正（ケロケロ、`tune_*` → エンジンの `autotune`）は、切り取りの**前**の元の音に掛ける（長さは変わらないので、切り取り・チョップの位置はそのまま使える）。
  「長さを保つ」ピッチと「長さ」（`keep_length` / `stretch` → エンジンの `warp`）も同じ所で掛ける。全体が同じ割合で伸びるので、切り取り・チョップの位置（0..1）はそのまま使える。
  声でなければ（`PitchTrack::voiced` が小さい）全体を WSOLA で伸び縮みさせる。きれいなメジャーの和音は声と見分けられない。
  鳴らしたときの長さは `ChannelData.length_factor()` で求める。
- 歌の 1 音ずつの直し（`ChannelData.voice_notes` → エンジンの `notes`、タブ「歌」= `app/ui/voice_editor/`）も同じ所で掛ける（1 音ずつ → ケロケロ → 全体のピッチの順）。
  全体の長さは変えず、音と音の間が伸び縮みする（曲とのずれが後ろに広がらない）。切り取り・チョップの位置は**直した後**の音に対する 0..1 なので、
  元の音の位置（波形・立ち上がり）とは `VoiceNotes.to_edited()` / `to_source()` で行き来する。位置の計算は `VoiceNotes` にまとめ、渡した配列は書き換えない。
  空の `voice_notes` は「直していない」。音の分かれ方は開くたびに `get_voice_notes()` で求め、最初に直したときに丸ごと保存する。
  解析は重いので `tune_cache`（パスと更新時刻）に覚えておき、つまみを動かしたときは並べ直しだけをやり直す。
- マイクは `RecordDialog` を開いている間だけ使う（`MicInput`。project.godot の `audio/driver/enable_input` が要る）。
  曲との位置合わせは `VoiceRecorder` がマイクの届いた量と `AudioEngine.heard_seconds()` を見比べて決める。ドライバが申告しない遅れは「声のずれ補正」で直す。
  片側（左右どちらか）にしか音を入れてこないマイクがある。`VoiceRecorder.finish()` で両側にそろえる（2026-12-15 より前の録音は右だけのことがある）。
  録音した WAV は丸ごと残し、頭出しは `sample_start` で行う（「編集をリセット」するとカウントインの分まで戻る）。
- 曲の途中のテンポの切り替え（ソフラン）は `SongProject.tempo_changes`（[{tick, bpm}]、tick > 0）。`bpm` は曲の最初のテンポ。
  **SONG の再生と書き出しだけに効く**（PAT は `bpm` だけで回す。`AudioEngine.tempo_map()` がモードで切り替える）。
  エンジンは `set_tempo_map` で受け取り、`render_chunk` の中で切り替えの位置ちょうどで区切って数え直す（ループの先頭に戻るときは先頭の位置のテンポ）。
  tick と秒の行き来は**必ず `TempoMap`**（`project.tempo_map()`）で行う。`bpm * ppq / 60` を直接書かない（再生位置・録音の位置合わせ・書き出しの長さで使っている）。
  サンプル・録音の伸び縮み（`TempoFit`・サンプル編集の拍）は曲の最初のテンポだけを見る（切り替えをまたぐ音声は伸び縮みしない）。
  書き出しの KSH（`KshWriter`、`AudioExporter.write` が OGG と一緒に書く）は空の小節とテンポの切り替え（1 小節 192 分割にそろえる）だけ。
  **既にある .ksh は上書きしない**（作り込んだ譜面を消さないため。OGG だけ書き直して警告を出す。ユーザーの指定）。
  書き出しの「テンポの切り替え表」は `TempoReport`（音声の隣の `<名前>_tempo.txt`。画面と MCP の export_audio の両方から）。
- `Object` の仮想メソッドと同じ名前（`_set` / `_get` など）を UI に付けない（シグネチャ違いでコンパイルエラーになる。実際に踏んだ）。
- 同梱サンプルを足すときは `tools/import_samples.py`（16bit 化・無音カット・正規化）を通し、
  音程楽器は `--detect-pitch` で原音を実測して samples.cfg に書く。**VCSL はファイル名の音名と
  実際の高さが 1〜2 オクターブずれているものが多い**（実測で確認済み）。
- **同梱サンプルの WAV の `.import` は `importer="keep"`**（変換せずそのまま書き出しに入れる）。エンジンは元の WAV を
  `FileAccess` で直接読むので、Godot の既定（wav に変換）のままだとエクスポートした exe で無音になる。
  新しく足した WAV も `.import` を keep に書き換えること。`samples.cfg` などは export_presets.cfg の include_filter で入れている。

## 音声エンジンの約束ごと

- `engine_core.*` / `effects.*` は Godot に依存させない（将来のオフライン書き出しや単体テストのため）。
- エフェクトのバッファはメインスレッドで生成時に確保する（`create_effect`）。`process()` 内で確保しない。
- MSVC は `/utf-8` でビルドする（エフェクト名などの日本語リテラルのため）。Clang は既定で UTF-8。
- デノーマルの切り捨ては x86 は MXCSR、arm64（Apple Silicon）は FPCR の FZ ビット（`EngineCore::render`）。
- オーディオスレッド（`EngineCore::render`）では**ロック待ち・メモリ確保・解放をしない**。
  共有データはポインタ差し替え＋`try_lock`、旧データは `retired_*` に預けてメインスレッドで解放する。
- 再生位置は**整数フレーム＋テンポ基準点（anchor）**で数える。tick を浮動小数で積算すると
  発音位置が ±1 フレーム揺れる（実際に起きた）。
- `render_offline()` は同じエンジン状態を進めるので、リアルタイム再生中のストリームには呼ばない。
- `AudioStream` には既に `get_bpm()` があるため、テンポは `set_tempo/get_tempo` という名前にしている。

## Godot 4.x / GDScript の引っかかりどころ

- **Packed 配列（PackedVector2Array など）も GDScript では参照渡し**。`var pts := a.points` を書き換えると元も変わる。
  Undo に渡す・取っておく値は `duplicate()` する（オートメーションの点で実際に履歴が壊れた）。

- `-s` で動かす SceneTree スクリプトでは、`_initialize()` の時点で root がツリーに入っていない。
  `AudioStreamPlayer.play()` などは `call_deferred` する。
- `AudioStreamPlayback._mix` の `rate_scale` は godot-cpp では `float`（`double` だと override にならない）。
- `gdextension/.gdignore` を消さないこと。消すと Godot が CMake のビルド成果物（.obj）をインポートしようとする。
