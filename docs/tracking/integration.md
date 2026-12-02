# 整合驗收

## 2026-12-02 視窗互動與復原

三批程式已整合。9476677 包含分隔線回播與非同步保存的整合調整。完整 `scripts/test.sh --jobs 3` 通過 80 項（7＋8＋9＋56）；`scripts/build-app.sh` 完成，`codesign --verify --deep --strict` 通過。各批 revision、樣本數、原始延遲與測量方法見[本輪 devlog](devlog/2026-12-02-window-interaction.md)。

| 驗收入口 | 結果 | 範圍與待驗 |
|---|---|---|
| R8 對話框 AX 回播 | PASS | 普通與背景目標、sheet、dialog／system dialog subrole、modal 與普通子視窗。 |
| R1–R3 Safari 實機／協調器 | PASS（定向） | 同一個 Safari 程序的 A、B 文件分屬不同群組；A→B→A 三次驗證群組、實際鍵盤焦點、目標文字與另一欄位的內容。另一輪在 A 開啟原生 prompt 後要求叫回 B，prompt 與群組 A 均保留。 |
| R9 真實視窗／協調器 | PASS | 同程序四窗分兩組，左右與上下面板在回切及解除最小化後均讀回預期窗框。相同配置在第二個實體桌面的操作尚待驗收。 |
| R10 讀取計數、真實 AX 與預覽面板 | PASS | 公開模式單次列舉；1、10、30 窗各取樣 30 次。30 窗末項命中 p95 由 1034.69 降至 29.83 ms。受控拖曳到實際面板可見的 p95 仍約 520 ms。 |
| R11 寫入回播與 AppKit 終止 | PASS | 合併、序列順序、寫入錯誤與重試／放棄均經回播；真實 AppKit 正常退出後，另開程序確認最近順序與刪組結果。失敗警示對話框的人工操作待驗。 |
| R12 AppKit 選單 fixture | PASS | 已驗證來源走訪、標籤與動作；50 組建構 p95 由 7.984 降至 7.806 ms。 |
| Finder-host A1／A2／A3／A5 | NOT_RUN | 最終打包版由 Finder 啟動，單一顯示器、桌面已解鎖、驅動具 AX 與送事件權限。將 Finder 帶到前景並顯露選單列後，目標 PID 49551 仍回報 AXExtrasMenuBar −25212。驗收工具在建立群組前停止，cleanup PASS。 |

