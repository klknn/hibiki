# Hibiki Built-in Devices Manual (Instruments & Effects)

Hibiki DAW に標準搭載されている **全 40 種類のビルトイン音源・エフェクト**（＋ DR-8 ドラムモジュール 9 種、MIDI FX 4 種）のリファレンスマニュアルです。  
すべてのスクリーンショットは `gui_d`（dlangui）のヘッドレス描画ツールで実機レンダリングされています。

```bash
# 全デバイスのスクリーンショットを再生成
bazel run -c opt //gui_d:device_snapshots -- docs/images/devices
```

---

## 共通操作（Plugin Wrapper ヘッダ）

すべての付属デバイスおよび VST3 プラグインは共通の `PluginWrapper` ヘッダを備えています：

- **プリセット切替 (`<` / プリセット名 / `>`)**: ファクトリプリセットの選択に加え、ドロップダウンから **`+ Save User Preset`**（`~/.hibiki/presets/<device>/*.json` に保存）、`★` ユーザープリセット読込、`Delete User Preset` が利用可能。
- **`A` / `B` 比較ボタン**: 左クリックでパラメータのスナップショット A / B を瞬時に切替。右クリックで現在スロットを反対側へコピー。
- **`SC` / `MIDI`**: サイドチェイン入力トラックおよび MIDI-to-FX ソースの指定（エフェクトのみ）。
- **`PARAMS` / バイパス LED**: カスタム UI と生パラメータ一覧の切替、および緑 LED によるバイパス ON/OFF。
- **ノブ操作**: 上下ドラッグで値変更、ダブルクリックでデフォルト値へリセット。

---

## 一覧インデックス

