# Wave 1 實機基線

2026-11-28。Herdr `t1h`（`task/host`）依 PM 分工獨占 Wave 1 桌面。測試基線為 `495c8f5`，原始紀錄與隔離 app 保存在 `/private/tmp/kawai-wave-host-baseline.RV3IZX`。

## 重現步驟

在解鎖的 macOS 桌面開啟 Safari，以已取得 AX 與事件派送權限的終端機執行以下指令。沿用準備指令印出的路徑，以同一隔離 app 比對終端機與 Finder 的啟動結果。

```sh
scripts/build-app.sh
Tools/Acceptance/prepare.sh .build/Kawai.app
/path/to/prepared/kawai-acceptance --terminal-host --groups-only
```

完整基線只操作驗收工具建立的兩個同程序 Safari 視窗與兩個 AppKit 伴隨視窗。隔離 bundle ID 為 `local.kawai.WindowManager.Acceptance`。[驗收工具](../../../Tools/Acceptance/README.md) · [實機判準](../../guides/acceptance.md)

## 環境與隔離副本

Apple Silicon arm64、macOS 27.2.1（26B131）、Swift 6.4.2。單一顯示器，可用範圍 `(0, 30, 1440, 870)`，各顯示器有獨立 Spaces 為關閉。驗收工具在解鎖桌面回報 `AX=true`、`postEvents=true`。Release app 與 `kawai-acceptance-build.Hj5ssU/Kawai Acceptance.app` 均通過 `codesign --verify --strict`。隔離副本是 ad hoc 簽署，CDHash 為 `4fba2c55ec4b5293adf151649809d89141d89710`。

## 終端機啟動與 Safari 準備

- `terminal-host.log`（`9AC50227`）與 `terminal-host-retry.log`（`8EAF9EFA`）使用原始驗收工具。Kawai 選單通過 AX 檢查，兩個伴隨視窗可定位與調整大小。兩次在 Safari A 的網址欄比對逾時，A1–A3 均為 NOT_RUN。兩次清理 PASS，退出碼 2。
- `safari-only.log`（`EA5BBDB9`）只保留同一個 Safari 程序與單一驗收頁，成功載入並找到頁面控制項。`terminal-host-diagnostic.log`（`4047E68F`）重回完整啟動，確認新建窗仍在前景且擁有網址欄焦點，但合成輸入後網址欄仍是空字串。診斷僅讀取已擷取身分的測試窗。
- `SafariFixtures.swift` 改由 AX 寫入已確認歸屬的網址欄，送出 Return 前比對值、前景窗與焦點。載入後以本輪標記確認窗標題，並核對 WebArea URL。Safari 未提供 WebArea URL 時，以頁面標題或標頭確認。A1–A3 照原流程派送滑鼠、按鍵及文字事件。

## 實際 app 終端機基線

`terminal-host-fixed.log`（`DD2FAFFA`）。沿用同一個隔離 app 和 Companion.app，重編驗收工具。Safari 和伴隨視窗皆成功建立，Kawai 啟用實驗性桌面辨識。群組 A 和 B 各有一個 Safari 窗和一個伴隨視窗，選單起始成員數都是 2。

| 視窗 | PID | Quartz ID | AX 矩形 `(x, y, w, h)` |
| --- | ---: | ---: | --- |
| Safari A | 32816 | 1094 | `(36, 82, 734, 626)` |
| Safari B | 32816 | 1098 | `(187, 204, 734, 626)` |
| Companion A | 49370 | 1089 | `(979, 117, 374, 392)` |
| Companion B | 49370 | 1091 | `(1037, 282, 374, 392)` |

工具為保留獨立的切組結果，依 A2、A3、A1 順序執行。

| 案例 | 結果 | 實際觀察 |
| --- | --- | --- |
| A1／R1 | FAIL | 對取得焦點的 Safari B 執行「將目前視窗移出群組」，重開選單仍是 `Acceptance A (2)`、`Acceptance B (2)`。移出後的輸入與重新加入均為 NOT_RUN。 |
| A2／R2 | FAIL | 點 Safari B 再點 A，`clickB`、`clickA` 各自只進入目標編輯欄。伴隨視窗從前到後依序為 `[1091, 1089]`、`[1089, 1091]`，四窗位置及尺寸均保留。驗證 ⌃⌥2 已註冊後送出，Safari B 視窗、編輯欄焦點與 B 伴隨視窗順序檢查通過，`keyB` 與另一編輯欄的值比對逾時。回 A 的快捷鍵為 NOT_RUN。 |
| A3／R3 | FAIL | A→Companion B 的前置步驟在等待 B 視窗焦點時逾時。Dock、⌘Tab、快速 A→B→A、對話框均為 NOT_RUN。 |

本次退出碼 1，清理 PASS。驗收工具只依本輪擷取的 AX 身分關閉 Safari 測試窗，並依 bundle ID 與完整路徑結束隔離 app 及伴隨程序。

## Finder 啟動比對

`finder.log`（`AB8A0645`）。終端機基線清理後，用 Finder 的精確檔案選取開啟 `kawai-acceptance-build.Hj5ssU/Kawai Acceptance.app` 所在資料夾，再向 Finder（PID 668）送出 ⌘O。已確認新 Kawai 程序 PID 51031 的 bundle ID 與路徑吻合，使用與終端機測試相同的簽署副本。可在 Finder 選取同一檔案並按 ⌘O 重現，再讀取 Kawai 指令選單。

| 啟動方式 | Kawai 選單觀察 | AX 操作 |
| --- | --- | --- |
| 終端機啟動 bundle 內的執行檔 | 選單通過 AX 檢查，群組命令可執行。 | 完成 A1–A3 基線，結果如上。 |
| Finder 選取 bundle 並按 ⌘O | 選單顯示「開啟輔助使用權限…」。 | NOT_RUN。需由主機操作者授予這個路徑的隔離副本輔助使用權限，再從 Finder 重開並驗證測試窗操作。 |

Finder 檢查退出碼 2，清理 PASS。清理時結束了 PID 51031 並關閉這次開啟的 Finder 視窗，測試期間沿用既有權限設定。`finder-reveal.log` 保留第一次只在 Finder 顯示資料夾、未確認選取而停止的嘗試，該次也已關閉資料夾視窗。

基線路徑、A1–A3 結果及 Finder 結果已通知 PM `t1d`。Wave 1 桌面租約在 Finder 清理後釋放。後續由分工負責人比對 A1 移除命令收到的視窗，以及 A2 快捷鍵文字與 A3 伴隨視窗的 AX 焦點時間線。
