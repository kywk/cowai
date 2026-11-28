# 2026-11-28 選單列入口

Kawai 以 AppKit `NSStatusItem` 提供群組與排列指令，採用原有的分割視窗符號。狀態按鈕提供「Kawai」輔助使用名稱、「Kawai 視窗群組」提示與穩定的 AX 識別。應用程式保留 accessory 設定與 `LSUIElement`，移除啟動及重新開啟時的浮動指令面板。

驗收工具從 Kawai PID 的 `AXExtrasMenuBar` 讀取狀態項目，先用 AX 開啟。實際點擊限於螢幕上確認為同一 AX 元素及 PID 的位置。擁擠或隱藏的選單列若無可用的 AX 或可命中入口，選單相關案例記為 NOT_RUN。可透過 macOS 顯示選單列或在空間充足的顯示器操作。[Apple 選單列說明](https://support.apple.com/guide/mac-help/whats-in-the-menu-bar-mchlp1446/mac)

Wave 2 的 A4 及需選單的 A5 皆使用共用驅動。A4 切換桌面後於當前桌面取用狀態項目。定向拖離案例保留獨立的 fixture 啟動流程。

## 目前實機證據

macOS 27.2.1（26B131）、arm64、單螢幕。探針自已授權的終端機啟動簽署的隔離 app，並以 Launch Services 正常重新開啟該副本。當時前景程序為 `com.apple.loginwindow`。

| 檢查 | 結果 | 觀察 |
| --- | --- | --- |
| 終端機啟動 | PASS | PID 66870 的啟動策略為 accessory，AX 視窗為零，Quartz 未見該程序的正常應用程式視窗，Dock AX 未見對應 bundle。 |
| 正常重新開啟 | PASS | Launch Services 回傳同一 PID 66870，仍為 accessory，AX 視窗為零且 Dock AX 未見對應 bundle。 |
| 開啟狀態選單及操作指令 | NOT_RUN | 鎖定畫面的兩次快照均為 `AXExtrasMenuBar=-25212`，未取得屬於 Kawai 的項目。鎖定階段的結果無法判定解鎖後的選單列空間。 |
| A1–A3 | NOT_RUN | `01743C4B` 的 AX 與事件派送權限檢查通過，解鎖桌面前置條件未通過。未建立測試視窗。 |

兩次清理均 PASS。原始記錄為 `/tmp/kawai-status-lifecycle.log` 及 `/tmp/kawai-status-groups.log`。已交還桌面租約，解鎖後再執行狀態選單及 A1–A3。

## 編譯及回播

Release app 與兩個驗收副本已建置並簽署。套件測試 35 項、`--replay-focus` 及狀態項目點擊座標測試通過。定向測試以同 PID 的命中、外來 PID、離屏命中缺失及無座標驗證點擊限制。

```sh
mkdir -p .build/status-tests
xcrun swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path .build/status-tests/cache \
    Tools/Acceptance/{KawaiMenu,NativeGUI}.swift Tools/Acceptance/Tests/StatusItemTests.swift \
    -o .build/status-tests/status-item-tests
.build/status-tests/status-item-tests
```

## 歷史結果

舊版浮動面板的 A1、A2 及 Wave 2 結果保留於[面板驗證](2026-11-28-wave-panel.md)及[Wave 2 驗收](wave-qa.md)。本次選單列指令仍待解鎖後實測。