### Instruments（音源: 14 種）
| デバイス | URI | カテゴリ | 概要 |
|---|---|---|---|
| [Sylph](#sylph) | `builtin://sylph` | Flagship Synth | デュアルオシレータ＋シリアル 4 段 FX＋キックパンチ搭載シンセ |
| [Prism WT](#prism-wt) | `builtin://prism_wt` | Wavetable | デュアルウェーブテーブル＋ZDF デュアルフィルタ＋8 スロットモジュレーション |
| [Nebula](#nebula) | `builtin://nebula` | Granular | グラニュラーシンセ＆ライブキャプチャクラウド |
| [Resona](#resona) | `builtin://resona` | Physical | 16 モードモーダル共振／物理モデリング音源 |
| [Harmonia](#harmonia) | `builtin://harmonia` | Additive | 128 パーシャル加算合成＆スペクトラルフィルタ |
| [FilM](#film) | `builtin://film` | FM Synth | Sytrus 風 6 オペレータ FM / RM マトリクスシンセ |
| [Acid Bass](#acid-bass) | `builtin://acid_bass` | Bassline | Roland TB-303 風モノフォニック・アシッドベース |
| [3xOsc](#3xosc) | `builtin://3xosc` | Subtractive | 3 オシレータ軽量減算シンセ |
| [Electric Piano](#electric-piano) | `builtin://epiano` | Keys | Rhodes 風タイン＆バーク・エレクトリックピアノ |
| [Organ](#organ) | `builtin://organ` | Keys | 9 ドローバー式ハモンドオルガン |
| [Sampler](#sampler) | `builtin://sampler` | Sampler | ワンショット／マルチサンプル WAV 再生＆フィルタ |
| [Kizami](#kizami) | `builtin://kizami` | Slicer | 8 スライス自動検出ビートスライサー |
| [Drum Machine](#drum-machine) | `builtin://drum_machine` | Drums | MPC 風パッドサンプラー（WAV ロード＆トリガー） |
| [DR-8 Modules](#dr-8-analog-drum-modules) | `builtin://dr8_*` | Analog Drums | TR-808 風アナログドラム音源 9 モジュール（Kick〜Conga） |

### Audio Effects（エフェクト: 26 種）
| デバイス | URI | カテゴリ | 概要 |
|---|---|---|---|
| [EQ Eight](#eq-eight) | `builtin://eq` | EQ / Spectral | 8 バンドパラメトリック＋ダイナミック EQ＋ライブ FFT |
| [Spectra](#spectra) | `builtin://spectra` | EQ / Spectral | リアルタイムスペクトラムアナライザ |
| [Chroma](#chroma) | `builtin://chroma` | EQ / Spectral | クロマチックチューナー＆ピッチメータ |
| [Compressor](#compressor) | `builtin://compressor` | Dynamics | ニー・サイドチェイン・アップワード対応コンプレッサ |
| [Limiter](#limiter) | `builtin://limiter` | Dynamics | ルックアヘッド・ブリックウォールリミッタ |
| [HOTT](#hott) | `builtin://hott` | Dynamics | Xfer OTT 風 3 バンド・アップワード/ダウンワードコンプ |
| [Maxim](#maxim) | `builtin://maxim` | Dynamics | 3 バンド＋マスター・マスタリングマキシマイザ |
| [Gator](#gator) | `builtin://gator` | Dynamics | ヒステリシス＆ダッキング対応ノイズゲート |
| [Envelope Shaper](#envelope-shaper) | `builtin://envelope_shaper` | Dynamics | マルチポイントカーブ・エンベロープシェイパー |
| [Flare](#flare) | `builtin://flare` | Distortion | 3 ステージ／マルチバンド・サチュレーション＆ディストーション |
| [VeloFilter](#velofilter) | `builtin://velofilter` | Filter | 9 モード・エンベロープ/LFO モジュレーションフィルタ |
| [Bitcrusher](#bitcrusher) | `builtin://bitcrusher` | Distortion | ビット深度＆サンプルレートリダクション |
| [Delay](#delay) | `builtin://delay` | Time / Space | テンポ同期対応ステレオディレイ＆クロスフィードバック |
| [Kasset](#kasset) | `builtin://kasset` | Time / Space | アナログテープ＆BBD エコー（ワウ・フラッター・サチュレーション） |
| [Reverb](#reverb) | `builtin://reverb` | Time / Space | プリディレイ＆ダンピング付きアルゴリズミックリバーブ |
| [AetherVerb](#aetherverb) | `builtin://aetherverb` | Time / Space | FDN＋コンボリューション・ハイブリッドシマーリバーブ |
| [Convolver](#convolver) | `builtin://convolver` | Time / Space | FFT パーティション・インパルス応答コンボリューション |
| [ChronoCut](#chronocut) | `builtin://chronocut` | Time / Glitch | Gross Beat 風 1〜2 小節タイム＆ボリュームグリッチ |
| [DriftShift](#driftshift) | `builtin://driftshift` | Pitch / Time | リアルタイムピッチ＆フォルマントシフター |
| [Phaser](#phaser) | `builtin://phaser` | Modulation | マルチステージフェイザー／フランジャー／ディスパサー |
| [Chorus](#chorus) | `builtin://chorus` | Modulation | クアドラチャステレオ LFO コーラス |
| [Vocodey](#vocodey) | `builtin://vocodey` | Modulation | 16 バンド・フォルマントボコーダ |
| [Trim](#trim) | `builtin://trim` | Utility | ゲイン・パン・位相反転・モノラルチェック |
| [Stereo Width](#stereo-width) | `builtin://stereo_width` | Utility | M/S ステレオ幅調整＆リサジュー・ベクタースコープ |
| [Aux Send](#aux-send) | `builtin://aux` | Utility | トラック間プリ/ポストフェーダー Aux センド |
| [Kumi](#kumi) | `builtin://kumi` | Modular Rack | 8 マクロ・3 チェーン（並列／直列／3 バンド LR4）モジュラーラック |

---

## Instruments（音源）

### Sylph
- **URI**: `builtin://sylph`
- **概要**: デュアルオシレータ（Supersaw / Harmonic / Tri / Sub）、デュアル独立フィルタ、4 本の ADSR フェーダー、キックパンチ用ピッチエンベロープ、シリアル 4 段マスター FX（Distortion → Chorus → Delay → Reverb）を備えたフラッグシップ・ポリシンセ。6 種のファクトリパッチを内蔵。
- **主な操作**: Osc A/B 波形・ユニゾン・デチューン、Filter A/B カットオフ/レゾナンス/ドライブ、中央 FX チェーンの ON/OFF 切替と編集、Sub/Kick Punch/LFO。

![Sylph](images/devices/sylph.png)

### Prism WT
- **URI**: `builtin://prism_wt`
- **概要**: 6 バンク（Basic / Analog / Digital / Vocal / FM / Custom）対応のデュアルウェーブテーブルシンセ。波形ワープ（Sync / Fold / Bend / PWM / FM）、デュアル ZDF フィルタ（Serial / Parallel / Split）、3 エンベロープ、8 スロットモジュレーションマトリクスを搭載。
- **主な操作**: 各 Osc のバンク選択・Morph・Warp・W.Amt、Filter A/B ルーティング切替、Env 1〜3 タブ編集、ユニゾンボイス＆スプレッド。

![Prism WT](images/devices/prism_wt.png)

### Nebula
- **URI**: `builtin://nebula`
- **概要**: サンプルまたはリアルタイム入力（Live Capture）からグレイン雲を生成するグラニュラーシンセ。Classic / Loop / Cloud モードと 4 種の窓関数（Hann / Tukey / Tri / Perc）を切替可能。
- **主な操作**: Position / Spray / Grain Size / Density / Pitch / Pitch Rand / Pan Spread / Filter Cutoff & Reso。

![Nebula](images/devices/nebula.png)

### Resona
- **URI**: `builtin://resona`
- **概要**: 16 モードのモーダル共振器と物理弦モデルを切り替えられる物理モデリングシンセ。Mallet / Pick / Noise / Bow の励起方式と、Harm / Marimba / Bell / Plate の材質プリセットを装備。
- **主な操作**: 励起レベル・硬さ・時間、Damping / Brightness / Decay / Inharmonicity / Spread。

![Resona](images/devices/resona.png)

### Harmonia
- **URI**: `builtin://harmonia`
- **概要**: 最大 128 パーシャルのリアルタイム加算合成シンセ。スペクトラルフィルタカーブと倍音プリズム／偶奇バランス／スペクトラルブラーで複雑なパッドやメタリック音色を作成可能。
- **主な操作**: Cutoff / Reso / Width / Slope / Tilt / Blur A&R / Prism / Harmonic Mix / Even-Odd。

![Harmonia](images/devices/harmonia.png)

### FilM
- **URI**: `builtin://film`
- **概要**: 6 オペレータ＋3 フィルタ＋6×12 FM/RM モジュレーションマトリクスを備えた本格 FM シンセ（Sytrus インスパイア）。各オペレータ個別の波形・エンベロープ・比周波数と、マトリクス上のドラッグ操作による自由なアルゴリズム構築が可能。
- **主な操作**: MAIN / OP1–6 / F1–3 タブ、FM/RM 切替、6×12 マトリクスダイアル、ADSR エンベロープ。

![FilM](images/devices/film.png)

### Acid Bass
- **URI**: `builtin://acid_bass`
- **概要**: Roland TB-303 をモチーフにしたモノフォニック・アシッドベースシンセ。ブラッシュドシルバー筐体、赤 LED、Saw/Square 切替、レゾナントローパスフィルタ、オーバードライブ、12 鍵トリガーキーボード、Slide / Accent を搭載。
- **主な操作**: Waveform (SAW/SQR)、Cutoff / Resonance / Env Mod / Decay / Accent / Overdrive / Volume、オクターブ切替と鍵盤試聴。

![Acid Bass](images/devices/acid_bass.png)

### 3xOsc
- **URI**: `builtin://3xosc`
- **概要**: 3 基のオシレータ（Sine / Saw / Square / Triangle）を重ねる軽量・即戦力な減算シンセ。ベース、リード、サブレイヤーに最適。
- **主な操作**: O1–O3 波形切替・Coarse / Fine / Vol / Pan、グローバル ADSR・Cutoff・Res・Vol。

![3xOsc](images/devices/3xosc.png)

### Electric Piano
- **URI**: `builtin://epiano`
- **概要**: Rhodes 風エレクトリックピアノ音源。タイン（金属倍音）とバーク（打鍵時の歪み成分）をブレンドし、温かみのあるコードバッキングからベル系リードまで対応。

![Electric Piano](images/devices/epiano.png)

### Organ
- **URI**: `builtin://organ`
- **概要**: 9 本のドローバー（16'〜1'）を備えたトーンホイール式ハモンドオルガン音源。各ドローバーの上下ドラッグで倍音構成を直感的に調整可能。

![Organ](images/devices/organ.png)

### Sampler
- **URI**: `builtin://sampler`
- **概要**: WAV ファイルを読み込んでピッチ再生するサンプラー。Start / End マーカー、ADSR エンベロープ、フィルタ（Cutoff / Res）を装備。
- **主な操作**: `LOAD WAV` ボタン、Start / End トリム、Atk / Dec / Rel、Cutoff / Res / Vol。

![Sampler](images/devices/sampler.png)

### Kizami
- **URI**: `builtin://kizami`
- **概要**: ループ素材を最大 8 スライス（S1〜S8）に分割して鍵盤へ自動マッピングするビートスライサー。スライスごとのピッチ・パン・LPF・チョーク・リバース再生に対応。
- **主な操作**: `LOAD WAV` / `REV` / `ZONES`、波形上の `S1..S8` マーカー移動、Sens / MinMs / Warp / SlPitch / SlPan / SlLP / Choke。

![Kizami](images/devices/kizami.png)

### Drum Machine
- **URI**: `builtin://drum_machine`
- **概要**: MPC 風のカラーコード付きパッドサンプラー。各パッドに個別の WAV サンプルを読み込み、左クリックでトリガー、右クリックでサンプルロードが可能。MIDI ノート番号（C2〜G2 等）とトリガー LED を表示。

![Drum Machine](images/devices/drum_machine.png)

### DR-8 Analog Drum Modules
- **URI**: `builtin://dr8_kick`, `dr8_snare`, `dr8_hat`, `dr8_tom`, `dr8_clap`, `dr8_cowbell`, `dr8_crash`, `dr8_rimshot`, `dr8_conga`
- **概要**: TR-808 風のアナログドラム合成モジュール群（全 9 種）。ドラム種別ごとに TR-808 準拠のカラーコード（Kick=赤、Snare=朱、Hat=黄、Tom=橙 等）とワンショット波形オシロスコープ、`HIT` 試聴ボタンを備える。

![DR-8 Kick](images/devices/dr8_kick.png)

---

## Audio Effects（エフェクト）

### EQ & Spectral

#### EQ Eight
- **URI**: `builtin://eq`
- **概要**: 8 バンドのパラメトリック＋ダイナミック EQ。各バンドで Off / LP / HP / LS / HS / Bell を選択でき、背景にライブ入力/出力 FFT スペクトラムを表示。De-Esser 等のダイナミック動作（DynThr / DynRng）にも対応。

![EQ Eight](images/devices/eq.png)

#### Spectra
- **URI**: `builtin://spectra`
- **概要**: リアルタイム FFT スペクトラムアナライザ（ピークホールド・スムージング・スロープ調整対応）。

![Spectra](images/devices/spectra.png)

#### Chroma
- **URI**: `builtin://chroma`
- **概要**: 入力音の音名とセント偏差（±50 cents）を表示するクロマチックチューナー。

![Chroma](images/devices/chroma.png)

---

### Dynamics

#### Compressor
- **URI**: `builtin://compressor`
- **概要**: サイドチェイン入力およびアップワードコンプレッション（UpThr / UpRat）に対応したステレオコンプレッサ。トランスファーカーブ、スレッショルド基準線、ライブ動作点ドット、GR メーターを表示。

![Compressor](images/devices/compressor.png)

#### Limiter
- **URI**: `builtin://limiter`
- **概要**: ルックアヘッド対応のピークリミッタ。シーリング・リリース・ゲインリダクションをリアルタイム表示。

![Limiter](images/devices/limiter.png)

#### HOTT
- **URI**: `builtin://hott`
- **概要**: Xfer OTT に着想を得た 3 バンド（High / Mid / Low）アップワード＆ダウンワード・マルチバンドコンプレッサ。Soft Knee / RMS 切替、クロスオーバー周波数（HiFreq / LoFreq）、帯域別ゲインと全体 Amount / Time を装備。

![HOTT](images/devices/hott.png)

#### Maxim
- **URI**: `builtin://maxim`
- **概要**: 3 バンド（LOW / MID / HIGH）＋ MASTER ＋ XOVER タブを備えたマスタリング用マルチバンドマキシマイザ。トランスファーカーブ、シーリングライン、ライブ動作点ドット、右端に 4 バンド L/M/H/M 入力＆赤 GR ドロップダウンメーターを表示。

![Maxim](images/devices/maxim.png)

#### Gator
- **URI**: `builtin://gator`
- **概要**: ヒステリシス（Thresh / Return）、フロア、ルックアヘッド、サイドチェイン HPF/LPF、フリップダッキングモードを備えた高機能ノイズゲート。

![Gator](images/devices/gator.png)

#### Envelope Shaper
- **URI**: `builtin://envelope_shaper`
- **概要**: 2〜16 ポイントの自由なカーブを描いて音量やフィルタを周期的に変調するエンベロープシェイパー（サイドチェインポンピングやゲートリズミック効果に最適）。

![Envelope Shaper](images/devices/envelope_shaper.png)

---

### Distortion & Filter

#### Flare
- **URI**: `builtin://flare`
- **概要**: 3 ステージのウェーブシェイパーを Single / Serial / Parallel / 3-Band / M-S / Feedback 構成で組み合わせ、1x/2x/4x オーバーサンプリングで歪ませるマルチバンド・ディストーション。

![Flare](images/devices/flare.png)

#### VeloFilter
- **URI**: `builtin://velofilter`
- **概要**: 9 種類のフィルタトポロジ（LP12 / LP24 / HP12 / HP24 / BP12 / BP24 / Notch / Comb / Morph）にテンポ同期 LFO とエンベロープフォロワーを組み合わせたモジュレーションフィルタ。

![VeloFilter](images/devices/velofilter.png)

#### Bitcrusher
- **URI**: `builtin://bitcrusher`
- **概要**: ビット量子化とダウンサンプリングによるローファイ・デジタルディストーション。量子化ステップカーブをリアルタイム描画。

![Bitcrusher](images/devices/bitcrusher.png)

---

### Delay, Reverb & Time / Glitch

#### Delay
- **URI**: `builtin://delay`
- **概要**: テンポ同期（SYNC）・独立 L/R ディレイタイム・フィードバック・HPF/LPF・クロスフィードバック（X-Talk）を備えたステレオディレイ。エコータップと減衰包絡線を可視化。

![Delay](images/devices/delay.png)

#### Kasset
- **URI**: `builtin://kasset`
- **概要**: アナログテープエコー＆BBD ディレイ（Dual / Ping-Pong / M-S）。Tape Sat / Wow / Flutter / Diffuse / Ducking で温かみのある揺らぎと空間を演出。

![Kasset](images/devices/kasset.png)

#### Reverb
- **URI**: `builtin://reverb`
- **概要**: プリディレイ・ルームサイズ・高域ダンピング・HPF/LPF・ステレオ幅を備えたアルゴリズミックリバーブ。プリディレイ区間と初期反射・減衰テールを表示。

![Reverb](images/devices/reverb.png)

#### AetherVerb
- **URI**: `builtin://aetherverb`
- **概要**: FDN リバーブとコンボリューションを Serial / Parallel / Algo / Conv でブレンドし、Freeze・+12st Shimmer・PD Sync・Ducking を備えたハイブリッド空間エフェクト。

![AetherVerb](images/devices/aetherverb.png)

#### Convolver
- **URI**: `builtin://convolver`
- **概要**: FFT パーティション畳み込みによるインパルス応答（IR）リバーブ。

![Convolver](images/devices/convolver.png)

#### ChronoCut
- **URI**: `builtin://chronocut`
- **概要**: Gross Beat 風の 1〜2 小節テンポ同期タイム＆ボリュームグリッチエフェクト。12 種の即時スロット（Half-Time / 1/2 Stut / Reverse / Tape Stop / Scratch / 1/8 Glitch 等）とドラッグ可能な 9 点カーブを装備。

![ChronoCut](images/devices/chronocut.png)

#### DriftShift
- **URI**: `builtin://driftshift`
- **概要**: リアルタイム・ピッチシフト＆フォルマントシフト・エフェクト。

![DriftShift](images/devices/driftshift.png)

---

### Modulation & Vocoder

#### Phaser
- **URI**: `builtin://phaser`
- **概要**: 2〜12 ステージのオールパス・ステレオフェイザー（Phaser / Chorus / Flanger / RingMod / Disperser モード対応、テンポ同期・ステレオ位相差 L/R LFO 表示付き）。

![Phaser](images/devices/phaser.png)

#### Chorus
- **URI**: `builtin://chorus`
- **概要**: クアドラチャ（90° 位相差）L/R ステレオ LFO によるリッチなステレオコーラス。

![Chorus](images/devices/chorus.png)

#### Vocodey
- **URI**: `builtin://vocodey`
- **概要**: 16 バンドのフォルマント・フィルタバンクボコーダ。サイドチェイン入力のモジュレータ音声でキャリアシンセを変調し、ライブ 16 バンドスペクトラムを表示。

![Vocodey](images/devices/vocodey.png)

---

### Utility & Modular Rack

#### Trim
- **URI**: `builtin://trim`
- **概要**: 精密なゲイン調整・パン・L/R 反転・位相反転・モノラルサミングを行うユーティリティ。

![Trim](images/devices/trim.png)

#### Stereo Width
- **URI**: `builtin://stereo_width`
- **概要**: Mid/Side 方式のステレオ幅調整エフェクト。リサジュー・ベクタースコープ（ゴニオメータ）で広がりを視覚確認可能。

![Stereo Width](images/devices/stereo_width.png)

#### Aux Send
- **URI**: `builtin://aux`
- **概要**: 任意のエフェクトスロット位置から別 Aux バストラックへ信号を分岐送信するルーティングユーティリティ。

![Aux Send](images/devices/aux.png)

#### Kumi
- **URI**: `builtin://kumi`
- **概要**: 8 個のマクロノブ（割当数バッジ表示）と 3 本のチェーン（Parallel / Serial / 3-Band LR4 Split）を束ねるモジュラーエフェクトラック。チェーンごとの Solo / Mute / Gain / Pan / Dry-Wet と自動 PDC 遅延補償（サンプル数表示）を搭載。

![Kumi](images/devices/kumi.png)

---

## Pre-Generator Native MIDI Effects（`engine/midi_fx/`）

各チャンネルの音源直前にチェイン挿入できるネイティブ MIDI FX です（`PluginWrapper` 上部の **MIDI FX ストリップ**から `+ Add` で追加・編集）：

| MIDI FX | URI | 機能 |
|---|---|---|
| **Arpeggiator** | `midi://arp` | Up / Down / Up-Down / Random、オクターブ幅、テンポ同期レート、ゲート長 |
| **Scale Quantizer** | `midi://scale` | ルート音＋スケール指定によるノートスナップまたはスケール外フィルタ |
| **Chord Generator** | `midi://chord` | 最大 6 音のインターバル（±24 st）、ストラム遅延（0–100 ms）、転回形 |
| **Velocity / Humanizer** | `midi://velocity` | ベロシティカーブ、圧縮、Min/Max クランプ、ランダムジッター、タイミング揺らぎ |
