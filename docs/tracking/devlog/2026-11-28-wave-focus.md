# A2／A3 焦點協調與驗收工具

`task/focus` 接手 A2、A3。重播環境為 arm64、macOS 27.2.1（26B131）、Swift 6.4.2。實機 GUI 由 PM 執行。

| 既有紀錄 | 可確認的結果 |
|---|---|
| `/private/tmp/kawai-qa/groups9.log` 第 16–21 行，隔離 app、`separateSpaces=false` | A2 點選 B、A 後都能輸入，伴隨視窗換序且四窗位置維持。`keyB` 已通過目標窗、編輯欄位焦點與伴隨視窗順序檢查，等候文字比對逾時。A3 在 Companion B 成為前景後讀到的選擇狀態與預期不同。 |
| `/private/tmp/kawai-qa/pumped.log` 第 7–15 行，直接協調器、AppKit 事件派送、`separateSpaces=true` | A2 的點選和快捷鍵雙向皆通過。Dock 啟用 Safari 時沒有明確 AX 視窗事件，群組維持 B。準備 ⌘Tab 時等候 Companion B 焦點逾時。 |
| `/tmp/kawai-wave-host-baseline.RV3IZX/terminal-host-fixed.log`，PM 的隔離 app 基線，`separateSpaces=false` | 點選雙向再次通過，`keyB` 文字比對再次逾時。A3 在等候 Companion B 取得焦點時逾時，尚未進入 Dock 啟用。 |

兩輪的啟動入口、事件派送和桌面設定不同。原 A2 逾時缺少編輯欄位前後讀值，原 A3 群組檢查也缺少當時的 Safari 順序。這兩筆實機失敗的成因留待 PM 重跑辨識。

## 重播與修正

- 協調器組快捷鍵已將 B 設為選擇群組並準備回到 Safari B。Companion B 已有 AX 焦點，此時使用者點它可能沒有新的 AX 視窗通知。舊條件直接略過所選群組的視窗，重播在 `confirmed → nil` 失敗。修正後，以該次滑鼠事件的座標確認命中，允許明確點選不同成員取代待執行的焦點目標。重播確認舊序號失效、最後目標和最近成員都是 Companion B。
- 驗收工具以刪除 marker 後比對原文驗證輸入。在選取既有文字的情境，`keyB` 正常寫入 Safari B 仍使重播失敗。修正後，同時驗證原文插入及符合 AX UTF-16 選取範圍的取代，兩者都要求 Safari A 欄位值維持。重播也檢查輸入到 A、同時輸入兩欄、讀不到另一欄及非預期刪除等失敗情境。
- A3 原先以 `AXRaise` 準備 Companion B，會讓伴隨順序提前符合檢查。現在從 Safari A 前景實際點 Companion B，等兩個 B 視窗各自高於同 app 的 A 視窗，才讀取群組狀態並進入 Dock 或 ⌘Tab。

## 驗證結果

| 驗證 | 結果 |
|---|---|
| `scripts/test.sh --filter 'GroupSwitchReplayTests\|GroupLayoutGeometryTests\|RecoveryIntegrationTests'` | PASS，15 項。新加入的 `testClickOnAlreadyFocusedCompanionSupersedesAGroupShortcut` 在原判斷下重複失敗兩次，修正後通過。 |
| `kawai-acceptance --replay-focus` | PASS，使用 macOS 13 部署目標編譯。原輸入判斷重複失敗兩次，修正後通過。 |
| `focus-probe --replay` | PASS，11 項 AX 預期事件與切換回播檢查。 |
| A2、A3 實際 app | NOT_RUN。本次實機結果由 PM 補記。 |

PM 可依[驗收工具說明](../../../Tools/Acceptance/README.md)重新準備 app 與 driver，從已授權終端機執行 `kawai-acceptance --terminal-host --groups-only`。A2、A3 的 `FOCUS` 行以同一系統單調時鐘記錄按鍵、Safari AX 視窗通知、前景程序與四窗順序、輸入選取範圍、兩欄是否收到 marker。請一併保留 `separateSpaces` 和 `PASS`／`FAIL` 行。

## 整合後的實機追蹤

`/tmp/kawai-panel-wave1-ax.log` 的 A38051A6 run 使用隔離 app `740b9ac`。

- A2 兩次點選均通過。切至 B 後兩欄仍各有 6 個 UTF-16 單位，選取長度為 0，修飾鍵為 `0x0`，兩欄都未收到 `keyB`。逾時時 Safari 的視窗及編輯欄位仍正確，前景 PID 為 32816，系統 AX 焦點 app PID 則為 52381。將選單狀態檢查移到點選與快捷鍵序列之後，並在輸入前確認系統鍵盤焦點屬於目標 app。
- A3 的 Dock、⌘Tab 都觀察到只有 app 啟用，均維持 B 且文字抵達 Safari B。快速切換的 B、A 點選相隔 59 ms，最後停在 A 並可輸入。剩餘逾時發生在等待 Safari prompt。將選單讀取移到 prompt 流程之後，以已識別的 Safari A 測試按鈕送出 AXPress，並在候選視窗等待失敗時記錄 AX subrole 與 sheet 數量。快捷鍵與文字仍經由系統事件驗證。

