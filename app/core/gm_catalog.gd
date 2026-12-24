class_name GmCatalog
extends RefCounted
## GM 音源（General MIDI の標準の 128 種類とドラムセット）。音は SoundFont（MuseScore General の SF3）を「音源の追加」で入れて使う。
## チャンネルは sample_path に SoundFont のパス、sf_bank / sf_program にプリセットを持つ（bank 128 はドラムセット）。

const PACK_ID := "musescore_general"
const FILE_NAME := "MuseScore_General.sf3"
const PATH := SoundPacks.RES_ROOT + PACK_ID + "/" + FILE_NAME ## 曲に保存するパス（読むときは SoundPacks.resolve）
const DRUM_BANK := 128

const FAMILIES := [
	"ピアノ", "鍵盤打楽器", "オルガン", "ギター", "ベース", "弦楽器", "合奏・声", "金管楽器",
	"木管楽器（リード）", "笛", "シンセ・リード", "シンセ・パッド", "シンセ効果", "民族楽器", "打楽器", "効果音",
]

## GM の番号順（program 0..127）
const NAMES := [
	"アコースティック・ピアノ", "ブライト・ピアノ", "エレクトリック・グランド", "ホンキートンク・ピアノ", "エレピ 1", "エレピ 2", "ハープシコード", "クラビネット",
	"チェレスタ", "グロッケンシュピール", "オルゴール", "ビブラフォン", "マリンバ", "シロフォン", "チューブラーベル", "ダルシマー",
	"ドローバー・オルガン", "パーカッシブ・オルガン", "ロック・オルガン", "パイプオルガン", "リード・オルガン", "アコーディオン", "ハーモニカ", "バンドネオン",
	"ナイロン弦ギター", "スチール弦ギター", "ジャズ・ギター", "クリーン・ギター", "ミュート・ギター", "オーバードライブ・ギター", "ディストーション・ギター", "ギター・ハーモニクス",
	"ウッドベース", "エレキベース（指弾き）", "エレキベース（ピック）", "フレットレス・ベース", "スラップ・ベース 1", "スラップ・ベース 2", "シンセベース 1", "シンセベース 2",
	"バイオリン", "ビオラ", "チェロ", "コントラバス", "トレモロ・ストリングス", "ピチカート・ストリングス", "ハープ", "ティンパニ",
	"ストリングス", "ストリングス（ゆっくり）", "シンセ・ストリングス 1", "シンセ・ストリングス 2", "コーラス（アー）", "声（ウー）", "シンセ・ボイス", "オーケストラ・ヒット",
	"トランペット", "トロンボーン", "チューバ", "ミュート・トランペット", "ホルン", "ブラス・セクション", "シンセ・ブラス 1", "シンセ・ブラス 2",
	"ソプラノ・サックス", "アルト・サックス", "テナー・サックス", "バリトン・サックス", "オーボエ", "イングリッシュ・ホルン", "ファゴット", "クラリネット",
	"ピッコロ", "フルート", "リコーダー", "パンフルート", "ボトル（瓶を吹く音）", "尺八", "口笛", "オカリナ",
	"矩形波", "ノコギリ波", "カリオペ", "チフ", "チャラン", "ボイス・リード", "5 度重ね", "ベース＋リード",
	"ニューエイジ", "ウォーム", "ポリシンセ", "クワイア", "ボウ（弓）", "メタリック", "ハロー", "スイープ",
	"雨", "サウンドトラック", "クリスタル", "アトモスフィア", "ブライトネス", "ゴブリン", "エコー", "SF",
	"シタール", "バンジョー", "三味線", "琴", "カリンバ", "バグパイプ", "フィドル", "シャナイ",
	"ティンクル・ベル", "アゴゴ", "スチールドラム", "ウッドブロック", "太鼓", "メロディック・タム", "シンセ・ドラム", "リバース・シンバル",
	"ギターのフレット音", "息の音", "波の音", "鳥のさえずり", "電話のベル", "ヘリコプター", "拍手", "銃声",
]

## よく使うドラムセット（GM2 の番号）。SoundFont にあるものだけを出す。ここに無いもの（Standard 1 など）は SoundFont の名前で出す
const DRUM_KITS := {
	0: "スタンダード", 8: "ルーム", 16: "パワー", 24: "エレクトロニック", 25: "TR-808", 32: "ジャズ", 40: "ブラシ",
	48: "オーケストラ", 56: "マーチング・スネア", 58: "マーチング・シンバル", 59: "マーチング・バスドラム", 96: "マーチング・テナー",
}

