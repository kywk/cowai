# 2026-11-28 A1 浮動面板移除

## 基線

- 交接基線 `6bdb3fc` 與工作分支起點 `495c8f5` 的 `Sources/KawaiApp` 和 `Tools/Acceptance` 內容相同。先前實機的 `groups6.log`、`groups9.log` 都完成兩組各兩窗，執行「將目前視窗移出群組」後仍顯示 A (2)、B (2)。`pumped.log` 直接執行協調器，同一 Safari 程序的兩個文件窗分屬不同組，移出 B、輸入並重新加入均通過。
- 新基線使用 macOS 27.2.1、單螢幕與已授權終端機。`terminal-host.log`、`terminal-host-retry.log` 均在 Safari 網址欄逾時，A1 為 NOT_RUN。修正 fixture 網址輸入後，原版 app 的 `terminal-host-fixed.log`（DD2FAFFA）進入 A1。Safari A、B 共用 PID 32816，視窗 ID 分別為 1094、1098。送出移除命令後仍顯示 A (2)、B (2)，A1 為 FAIL，清理通過。舊、新基線的原始紀錄分別在 `/private/tmp/kawai-qa/` 與 `/private/tmp/kawai-wave-host-baseline.RV3IZX/`。

## 回播與修正

執行 `Tools/Acceptance/test-menu.sh`。測試使用實際 `GroupMenu` 命令和 `GroupSwitchModel`，放入同一 PID 下的 Safari A、Safari B 和兩個伴隨視窗，並用模擬輸入重播 AX 操作返回但未送出命令的情況。修正前是 `FAIL Expected A (2), B (1) after removing Safari B. Observed ["Acceptance A (2)", "Acceptance B (2)"]`。

`KawaiMenu` 點擊有可用座標的命令列，缺少座標時使用 AXPress。定向測試確認實際選單命令收到 Safari B 的視窗 ID，重建選單後顯示 A (2)、B (1)，B 只保留伴隨視窗，而且 Safari B 的移除命令已停用。AX 回退測試也通過。此回播確認命令傳送失敗能產生舊症狀，舊實機紀錄中的 AX 回傳與命令傳送仍待實機確認。

套件測試 29 項通過。驗收工具用 Swift 6.4.2 編譯為 macOS 13 部署目標，`--help` 執行成功。實機工具新增 A1 的目標 PID、視窗 ID 及重開選單的人數紀錄，並記錄命令沒有可用座標時的 AXPress 回退。

## 實機驗收

PM 整合 Safari fixture 和本分支後，以 release app 執行 `kawai-acceptance --terminal-host --groups-only`。由浮動面板移出 Safari B，核對 A (2)、B (1)。切至 A 後回到原 Safari B 輸入，確認 A 維持選取且 B 的伴隨視窗未被帶起，再重新加入並核對 A (2)、B (2)。