實機重跑由 t1f 持有桌面操作權。本次只需重新編譯驗收 driver 即可比較 A2 鍵盤焦點與 A3 prompt 結果。

`/tmp/kawai-panel-wave1-tracking.log` 的 B6662855 run 使用上述 driver。A2 PASS，兩個快捷鍵的 marker 各自只抵達正確欄位，四窗位置維持。A3 再次通過 Dock、⌘Tab 及快速切換。送出 Safari A 的 AXPress 後，Safari 仍持有系統焦點，編輯焦點離開測試頁欄位，AX 仍回報 `AXStandardWindow` 和零個 sheet。

driver 優先辨識原生 sheet 與獨立對話框，也可在已識別的 Safari A 視窗內，從具焦點的文字欄位向上尋找包含本輪 prompt 唯一文字的容器。清理時，只有在已識別的 prompt 欄位仍持有焦點才會以 Escape 代替 AXCancel。若等待仍逾時，driver 會記錄焦點元素的 AX role 路徑及是否仍停在測試按鈕。

## 產品對話框防護

`/tmp/kawai-panel-wave1-final.log` 的 139783D4 run 通過 A1、A2 和清理。A3 的 Dock、⌘Tab 與快速切換通過。第 75–78 行確認已辨識的 Safari A prompt 文字欄位持有焦點，送出 `⌃⌥2` 後 Safari B 取得焦點。這次可重現產品中斷正在操作的對話框。

原防護只讀前景程序的 `AXFocusedWindow` 及其 `AXSheets`。B6662855 已觀察到 Safari 的視窗仍回報 `AXStandardWindow`，且 sheet 清單為空。重播的三種結構分別從視窗子元素、焦點控制項的 `AXTopLevelUIElement` 和父元素提供 modal 訊號，在原防護下都失敗。產品改為檢查這三個位置的 AX role、subrole 或 modal 屬性。一般文字編輯欄位及獨立對話框也列入回歸測試。

定向執行 `scripts/test.sh --filter 'WindowDialogTests|GroupSwitchReplayTests|RecoveryIntegrationTests'`，17 項通過。三種 modal 重播均由失敗轉為通過。

`7347ede` 加入 `--a3-only`，並在實際按鍵前記錄 prompt root 與焦點控制項的 role、subrole、modal 狀態及 sheet 數量。`task/focus` 已納入 A1 選單追蹤修正 `159bb6b`。桌面交接後先單獨驗證 A3 的實際 AX 結構與 prompt 輸入，再以 `--groups-only` 確認 A1–A3 與清理。

## 桌面交接後的驗收狀態

使用 macOS 27.2.1、單螢幕和已授權終端機。交接快照確認 Quartz 可讀、AX 與事件派送可用，可見的既有 Safari 視窗 ID 為 `2088`。產品修正 `4d54cc6` 通過全套 35 項 Swift 測試，release app 與隔離驗收 bundle 通過簽章驗證。

| 嘗試 | 實機觀察 |
|---|---|
| `C79D4C6D`、`3840DF8B` | A3 在開啟 Kawai 指令選單時受阻。Kawai 的 `AXMenuButton` 與 `AXMenuItem` 有矩形，但相同座標的 AX hit 是系統 WindowManager PID 639 的 `AXList`，Kawai 在 Quartz 的可見窗列表中沒有矩形。 |
| `63C28615` | 對隔離 app 執行正常 reopen，Launch Services 回傳同一 PID 63386。WindowManager 仍持有目標座標的 AX hit，Kawai 可見窗列表仍為空。 |
| `C4D12500` | 一次 4→1→4 往返後確認回到 Space 4，原順序 `[4, 1]` 與識別維持。啟用隔離 Kawai 後，按鈕命中 Kawai，四個測試視窗建立成功。接著開啟「實驗性原生桌面識別」選單逾時，A3 仍為 NOT_RUN。 |

各次隔離執行均回報清理 PASS，含建立四個測試視窗的 `C4D12500`。最新候選的 A3 與合併 A1–A3 驗收尚待執行，先前 A1、A2 PASS 和 A3 prompt 中斷的證據見 `139783D4`。原始紀錄已存至 `/private/tmp/kawai-focus-diagnostics.ek2caZ`。浮動面板試驗已結束，該試驗在 `KawaiMenu.swift` 的未提交改動已還原，桌面操作權已交回 PM。
