# T2 原生 Spaces 觀測

2026-11-28。T2 交付 Space 和顯示器觀測，以及供 [A4](../../guides/acceptance.md) 重播的唯讀探測工具。原生桌面識別是 R4 能否依桌面保存配置的前置條件。

## R4 可行性

AppKit 的 `activeSpaceDidChangeNotification` 可觸發重讀，通知本身沒有 Space ID。`NSScreen` 提供顯示器及獨立空間設定，`.publicOnly` 模式因此只回報顯示器資訊與事件，配置鍵為 `nil`。[AppKit Space 通知](https://developer.apple.com/documentation/appkit/nsworkspace/activespacedidchangenotification?changes=_7&language=objc) · [AppKit 獨立空間設定](https://developer.apple.com/documentation/appkit/nsscreen/screenshaveseparatespaces)

`.experimentalSkyLight` 於執行時載入唯讀私有 API，取出每個顯示器的目前 Space、`ManagedSpaceID`、可用的 UUID 及 Space 順序。獨立空間以顯示器 UUID 對應。單一 `Main` 記錄可用於單螢幕或共用空間。獨立空間的多螢幕若出現 `Main`、缺少對應或有重複識別，整次取樣降級。Space 順序只用於比較重排。配置鍵由觀測器生命週期內的 Space 識別及顯示器 UUID 組成。SkyLight 的 ABI、資料格式及識別跨登入的穩定性需要另行驗證。[Hammerspoon 讀取實作](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/spaces/libspaces.m) · [Hammerspoon 資料欄位與類型](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/spaces/spaces.lua)

合成資料重播時，桌面切換可取得各自的配置鍵，桌面重排後仍能查到原配置。真實桌面切換、重排及多螢幕對應仍待 A4 實機確認。

## 整合 API

| API | 協調器用途 |
| --- | --- |
| `@MainActor SpaceObserver(mode: .publicOnly)` | 建立並持有觀測器。可用 `.experimentalSkyLight` 啟用 M0 實驗。 |
| `start { event, snapshot in … }`、`stop()` | `start` 立即送 `.initial`。`.activeSpaceChanged` 及 `.displayConfigurationChanged` 送出 `.settling` 快照，靜默 300 ms 後送 `.settled` 與一次新取樣。收到失效事件時取消已排程的配置操作。 |
| `snapshot() -> SpaceSnapshot` | 同步取樣。回傳 `status`、`displaysHaveSeparateSpaces`、各顯示器的 `id`、`uuid`、AppKit 座標的 `frame`、`visibleFrame`、`currentSpace` 和 `orderedSpaces`。 |
| `snapshot.layoutKey(for: displayID) -> SpaceLayoutKey?` | 明確對應到一般桌面時，回傳可搭配群組 ID 索引窗格配置的鍵。共用同一 Space 的不同螢幕仍各有配置鍵。 |

套用前重新取樣並比對待執行作業的配置鍵。鍵為 `nil` 時保留既有配置並暫停自動套用及儲存。切換中、全螢幕、其他 Space 類型、連線或資料異常、顯示器對應不明均會遇到此情況。300 ms 是通知合併時間，執行前仍需確認目標視窗屬於當前桌面且可排列。`NativeSpaceID` 與 `SpaceLayoutKey` 限同一個觀測器使用。重啟配對屬 T6。

## 探測工具

在已登入 macOS 的 Terminal 從專案根目錄執行。探測工具使用同一組來源，以編譯旗標加入 CLI 入口。

```sh
probe_dir="$(mktemp -d /tmp/kawai-spaces-probe.XXXXXX)"
swiftc -swift-version 5 -parse-as-library -D KAWAI_SPACES_PROBE \
  -module-cache-path "$probe_dir/ModuleCache" \
  Sources/KawaiSpaces/*.swift -o "$probe_dir/kawai-spaces-probe"
sw_vers
"$probe_dir/kawai-spaces-probe"
"$probe_dir/kawai-spaces-probe" --experimental-skylight --watch | tee "$probe_dir/a4-spaces.jsonl"
```

單次執行輸出一筆 JSON。`--watch` 記錄通知與重讀結果，每秒另行取樣並輸出有變化的快照，供比對目前 Space 不變時的桌面重排。按 `Ctrl-C` 結束。輸出含時間、事件、狀態、顯示器與 Space 識別、順序、幾何及 `hasLayoutKey`。

1. 記錄 macOS 版本、顯示器配置、獨立空間設定及輔助使用權限。用可辨識的視窗內容標記兩個原生桌面，記下各自起始 `currentSpace.managedID` 與 `orderedSpaces`。
2. 往返兩桌面三次。每次等到取樣更新，確認同一顯示器的目前 Space 在兩個識別間往返。另切至一個空桌面及全螢幕 Space，記錄識別與配置鍵。
3. 在 Mission Control 對調前兩個桌面後回到原桌面。確認 `orderedSpaces` 反映新順序，同一視窗內容所標記的桌面仍對應原識別。重新切到另一個桌面再比對一次。
4. 有第二個顯示器時，記錄獨立及共用空間模式的兩個顯示器。獨立模式應各自追蹤，共用模式應顯示同一個目前 Space 且可提供個別顯示器的配置鍵。可用 `--watch` 重跑公開模式，確認事件與配置鍵降級。
5. T5 串接後按 [A4](../../guides/acceptance.md) 記錄左右 60/40 與上下配置是否隨桌面保留，附最終焦點與實際窗格矩形。

## 本次結果

macOS 27.2.1（26B131）、arm64、Apple Swift 6.4.2。以 Swift 5 語言模式、macOS 13.0 deployment target、完整並行檢查及 warnings-as-errors 編譯。Swift 5.9 編譯器的實測列為 NOT_RUN。

| 檢查 | 結果 | 實際觀察 |
| --- | --- | --- |
| 模組及 CLI | PASS | 模組與 CLI 均編譯成功，另一個編譯單元可 `import KawaiSpaces` 並呼叫公開 API。`otool -L` 確認無 SkyLight 直接連結。 |
| 合成桌面與顯示器資料重播 | PASS | 以「左右 60/40」與「上下」代表兩桌面配置，往返及重排均查到對應項目。驗證獨立與共用空間、全螢幕、未知類型、異常格式、重複 ID、顯示器對應不明與新觀測器隔離。 |
| 合成通知 | PASS | 驗證使用正確的通知中心、立即失效、合併重讀、停止取消回呼及啟停生命週期。 |
| 目前環境的 CLI 降級 | PASS | 兩種模式的單次取樣皆回報 `status: noDisplays` 與 `displays: []`。`--watch` 可啟動並送出 `.initial` 快照。此環境的 `NSScreen.screens` 為空，初步 SkyLight 探測未取得 WindowServer 連線。 |
| A4 原生識別及配置驗收 | NOT_RUN | 缺少可供工具取樣的圖形工作階段。桌面切換、重排、空桌面、實際顯示器對應、最終焦點與窗格矩形均待上述實機步驟。 |