## GM のドラムの鍵盤（35..81）。ピアノロールの鍵盤とノートに出す
const DRUM_NOTES := {
	35: "バスドラム 2", 36: "バスドラム", 37: "サイドスティック", 38: "スネア", 39: "クラップ", 40: "スネア 2",
	41: "フロアタム低", 42: "ハイハット閉", 43: "フロアタム高", 44: "ペダルハイハット", 45: "ロータム", 46: "ハイハット開",
	47: "ミッドタム低", 48: "ミッドタム高", 49: "クラッシュ 1", 50: "ハイタム", 51: "ライド 1", 52: "チャイナ",
	53: "ライドベル", 54: "タンバリン", 55: "スプラッシュ", 56: "カウベル", 57: "クラッシュ 2", 58: "ビブラスラップ",
	59: "ライド 2", 60: "ボンゴ高", 61: "ボンゴ低", 62: "コンガ高ミュート", 63: "コンガ高", 64: "コンガ低",
	65: "ティンバレス高", 66: "ティンバレス低", 67: "アゴゴ高", 68: "アゴゴ低", 69: "カバサ", 70: "マラカス",
	71: "ホイッスル短", 72: "ホイッスル長", 73: "ギロ短", 74: "ギロ長", 75: "クラベス", 76: "ウッドブロック高",
	77: "ウッドブロック低", 78: "クイーカ閉", 79: "クイーカ開", 80: "トライアングル閉", 81: "トライアングル開",
}


static func is_soundfont(p_path: String) -> bool:
	var ext := p_path.get_extension().to_lower()
	return ext == "sf2" or ext == "sf3"


static func is_available() -> bool:
	return SoundPacks.is_available(PACK_ID) and FileAccess.file_exists(SoundPacks.resolve(PATH))


static func family_of(p_program: int) -> int:
	return clampi(p_program, 0, 127) / 8


static func program_name(p_program: int) -> String:
	return NAMES[clampi(p_program, 0, 127)]


## チャンネル名などに使う名前
static func preset_name(p_bank: int, p_program: int) -> String:
	if p_bank == DRUM_BANK:
		return "ドラム: " + kit_name(p_program)
	return program_name(p_program)


static func kit_name(p_program: int) -> String:
	if DRUM_KITS.has(p_program):
		return DRUM_KITS[p_program]
	for p in presets():
		if p.bank == DRUM_BANK and p.program == p_program:
			return p.name
	return "ドラムセット %d" % p_program


## SoundFont のプリセット [{bank, program, name}]（入れていなければ空）
static func presets() -> Array:
	if not is_available():
		return []
	return SfxEngineStream.soundfont_presets(SoundPacks.resolve(PATH))


## 入っているドラムセット [[program, 名前]]（よく使うものが先）
static func drum_kits() -> Array:
	var main := []
	var other := []
	for p in presets():
		if p.bank != DRUM_BANK:
			continue
		if DRUM_KITS.has(p.program):
			main.append([p.program, DRUM_KITS[p.program]])
		else:
			other.append([p.program, p.name])
	return main + other


static func drum_note_name(p_key: int) -> String:
	return DRUM_NOTES.get(p_key, "")


## チャンネルに渡す値（ProjectMgr.add_channel / update_channel）
static func channel_values(p_bank: int, p_program: int) -> Dictionary:
	var v := ChannelData.EDIT_DEFAULTS.duplicate(true)
	v.merge({"type": ChannelData.TYPE_SAMPLER, "sample_path": PATH, "sf_bank": p_bank, "sf_program": p_program,
		"root_key": 60, "one_shot": p_bank == DRUM_BANK, "release": ChannelData.DEFAULT_RELEASE}, true)
	return v


## 試聴に向いた鍵盤（ドラムはスネア、低い楽器は低めに）
static func preview_key(p_bank: int, p_program: int) -> int:
	if p_bank == DRUM_BANK:
		return 38
	# ベース・チェロ・コントラバス・チューバ・バリトンサックス・ファゴット
	if family_of(p_program) == 4 or p_program in [42, 43, 58, 67, 70]:
		return 40
	return 60
