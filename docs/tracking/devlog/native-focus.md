# Wave 1 原生入口與焦點驗收

2026-11-28，`task/native-focus`，基線 `633a3ed`。離線環境為 arm64、macOS 27.2.1（26B131）、Swift 6.4.2。PM 的 `2C7C2C5F` 確認桌面鎖定，本輪操作限於工作樹及離線驗證。

## 缺口與修正

- **Safari 視窗身分。** 原工具用 `AXWindows` 差集認領新窗，直到導航及定位完成才辨識 Quartz ID。以同 PID、同框體、已存在的 ID 重播原框體比對，回傳既有視窗的 ID，重現認領條件缺少 WindowServer 基線。現在每次 ⌘N 後須確認新前景 AX 視窗、唯一符合框體的本程序 WindowServer ID，且兩種身分都在命令前及本輪已認領清單之外，才寫入測試頁網址。定位後核對 ID 維持。清理按原 AX 視窗及 ID 再核對框體，確認兩種身分均消失才記錄關閉。操作前後記錄 Safari PID、既有 AX 窗數及各桌面的 layer-zero ID，並核對原有身分均保留。
- **Finder 入口。** 基線 driver 對 `--finder-host --groups-only` 回傳 64，原先也會拒絕預先開啟的隔離 app。新增 `--finder-host`。前置檢查與隔離狀態重置完成後，driver 等候操作者在 Finder 開啟準備好的副本，只接手 bundle ID 與完整路徑相符的單一程序。初次開啟、再次開啟及狀態項目數量由操作者確認。選單檢查沿用該 PID 的原生狀態項目。
- **A2／A3 共用協調器。** 檢視切組、AX 視窗事件與對話框路徑。切組前及執行期間皆檢查前景對話框，顯式切組須讀回實際焦點才確認完成。本輪提交範圍為驗收工具及紀錄。Safari prompt 開啟後的實際快捷鍵與送出結果仍待實機驗證。[前次焦點紀錄](2026-11-28-wave-focus.md)

## 離線證據

| 檢查 | 結果 | 證據 |
| --- | --- | --- |
| Safari fixture 身分重播 | PASS | 修正前原框體判定使既有 ID 案例退出 1。修正後拒絕既有 ID 與同 PID 同框體歧義，接受唯一新 ID，退出 0。 |
| Wave 1 driver | PASS | 以 macOS 13.0 為部署目標編譯。`--help` 顯示 Finder 入口，同時指定 `--finder-host` 和 `--terminal-host` 回傳 64。 |
| 焦點輸入與狀態項目 | PASS | `--replay-focus` 通過目標／另一窗文字讀回。`StatusItemTests` 通過命中身分及座標檢查。 |
| Wave 2 共用 fixture | PASS | 用 Wave 2 準備腳本列出的來源做 macOS 13.0 目標型別檢查。 |
| 套件測試 | 基線 35/35 | PM 回報基線全套通過。工作樹的定向 `scripts/test.sh` 在 SwiftPM manifest `sandbox_apply` 階段受阻。 |

```sh
mkdir -p .build/native-focus/module-cache
target="$(uname -m)-apple-macosx13.0"
cache=.build/native-focus/module-cache
xcrun swiftc -target "$target" -module-cache-path "$cache" \
    Tools/Acceptance/NativeGUI.swift Tools/Acceptance/Tests/SafariFixtureIdentityTests.swift \
    -o .build/native-focus/safari-identity-tests
.build/native-focus/safari-identity-tests
xcrun swiftc -target "$target" -module-cache-path "$cache" \
    Tools/Acceptance/{Acceptance,KawaiMenu,NativeGUI,SafariFixtures}.swift \
    -o .build/native-focus/kawai-acceptance
.build/native-focus/kawai-acceptance --replay-focus
```

## 實機交接

| 案例 | 結果 | 租約後需取得的證據 |
| --- | --- | --- |
| Finder／狀態項目 | NOT_RUN | 核對準備副本的簽章、bundle ID、路徑與輔助使用權限。從 Finder 開啟及再次開啟，確認原 PID 的單一狀態項目可操作。 |
| A1／R1 | NOT_RUN | 移除、輸入及重新加入 Safari B 後，核對 A、B 成員數與選取。 |
| A2／R2 | NOT_RUN | 雙向點選與快捷鍵，各 marker 僅進目標欄位，伴隨窗前後順序正確，四窗保持框體。 |
| A3／R3 | NOT_RUN | Dock、⌘Tab 的 AX 事件與選取，快速 A→B→A，Safari A prompt 在 B 快捷鍵後仍可輸入並送出。 |
| Safari 清理 | NOT_RUN | 比對 `Safari baseline`、`Owned Safari`、`Closed owned` 與 `Safari preserved` 的 PID 和 ID。若兩種身分無法核對，保留現場及錯誤紀錄。 |

PM 核發租約且桌面解鎖後，用 `Tools/Acceptance/prepare.sh` 準備已建置的 app。完成 Finder 再開檢查後退出隔離副本，從可信任終端機執行腳本輸出的 driver 路徑並加 `--finder-host --groups-only`，在提示後從 Finder 開啟同一副本。保留 A1–A3、`FOCUS` 與清理結果。可用 `--finder-host --a3-only` 定向確認 prompt。 [驗收工具步驟](../../../Tools/Acceptance/README.md)
