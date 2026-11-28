# Wave 2 原生桌面與拖離驗收工具

2026-11-28，`task/native-spaces`，基線 `633a3ed`。PM 回報 `2C7C2C5F` 已確認主機鎖定。本輪完成 Wave 2 driver 的原始碼檢查與離線編譯。A4 與 A5 拖離實機結果均為 `NOT_RUN`，待 PM 核發 GUI 操作權。

| 流程 | 從程式碼確認的缺口 | 本輪加入的檢查 |
|---|---|---|
| A5 AppKit，再測 Safari | 專項先建立兩個 Safari 視窗，再執行 Safari 和 AppKit。Safari 的 Quartz 視窗 ID 一旦辨識逾時，AppKit 也無法取樣。 | 先建立並測試 AppKit，再建立一個 Safari 測試窗。各自回報 fixture 準備與拖曳結果。Safari 準備失敗時記錄本輪測試窗的 AX 框及同程序可見的 Quartz ID 與框體。 |
| A5 拖離預覽和放開 | 放開時只要求該窗保持原尺寸且距原點逾 20 點。舊工具只記錄按住時的框體。 | 同一次按住先往內側移動，以 Quartz 確認測試窗跟隨。到左緣核對 Kawai 預覽及視窗原尺寸。移離左緣時從同一份 Quartz 清單確認視窗移回內側且預覽消失。放開後用 AX 與 Quartz 核對同一窗的原尺寸與放開前位置，並記錄焦點。 |
| A4 雙桌面 | 往返三次的檢查涵蓋窗框和可見性。刻意移開窗格再叫回配置僅用於重排後，原生桌面切換的等待期後也缺少重新取樣。 | 切換穩定後重讀主顯示器的 Space ID 與順序。每次驗證從同一份 Quartz 清單核對當前兩窗可見、另一桌兩窗不在螢幕上，並比對 AX 窗框。往返三次後，兩桌各移開一窗，從狀態項目呼叫原群組，確認左右 60/40 或上下均分重新套用且鍵盤焦點回到該桌的成員。`a4` 在 Mission Control 重排後再次驗證這兩套配置，最後核對原順序與原桌面。 |

歷史實機 `68F2AA79` 看見預覽消失後等候視窗移動逾時。`EC442013` 在 Safari 測試窗取得 Quartz ID 時受阻。新檢查能在下次重跑指出卡在哪一個階段，兩次歷史失敗的原因仍待確認。[Wave 2 實機紀錄](wave-qa.md) · [PM 交接](../../planning/pm-handoff.md)

## 離線驗證

macOS 27.2.1（26B131）、arm64、Apple Swift 6.4.2。下列兩個 `swiftc` 指令均退出 `0`，`vtool -show-build` 確認兩個 Mach-O 都宣告 `minos 13.0` 與 SDK `27.2`。

```zsh
mkdir -p .build/wave2-offline
xcrun swiftc -target arm64-apple-macosx13.0 \
  -module-cache-path .build/wave2-offline/driver-module-cache \
  -o .build/wave2-offline/kawai-wave2 \
  Tools/Acceptance/Wave2/{Wave2,Desktops,Drag}.swift \
  Tools/Acceptance/{NativeGUI,KawaiMenu,SafariFixtures}.swift \
  Sources/KawaiSpaces/{SpaceSnapshot,SkyLightSpaceReader,SpaceObserver}.swift
xcrun swiftc -target arm64-apple-macosx13.0 \
  -module-cache-path .build/wave2-offline/companion-module-cache \
  -parse-as-library -o .build/wave2-offline/Companion Tools/Acceptance/Companion.swift
```

`bash -n Tools/Acceptance/Wave2/prepare.sh` 與 `git diff --check` 通過。driver 的 `--help` 退出 `0`，無參數及 `--gui-lease unknown` 各退出 `64`。這三次呼叫都在參數驗證階段結束。

## 租約核發後的重跑順序

以 `Tools/Acceptance/Wave2/prepare.sh .build/Kawai.app` 準備隔離副本，由取得租約的操作員使用輸出的 driver 路徑。[實機判準](../../guides/acceptance.md)

1. `kawai-wave2 --gui-lease a5-drag-away` 依序保留 AppKit 和 Safari 的原框、邊緣預覽、放開前後框體與各自結果，並核對 Safari fixture 清理。
2. `kawai-wave2 --gui-lease a4-layouts` 保留兩桌的 Space ID、各自的兩扇窗框、三次往返、群組叫回後的焦點及桌面清理結果。
3. `kawai-wave2 --gui-lease a4` 依 driver 提示交換 Mission Control 縮圖並還原，保留重排前後的 Space ID、配置與原桌面復原結果。
