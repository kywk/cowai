# 分工任務

各項實作已合併至整合分支。Herdr 工作編號可用於查閱各 worker 的交付紀錄。

| Wave | 任務 | Herdr | 已交付 |
|---|---|---|---|
| 1 | T1 焦點 | t14 | AX 視窗觀察、預期事件辨認及重播 |
| 1 | T2 桌面 | t16 | 公開通知、實驗性 SkyLight 識別與降級 |
| 1 | T3 模型 | t15 | 群組、分割樹、切換取消及焦點回復 |
| 2 | T4 排列 | t17 | 排列幾何、邊緣吸附、快捷鍵及還原 |
| 2–3 | T5 整合 | t18 | 選單、群組編輯、配置套用及 AX 執行 |
| 2–3 | T6 復原 | t19、t1c | 儲存、重新綁定、顯示器變動與操作介面 |
| 3 | GUI 驗收 | t1b | 同程序 Safari 與 AppKit 測試工具 |

[驗收結果與待辦](../tracking/integration.md)

[下一輪 PM 交接任務與啟動 prompt](pm-handoff.md)

## 本輪實機整合

| Wave | Herdr worker（GPT-6.2-Sol max） | 負責範圍 | 驗收 |
|---|---|---|---|
| 1 | t1f cowwai-panel · task/panel | 面板命令、CowwaiMenu 與 A1 定向測試 | 兩組各兩窗，移除 B 後剩一窗，原窗可輸入，再加入恢復兩窗 |
| 1 | t1g cowwai-focus · task/focus | A2/A3 共用協調器、焦點觀測及定向測試 | 雙向快捷鍵、輸入、四窗位置、伴隨視窗、啟用與對話框 |
| 1 | t1h cowwai-host · task/host | 唯一桌面操作者，prepare.sh 與 wave-host 實驗紀錄 | 實際 app 基線及 Finder／terminal-host 的 AX 結果 |
| 2 | t1j cowwai-native-qa · task/native-qa | Wave 1 釋放桌面後操作，Tools/Acceptance/Wave2 與 wave-qa 實驗紀錄 | A4 重排、A5 拖曳與分隔線、A5/A6 第二螢幕子案例 |
| 整合 | t1f cowwai-panel · task/panel | 依最新需求改為 macOS 狀態列工具，移除浮動面板；PM 更新規格、驗收表 | 由狀態項目開啟命令、啟動與再開啟不產生面板，保留原有群組與排列功能 |

## 原生狀態列驗收（633a3ed）

| Worker | 分支與檔案 | 驗收條件 |
|---|---|---|
| t1k · GPT-6.2-sol max | task/native-focus · 焦點協調器、Tools/Acceptance 的 Wave 1 driver 與 SafariFixtures、devlog/native-focus.md | A1 成員、A2 雙向輸入與窗框、A3 提示框按另一組快捷鍵仍可輸入送出。核對既有 Safari 身分。 |
| t1m · GPT-6.2-sol max | task/native-spaces · Tools/Acceptance/Wave2、devlog/native-spaces.md | A4 兩桌面配置、三次往返及重排還原，A5 AppKit 與 Safari 原生拖離，外接可用時合驗 A5/A6。 |
| PM | feature/status-item-acceptance · 派工、整合與驗收紀錄 | 單一桌面操作權；核對 Finder 狀態項目、各 wave、套件測試、建置與簽章。 |

## 群組辨識與復原增量任務

本輪由 Herdr 管理 GPT-6.2-Sol（max）worker。實機測試共用一個桌面操作時段，同時只由一人操作。

| 任務 | 負責角色與修改範圍 | 前置與交付 |
|---|---|---|
| T7 入口對照 | 實機 QA；Tools/Acceptance、docs/tracking/devlog | 先完成 A1 fixture；交付逐入口事件、選中視窗、伴隨窗與文字落點。記錄兩產品版本與啟動方式，標明專用切換器可用性。 |
| T8 群組名稱 | App 整合；Sources/CowwaiApp 與對應測試 | 依 R7 更新既有狀態項目。交付名稱同步及空狀態測試，與 QA 合驗 A7。 |
| T9 焦點回歸 | 焦點協調；CowwaiFocus、CowwaiCore 與對應測試 | 依 T7 的 cowwai 事件建立回播；只在重現 R2／R3 偏差時修正。交付快速回切與對話框結果，搭配 T8 核對 A2a、A3a。 |
| T10 顯示器復原 | 復原；CowwaiRecovery 與對應測試 | 可與 T8 平行。交付 R6 雙組拔插回播與窗框預期值，由實機 QA 接手 A6a。 |
| T11 整合 | PM 與實機 QA；docs/tracking/integration.md、devlog | 整合 T8–T10，執行套件測試、app 打包與受影響實機案例。逐項記錄 PASS／FAIL／NOT_RUN、重現步驟及下一位負責角色；依 T7 提出選窗介面決策。 |

