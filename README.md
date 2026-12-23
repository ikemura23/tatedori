# Tatedori

画面上の9:16の枠の中と、Macで鳴っている音を録画し、SNSにそのまま投稿できるMP4を保存するmacOSアプリです。macOS 14以上で動きます。

## 初回の準備

### 1. 署名用の証明書を作る

macOSは、画面収録の許可をアプリの署名と結び付けて覚えます。毎回同じ証明書で署名すれば、再ビルドしても許可は外れません。

1. 「キーチェーンアクセス」を開く

   ```bash
   open -b com.apple.keychainaccess
   ```

2. メニューの「キーチェーンアクセス」>「証明書アシスタント」>「証明書を作成…」を選ぶ
3. 次のとおり入力して作成する
   - 名前: `Tatedori Development`
   - 固有名のタイプ: 自己署名ルート
   - 証明書のタイプ: コード署名
4. 作成できたか確かめる。`Tatedori Development`が表示されれば完了

   ```bash
   security find-identity -v -p codesigning
   ```

   表示されないときは、キーチェーンアクセスで証明書をダブルクリックし、「信頼」の「コード署名」を「常に信頼」にします。

初めてビルドするとき、キーチェーンへのアクセスを求められたら「常に許可」を選びます。

別の証明書を使う場合は、`Config/Local.xcconfig`(Git管理外)に`CODE_SIGN_IDENTITY = 証明書の名前`と書きます。

### 2. ビルドする

Xcodeが必要です。Xcodeで`Tatedori.xcodeproj`を開いて実行するか、次のコマンドを使います。

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Tatedori.xcodeproj -scheme Tatedori -configuration Release -derivedDataPath build build
```

```bash
open build/Build/Products/Release/Tatedori.app
```

### 3. 画面収録を許可する

初めて起動すると、パネルに「システム設定を開く」ボタンが出ます。システム設定の「画面収録とシステムオーディオ録音」でTatedoriをオンにし、アプリを開き直してください。

macOSのバージョンによっては、許可を続けるかをときどき確認されます。

## 使い方

- **枠を動かす**: 赤い枠線をドラッグします。別のディスプレイにも移せます。
- **大きさを変える**: 白い角をドラッグします。比率は9:16のままです。
- **録画する**: パネルの「録画」を押し、終えるときに「停止」を押します。録画中は枠が固定されます。
- **ファイルを見る**: 保存後に出る「Finderで表示」を押します。

枠の内側は、録画中も普段どおり操作できます。枠とパネルは録画に映りません。録画中にアプリを終了しても、そこまでの内容は保存されます。

録画は`~/Movies/Recording yyyy-MM-dd HH.mm.ss.mp4`に保存されます。

| | 形式 |
|---|---|
| 映像 | H.264、1080×1920、最大30fps、約12Mbps、Rec.709 |
| 音声 | AAC、48kHz、ステレオ、192kbps |

画面に変化がない間は新しいフレームが作られないため、フレームレートは可変です。

## 開発

テスト:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Tatedori.xcodeproj -scheme Tatedori -derivedDataPath build test
```

Debugビルドは、起動時の引数で録画を自動実行できます。5秒の録画を3回行って終了する例:

```bash
open build/Build/Products/Debug/Tatedori.app --args -autoRecordSeconds 5 -autoRecordCount 3
```

- `TatedoriCore/CaptureGeometry.swift`: 枠の計算と座標変換
- `TatedoriCore/MovieWriter.swift`: MP4への書き込みと終端の処理
- `Tatedori/ScreenRecorder.swift`: ScreenCaptureKitでの録画
- `Tatedori/RecordingController.swift`: 録画の状態管理
- `Tatedori/CaptureFrameWindow.swift`、`ControlPanel.swift`: 枠とパネル
