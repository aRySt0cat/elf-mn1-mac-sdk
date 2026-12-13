# ELF-MN1 Mac SDK

Apple Silicon Mac から Sony ELF-MN1 に、顔の位置に合わせた裸眼立体映像を出すための**非公式SDK**です。Swift または C から、USB センサーの読み取り、左右の視点の計算、レンズに合わせた画像合成を利用できます。動作確認用の Metal アプリで土星と衛星を表示できます。

Unofficial macOS SDK for the Sony ELF-MN1. Read the built-in tracker, render two off-axis views and interleave them for the panel. Includes a native Saturn demo. No Sony runtime or external webcam is needed. [Technical notes in English](docs/Integration.md)

[リリース](https://github.com/aRySt0cat/elf-mn1-mac-sdk/releases) · [C API](Sources/MN1/include/MN1.h) · [Swift API](swift/AdaptiveStereo.swift) · [土星デモ](app/)

## まず土星を表示する

macOS 13 以降を対象にしています。実機で確認した環境は M1 Mac mini、macOS 27.0.1、ELF-MN1 1台（ファームウェア 01.02.00）です。Xcode または Command Line Tools と Swift 5.9 以降を使用します。

1. 本体に電源をつなぎ、VIDEO IN と Mac の映像出力対応 USB-C ポートを接続します。縦置きにして、SR Display MN をミラーリングなしの拡張表示にします。[Sony の設置ガイド](https://xyn.sony.net/ja/products/spatial-reality-display-mini/start-guide)
2. [リリースのZIP](https://github.com/aRySt0cat/elf-mn1-mac-sdk/releases/latest) を展開して `ELF-MN1.app` を開くか、以下でビルドします。配布アプリはローカル署名のみで Apple の公証を受けていません。macOS が起動を制限する場合はソースからビルドしてください。

```sh
git clone https://github.com/aRySt0cat/elf-mn1-mac-sdk.git
cd elf-mn1-mac-sdk
make
open build/ELF-MN1.app
```

3. 正面の約 40〜50 cm から見て、操作パネルで「裸眼3D」と「顔に追従」を選びます。「追従中」と横・縦・距離の値が出れば、頭を動かすと視点が変わります。

操作パネルの約 180 Hz は USB 受信レートです。実機での 4K 描画は約 60 fps でした。追従中は左右の目の位置から画素ごとに RGB の振り分けを計算します。土星デモでは最後の有効な位置から 85 ms 経つと視差を約 150 ms かけて弱め、再検出すると約 190 ms かけて戻します。顔を検出できないときも立体で表示したい場合は「顔に追従」を外し「視聴距離」を設定します。

### 二重に見えるとき

「3D位置合わせ」に切り替え、片目ずつ覆って確認します。左目に赤い L、右目に青い R が見えるように「左右位置」を調整します。逆なら「左右を交換」をオンにし、「裸眼3D」に戻します。「初期位置」は 38 cm、左右位置 0、交換なしです。「SBS画像を開く」では左右を横に並べた偶数幅の画像も確認できます。

## Swift Package Manager

Xcode の「Add Package Dependencies」でこのリポジトリの URL を指定し、Swift 用の `ELFMN1` または C 用の `MN1` を選択します。Package.swift に記述する場合は次の依存関係とプロダクトを使います。

```swift
// dependencies
.package(url: "https://github.com/aRySt0cat/elf-mn1-mac-sdk.git", from: "0.4.0")
// Target.dependencies
.product(name: "ELFMN1", package: "elf-mn1-mac-sdk")
```

```swift
import ELFMN1

// 初期化時に作り、フレーム間で保持
let stream = try EyeStream()
var stereo = AdaptiveStereo()
stereo.halfDepth = 30  // モデルの Z 範囲が −30 〜 +30 mm の例

// 毎フレーム、左右共通のサンプルを 1 回だけ使用
let frame = try stereo.frame(stream.snapshot())
let left = try frame.leftCamera.projection()
let right = try frame.rightCamera.projection()
let mask = frame.mask
```

[HeadPose](examples/HeadPose/main.swift) は USB 読み取りと再接続をバックグラウンドで行います。描画には左右のカメラ位置を使い、それぞれの負の位置でビューを平行移動します。最後の合成には実際の両目から計算した `mask` を渡します。表示終了時に `stream.close()` でセンサーを解放します。

`strength` は 0〜1、`depth` はモデル中心の Z 座標、`halfDepth` は奥行きの半分です。画面周辺の二重像を抑えるには、モデルの頂点に Metal の `mn1_limited_vertex` または SceneKit の `AdaptiveStereo.sceneKitModifier` を使います。[導入手順](docs/Integration.md) にシェーダーへの渡し方を記載しています。既存の `HeadTracker` と `Viewpoint.mask()` も利用できます。

```sh
swift run head-pose --offline   # 実機なしで画面領域とマスクを確認
swift run head-pose             # 土星デモの追従をオフにし、5秒間位置を表示
```

## C / Objective-C と Metal

`make sdk` で `build/libMN1.dylib` と `build/mn1` ができます。ヘッダーは `Sources/MN1/include` にあります。配布 ZIP ではそれぞれ `lib` と `include` に入っています。使用例は [C の追従サンプル](examples/pose.c) と [Metal の合成処理](app/Scene.metal) にあります。

```sh
make sdk
xcrun clang -ISources/MN1/include examples/pose.c -Lbuild -lMN1 \
    -Wl,-rpath,@executable_path -o build/pose
./build/pose
```

`mn1_sample_eyes` は両目、`mn1_sample_position` は両目の中点を返します。画面に向かって右が +X、上が +Y、手前が +Z です。単位と光学係数は実測からの推定値です。カメラ設定と合成には [組み込み手順](docs/Integration.md) を参照してください。

## 確認コマンド

| コマンド | 内容 |
| --- | --- |
| `swift test` | 画面領域、マスク、視点の投影、追従ロスと視差制限 |
| `make check` | 実機なしで USB フレーム処理、追従、再接続と CPU / Metal の画素判定を検査。Metal 対応 Mac が必要 |
| `./build/mn1 ports` | 本体のシリアル端子を列挙 |
| `./build/mn1 probe` | 機種名の応答を検証 |
| `./build/mn1 sensor 5` | 有効な位置の件数と受信レートを 5 秒間出力 |
| `make verify` | 接続した実機で USB 応答と 5 つの表示モードのフレーム提示を確認 |

センサーは 1 プロセスが占有します。使用中のエラーが出たらほかのアプリの追従を停止してください。画面が復帰しない場合は「再接続」を押します。通常起動のデモは位置履歴を保存しません。診断用の `--trace-sensor`、`--trace-view`、CLI の `sensor` と `listen` は位置を含む場合があるため、出力の取り扱いに注意してください。

## 適用範囲とライセンス

独自実装のコードと土星デモは [MIT License](LICENSE) です。本プロジェクトは Sony の公式製品ではなく、Sony による承認やサポートはありません。Sony の SDK、実行ファイル、サンプル、マニュアル、ファームウェアは含みません。名称は対応機器を示すものです。MIT ライセンスは第三者のソフトウェアや商標などの権利には適用されません。

光学補正は 1 台の測定に基づきます。異なる個体、ファームウェアや全視聴角での精度は未確認です。Swift Package と C ライブラリには非公開の画面切り替え処理を含めていません。土星デモ単体は、独立出力として登録された本体でのみ [非公開の SkyLight 関数](app/IndependentOutput.m) を利用して一時的な拡張表示を試みます。将来の macOS で動かない可能性があります。