補驗方式：讓 Finder 啟動的隔離副本在選單列可見並確認其 AX 權限，再依[實機指南](../guides/acceptance.md#十二月增量驗收)執行受阻案例。使用工具列印的 `cowwai-acceptance --finder-host` 命令；D3 三窗分隔線、D4 正常／失敗退出與 D5 重開選單依十二月案例另測。

## 2026-11-29 視窗審查修正

| 項目 | 結果 |
|---|---|
| Wave 1 整合 | PASS。整合點 `bc792ce` 的復原與狀態列名稱 12/12。 |
| 最終整合 | PASS。整合點 `1bbe932` 完整套件 58/58，release 建置、嚴格簽章檢查及隔離 driver 準備均成功。 |
| Finder A1／A2／A3 | NOT_RUN。執行 `cowwai-acceptance --finder-host --groups-only`，run `3AC37EF1`、macOS 27.2.1、AX=true、postEvents=true。桌面鎖定，建立 fixture 前退出 2，cleanup PASS。 |
| A7 改名後接續輸入 | 命名交還焦點定向測試 PASS。兩個 Safari 文件實機 NOT_RUN，待解鎖桌面。 |
| A6a 雙組接回窗框 | 部分寫入及拔插回播 PASS。實體拔插 NOT_RUN，此機只偵測到內建 Retina 顯示器。 |

[逐項證據與重跑指令](devlog/2026-11-29-window-review.md) · [實機讀值與操作](../guides/acceptance.md)

## 2026-11-29 群組回饋與復原

由本機 develop `9adf973` 開始。Wave 1 整合點 `acc0ac5` 的名稱回饋與雙組拔插回播共 6 項通過。Wave 2 整合點 `c43413d` 合併刪除群組與焦點確認；最後以同一版本執行完整驗證。

| 驗證 | 結果 |
|---|---|
| 完整套件、release 與簽章 | PASS。scripts/test.sh 共 43/43（7＋8＋9＋19），scripts/build-app.sh 與 codesign --verify --deep --strict 通過。隔離驗收工具準備成功。 |
| T8／T9 群組名稱與焦點 | 回播 PASS。同程序的 B 文件切換受阻時保留 A；再次明確選 B 可帶起該組。快速回切、過期回報、對話框及改名有定向測試。[焦點修正與重現](devlog/group-focus.md) |
| A7 刪除與重啟 | 協調器與儲存測試 PASS，包括清除目前組、處理未完成切換及寫入失敗後重啟。Finder 實機 NOT_RUN。 |
| A1–A3、A2a、A3a、A7 實機 | 最終 Finder driver run `09CED383`。macOS 27.2.1、1 台顯示器、AX=true、postEvents=true，桌面鎖定，A1–A3 在建立 fixture 前退出 2，cleanup PASS。A2a、A3a、A7 缺實機操作與讀值。 |
| T10／A6a 復原 | 兩種回播 PASS，包括拔除前遺漏一次已綁定視窗。實體 A6a NOT_RUN，system_profiler 只有內建 Retina 顯示器。[窗框與重現方式](devlog/2026-11-29-t10-group-recovery.md) |
| T7 專用選窗評估 | 常用安裝位置未找到 BetterStage；本輪欠缺雙產品實機對照，保留選窗介面決策。[逐入口證據與重跑步驟](devlog/group-entry.md) |

PM 留存測試、建置、實機與 T7/T9 診斷日誌於本機暫存目錄 `/private/tmp/cowwai-group-feedback-evidence`。後續 QA 在解鎖桌面依[驗收指南](../guides/acceptance.md)重做雙 Safari 與 A7；有延伸顯示器時補 A6a。

## 本輪原生狀態列驗收

產品基線 `c0d2731`，交接提交 `633a3ed`。Apple M1、macOS 27.2.1（26B131）、Swift 6.4.2，一台內建 Retina LCD（2560 × 1600）、獨立空間關閉。IORegistry 回報桌面鎖定，System Profiler 顯示內建螢幕睡眠。

| 案例與入口 | 結果及證據 |
|---|---|
| Finder 開啟、再次開啟與右上角狀態項目 | NOT_RUN。隔離副本位於 `$TMPDIR/kawai-acceptance-build.a8zKhn/Kawai Acceptance.app`，識別碼 `local.kawai.WindowManager.Acceptance`，ad hoc 嚴格簽章驗證 PASS。Finder 啟動的 app AX 權限待驗。 |
| 新版 A1、A2、A3 | NOT_RUN。`kawai-acceptance --groups-only`，run `2C7C2C5F`，driver 回報 AX=true、postEvents=true，於解鎖檢查結束（退出碼 2），cleanup PASS。未建立 Safari 測試窗、未操作既有窗。成員移除再加入、點選及雙向快捷鍵輸入、Dock／⌘Tab、快速回切與提示框送出均待實測。 |
| 新版 A4、A5 | NOT_RUN。鎖定期間無法操作兩個桌面、重排或原生拖曳。 |
| A5 跨螢幕、A6 拔插接回 | NOT_RUN。`system_profiler SPDisplaysDataType` 只列一台內建螢幕。 |
| 合成回播 | PASS。上述隔離 driver 的 `--replay-focus` 回報 `PASS focus editor readback`。 |
| 舊入口、直接協調器、舊系統 | 本輪未重跑。歷史結果列於下方。macOS 13、Swift 5.9 仍為 NOT_RUN。 |

### 合回兩個 wave 後

整合版本 `29a64c9`。Wave 1 提交 `9045cf6` 補上 Finder 交接模式與既有 Safari 視窗 ID 核對；Wave 2 提交 `1f5f82b` 更新原生桌面配置叫回、AppKit 先於 Safari 的拖離驗收。兩個 worker 分別使用 t1k、t1m，全程由 PM 持有桌面操作權。[Wave 1 重現與定向驗證](devlog/native-focus.md) · [Wave 2 變更與離線驗證](devlog/native-spaces.md)

| 整合版入口 | 結果 |
|---|---|
| `$TMPDIR/kawai-acceptance-build.R3LpTl/kawai-acceptance --finder-host --groups-only` | `E070CF1F`，A1–A3 NOT_RUN。於等待 Finder 啟動之前停在桌面鎖定檢查；cleanup PASS。 |
| `$TMPDIR/kawai-wave2.vmX6jC/kawai-wave2 --gui-lease a4` | `AC31B6DF`，A4 兩桌配置、往返、重排 NOT_RUN，cleanup PASS。 |
| 同一 Wave 2 driver，`--gui-lease a5-drag-away` | `BF98CEE2`，AppKit／Safari 拖離 NOT_RUN，cleanup PASS。 |

三次均退出 2，driver AX 與 postEvents 皆為 true，前置檢查期間未新增或關閉 Safari 視窗。實作修改限於驗收工具。最終 `scripts/test.sh` 通過 35/35（7＋8＋9＋11），`scripts/build-app.sh` 與 `codesign --verify --deep --strict .build/Kawai.app` 均退出 0；兩個 wave 的準備腳本均已從整合來源重新編譯、簽署成功。

## 純狀態列版交付

Kawai 使用 macOS 原生狀態項目，從右上方的分割視窗圖示開啟群組、排列及退出指令。App bundle 設定 `LSUIElement=true`，啟動採用 accessory policy。

| 驗收層級 | 結果 |
|---|---|
| 實際 app 啟動、再次開啟 | PASS。隔離簽署版啟動與再次開啟均為 PID 66870、accessory policy、零個 AX app 視窗，Dock 未見其 bundle。清理 PASS。 |
| 實際狀態列選單與 A1–A3 | NOT_RUN。前景為登入視窗，系統未提供該程序的 AX 狀態項目。01743C4B 的 driver 判定桌面已鎖定並停止。需解鎖後從實際狀態項目驗證移除／重加、雙向快捷鍵與 Safari 提示框輸入。 |
| 舊入口的實際 app | 139783D4 的 A1、A2 完整 PASS。A3 的 Dock、⌘Tab、快速切換 PASS，群組快捷鍵打斷 Safari 提示框 FAIL。修正 `4d54cc6` 通過定向回歸；修正後原生提示框的操作仍待確認。A4、A5、A6 的子案例見下方桌面驗收表。 |
| 直接協調器 | 沿用上一輪證據。A1、A2 PASS；A3 只確認 Dock 啟用，⌘Tab 前置焦點逾時。 |
| 合成與環境覆蓋 | 回播涵蓋已選群組內的伴隨視窗、附屬對話框、分割與顯示器拓撲。主機為 macOS 27.2.1 / Swift 6.4.2。macOS 13 實機及 Swift 5.9 編譯器 NOT_RUN。 |

最終整合已執行 `scripts/test.sh`，四個測試執行單元共 35 項通過（7＋8＋9＋11）。`scripts/build-app.sh` 的 release bundle 通過 `codesign --verify --deep --strict`，已確認 `LSUIElement=true` 及打包圖示與來源一致。[狀態列啟動、再次開啟與測試紀錄](devlog/2026-11-28-status-item.md)

## 交接基線 6bdb3fc

環境為 arm64、macOS 27.2.1、Swift 6.4.2、一台顯示器。以 Swift 5 語言模式編譯，部署目標 macOS 13。此輪未在 macOS 13 或 Swift 5.9 編譯器重測。

| 案例 | 實機結果 |
|---|---|
| A1 同 app 分組 | 協調器直接操作兩個 Safari 視窗及兩個 AppKit 伴隨視窗，新增、移除、輸入及重新加入通過。浮動面板可建立兩組各兩窗，但從面板移除後人數仍為二，端到端失敗。 |
| A2 切組 | 從實際 app 點 Safari B、再點 Safari A，兩次均收到正確輸入、伴隨視窗順序翻轉且四窗位置不變。全域快捷鍵切至 B 後通過視窗焦點與伴隨順序檢查，但文字輸入比對逾時。在直接執行協調器並派送 AppKit 事件的實機測試中，雙向快捷鍵、輸入、順序與位置全部通過。 |
| A3 啟用、快速切換、對話框 | 切到 B 的伴隨視窗後，未觀察到預期的 B 群組狀態。此輪未完成後續 Dock、Command-Tab、快速切換及對話框的全程 GUI 驗收。直接執行協調器時，Dock 啟用 Safari 且沒有視窗事件，原群組正確保留；接著準備 Command-Tab 時，伴隨視窗焦點逾時。模型回播涵蓋快速切換及對話框。 |
| A4 各桌面保存配置 | 同一組在兩個原生桌面分別套用左右 60/40 與上下均分，往返三次保持兩組矩形。桌面重排僅有合成驗證。 |
| A5 並排 | 左右半屏的共用邊界、兩窗輸入與回復原框均通過。其餘排列與尺寸限制由幾何測試覆蓋，跨顯示器操作待實機驗證。 |
| A6 復原 | 重啟工具及視窗程序後，兩個文件視窗自動重新綁定並恢復比例。兩個同名無文件識別視窗留待指定。顯示器拓撲有合成測試，本機無第二台顯示器可驗拔插。 |

Swift 整合測試共 29 項通過，含核心 8、排列 7、復原 8、應用整合 6。建置所得 app 通過 ad hoc 簽章驗證。GUI 使用終端機直接啟動隔離副本；Finder 啟動的副本仍回報缺少輔助使用權限。測試工具已確認清除本輪建立的視窗。

下一輪應先重現浮動面板移除操作與快捷鍵後文字輸入，再驗證伴隨視窗啟用後的群組選取。完整 A1–A3 仍是日用版的驗收條件。[GUI 重現方式](../../Tools/Acceptance/README.md) · [桌面與重啟實測](devlog/host-ax-probe.md)

## 本輪重現與隔離環境

macOS 27.2.1（26B131）、arm64、Swift 6.4.2。實際 app 使用同一個 Safari 程序的兩個文件窗及同一個 AppKit 程序的兩個伴隨窗。單一內建顯示器，工作區 1440 × 870，各顯示器獨立空間關閉。

| 路徑 | 本輪觀察 |
|---|---|
| 原版 Kawai / terminal-host | 修正測試頁導航後，DD2FAFFA 成功建立兩組各兩窗。A1 移除後 B 仍為二；A2 點選雙向 PASS，快捷鍵至 B 後文字逾時；A3 在 Companion B 焦點逾時。清理 PASS。 |
| Finder 啟動相同隔離副本 | AB8A0645 由 Finder 選取副本後按 ⌘O。已核對程序路徑與 bundle ID，app 選單顯示需要輔助使用權限。Finder 路徑的移窗 NOT_RUN。從終端機直接啟動同一份副本可操作 fixtures。簽章、路徑與人工授權步驟見[主機紀錄](devlog/wave-host.md)。 |
| 第一版整合 / terminal-host | 5FAE7B01 使用命令列座標點擊，桌面識別未啟用，三案 NOT_RUN。A38051A6 改用原 AXPress 後，A3 的 Dock、⌘Tab、快速回切與回切後輸入 PASS，對話框未開啟；A1 仍為兩窗；A2 的 keyB 未進入任一欄位。兩輪清理 PASS。 |
| 直接協調器 | 本輪未重跑。交接時的 A1、A2 PASS，以及 A3 的 Dock 通過與 ⌘Tab 準備逾時，詳見上表。 |

A1 的診斷版確認浮動面板收到 Safari B 的視窗 ID。AppKit 還在追蹤已開啟的選單時，AXPress 已返回，但移除回呼尚未執行。回呼執行後人數確實從二降為一。驗收工具現在確認選單已關閉再重開讀值。[面板命令與實機證據](devlog/2026-11-28-wave-panel.md)

A2 的時間線顯示，測試工具插入的選單檢查會改變系統鍵盤焦點。把選單檢查移出連續的切換／輸入操作，並在鍵盤輸入前核對系統焦點後，139783D4 的點選、快捷鍵雙向切換、目標文字、另一欄未變及四窗位置均 PASS。同輪 A1 完整 PASS。A3 的 Dock、⌘Tab、快速 A→B→A 通過；辨識到 Safari A 的提示框後按 B 快捷鍵，Safari B 確實取得焦點，重現產品缺陷。[焦點時間線與對話框回歸](devlog/2026-11-28-wave-focus.md)

### 桌面、並排與復原

| 子案例 | 實際 app 結果 |
|---|---|
| A4 兩個桌面與重排 | FAIL。Space 4 左右 60/40 的實際寬度為 864、576。切到 Space 1 後找不到 Kawai 指令入口，未完成上下分割。重排 NOT_RUN，Mission Control 未提供可辨識的縮圖，局部截圖亦不可用。退出後核對原順序為 4、1，當前桌面為 4。 |
| A5 邊、角與還原 | PASS。Safari 的左半屏與左上角預覽、落點及原框還原均通過。 |
| A5 拖離 | FAIL。放開前預覽已消失，但等待視窗以原尺寸移動逾時。重測在取得 Safari fixture 的 Quartz 視窗 ID 時受阻。 |
| A5 分隔線 | PASS。由 50/50 調為 60/40，兩個 Safari 文件窗可輸入。切至另一組後刻意改動矩形，回切後恢復 864、576 的寬度與正確焦點。 |
| A5 跨螢幕、A6 實體拔插 | NOT_RUN，主機只連接內建螢幕。A6 的重啟、唯一識別與歧義處理沿用交接紀錄。 |

A5 完整測試的 fixture 清理通過。最後的拖離專項重測沒有留下帶本輪標記的 Safari 視窗或測試程序，但 Safari AX 清單由兩窗變一窗，無法確認兩個測試前視窗都仍存在。其後的唯讀查核仍可見 Safari 視窗 2088。[Wave 2 環境、實際矩形與重跑方式](devlog/wave-qa.md)
