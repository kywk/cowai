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
| 1 | t1f cowai-panel · task/panel | 面板命令、CowaiMenu 與 A1 定向測試 | 兩組各兩窗，移除 B 後剩一窗，原窗可輸入，再加入恢復兩窗 |
| 1 | t1g cowai-focus · task/focus | A2/A3 共用協調器、焦點觀測及定向測試 | 雙向快捷鍵、輸入、四窗位置、伴隨視窗、啟用與對話框 |
| 1 | t1h cowai-host · task/host | 唯一桌面操作者，prepare.sh 與 wave-host 實驗紀錄 | 實際 app 基線及 Finder／terminal-host 的 AX 結果 |
| 2 | t1j cowai-native-qa · task/native-qa | Wave 1 釋放桌面後操作，Tools/Acceptance/Wave2 與 wave-qa 實驗紀錄 | A4 重排、A5 拖曳與分隔線、A5/A6 第二螢幕子案例 |
| 整合 | t1f cowai-panel · task/panel | 依最新需求改為 macOS 狀態列工具，移除浮動面板；PM 更新規格、驗收表 | 由狀態項目開啟命令、啟動與再開啟不產生面板，保留原有群組與排列功能 |

## 原生狀態列驗收（633a3ed）

| Worker | 分支與檔案 | 驗收條件 |
|---|---|---|
| t1k · GPT-6.2-sol max | task/native-focus · 焦點協調器、Tools/Acceptance 的 Wave 1 driver 與 SafariFixtures、devlog/native-focus.md | A1 成員、A2 雙向輸入與窗框、A3 提示框按另一組快捷鍵仍可輸入送出。核對既有 Safari 身分。 |
| t1m · GPT-6.2-sol max | task/native-spaces · Tools/Acceptance/Wave2、devlog/native-spaces.md | A4 兩桌面配置、三次往返及重排還原，A5 AppKit 與 Safari 原生拖離，外接可用時合驗 A5/A6。 |
| PM | feature/status-item-acceptance · 派工、整合與驗收紀錄 | 單一桌面操作權；核對 Finder 狀態項目、各 wave、套件測試、建置與簽章。 |