Wave 1 已認領：T7 由 t1q（task/group-entry）負責，T8 由 t1r（task/group-name）負責，T10 由 t1s（task/group-recovery）負責。T7 持有本輪唯一桌面操作時段。

Wave 2 自 `acc0ac5` 分工：T9 由 t1t（task/group-focus）檢查未完成切換後的明確焦點；A7 刪除入口由 t1v（task/group-delete）補齊，涵蓋成員保留、快捷鍵及重啟資料。T11 由 PM 負責最終合併、測試及證據彙整。

交付狀態：T7 已交付基線及阻塞紀錄，雙產品對照待實機。T8、T9 和 A7 刪除入口已整合並通過回播；Finder 實機待驗。T10 已修復漏採樣並通過兩種回播；實體拔插待驗。T11 完成套件、建置與簽章驗證，實機缺口及接手條件見[整合驗收](../tracking/integration.md)。

## 視窗行為與效能審查後續

整合分支 `feature/window-review` 自 develop `bfb6858` 分出。Herdr worker 使用 GPT-6.2-sol、max，各自持有獨立 worktree。PM 負責實機桌面與最終整合。

| Wave | Herdr | 分工 |
|---|---|---|
| 1 | t1z · frames | R6 接回顯示器後核對實際窗框，處理部分寫入及尺寸限制。 |
| 1 | t1y · switching | 移除依成員數累加的固定等待，保留切換期間的焦點與取消檢查。 |
| 1 | t1x · census | 選單使用最近一次盤點，依復原狀態調整閒置掃描頻率。 |
| 1 | t1w · naming | 命名視窗關閉後確認輸入焦點能安全交回原文件。 |
| 2 | t20 · identity | 在整合後的切組與復原路徑共用同程序觀測，回收不再使用的焦點紀錄。 |

## 十二月工作認領

本輪使用的整合分支為 `feature/window-interaction-recovery`。認領者在本表填入姓名或 worker、worktree 與起始 revision。共用檔案依下表的函式範圍整合。

| 任務 | 批次／責任範圍 | 實作與交接產物 | 狀態 |
|---|---|---|---|
| D1 | 一／焦點 | WindowOperations.hasDialog、WindowDialogTests；直接子視窗矩陣與 Finder 焦點讀值 | t4q · /private/tmp/cowwai-dec-d1 · 03ac011 · 已整合 ab0b394 |
| D2 | 一／拖曳辨識 | VisibleWindows.window(at:)、PublicWindowRead、對應測試；AX 呼叫計數及拖曳耗時 | t4r · /private/tmp/cowwai-dec-d2 · 03ac011 · 已整合 a995cd5 |
| D3 | 二／配置 | GroupLayoutGeometry、Coordinator 的 Layout 與 RecoveryLayout、必要的 Tiling 拖曳提交；三窗局部更新回播與前後窗框 | t4s · /private/tmp/cowwai-dec-d3 · 36c0849 · 已整合 a1e98b4 |
| D4 | 三／復原 | CoordinatorRecovery、RecoveryStore、焦點更新與 CowwaiMenuApp 終止流程；可控制的 writer 測試與退出／重啟結果 | t4t · /private/tmp/cowwai-dec-d4 · 36c0849 · 已整合 85e1259 |
| D5 | 三／選單 | CowwaiMenuApp 選單建構與 addRecoveryMenu；快捷鍵及重名候選行為比對與建構耗時 | t4v · /private/tmp/cowwai-dec-d5 · 36c0849 · 已整合 c955a67 |
| D6 | 每批／整合者 | 接收各任務、依指南安排單一實機操作時段，逐批更新整合驗收、記錄缺口與下一批基線 | PM · 三批整合完成，實機結果見整合驗收 |

本輪開工入口見[實作計畫](implementation-plan.md#十二月分批交付)及[驗收指南](../guides/acceptance.md#十二月增量驗收)。
