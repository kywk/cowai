# 2026-11-28 A1 浮動面板移除

本紀錄保留舊版浮動面板的實測結果。本輪選單列入口另見[狀態項目驗證](2026-11-28-status-item.md)。

## 基線

- 交接基線 `6bdb3fc` 與工作分支起點 `495c8f5` 的 `Sources/KawaiApp` 和 `Tools/Acceptance` 內容相同。先前實機的 `groups6.log`、`groups9.log` 都完成兩組各兩窗，執行「將目前視窗移出群組」後仍顯示 A (2)、B (2)。`pumped.log` 直接執行協調器，同一 Safari 程序的兩個文件窗分屬不同組，移出 B、輸入並重新加入均通過。
- 新基線使用 macOS 27.2.1、單螢幕與已授權終端機。`terminal-host.log`、`terminal-host-retry.log` 均在 Safari 網址欄逾時，A1 為 NOT_RUN。修正 fixture 網址輸入後，原版 app 的 `terminal-host-fixed.log`（DD2FAFFA）進入 A1。Safari A、B 共用 PID 32816，視窗 ID 分別為 1094、1098。送出移除命令後仍顯示 A (2)、B (2)，A1 為 FAIL，清理通過。舊、新基線的原始紀錄分別在 `/private/tmp/kawai-qa/` 與 `/private/tmp/kawai-wave-host-baseline.RV3IZX/`。

## 首次回播與實機回歸

`87e1c51` 的合成測試重現 AXPress 回傳後成員數仍為二，據此改用命令列座標點擊。整合實機 `/tmp/kawai-pm-wave1-run1.log`（5FAE7B01）顯示此變更使「實驗性原生桌面識別」未能啟用，A1–A3 均為 NOT_RUN。沿用同一隔離 release app 並恢復 AXPress 後，`/tmp/kawai-panel-wave1-ax.log`（A38051A6）通過設定，A1 重現 A (2)、B (2)。

## 實際命令與選單追蹤

- `/tmp/kawai-panel-wave1-trace.log`（3D47EFB2）確認浮動面板的移除項目可命中，AXPress 回傳 0。Safari B（PID 32816，Quartz ID 1313）的 AX 矩形為 `(187, 204, 734, 626)`。工具在選單仍追蹤時讀到舊成員數，回報 FAIL 後 app 才收到同一扇 Safari B 的命令，實際成員數為 A (2)、B (1)。
- `/tmp/kawai-panel-wave1-entry-dismiss.log`（212CAA10）顯示 AXCancel 回傳 0 後移除項目仍可命中。點浮動面板的指令按鈕結束選單追蹤，app 完成移除，重開確認 A (2)、B (1)。同次 A3 的 Safari 提示未完成，隨後阻塞 A1 對 Safari A 的點擊。

`KawaiMenu` 以 AXPress 執行指令，透過 AX 命中確認選單確實顯示。每次操作後等選單結束追蹤，AXCancel 後仍顯示時以選單入口結束追蹤。驗收工具增加 `--a1-only` 並先執行 A1，再執行 A2 與 A3，以隔離提示視窗對其他案例的影響。

## 實機驗收

`/tmp/kawai-panel-wave1-a1.log`（BADD7D1E）用 `kawai-acceptance --terminal-host --a1-only` 定向驗證。Safari A（Quartz ID 1715）與 Safari B（Quartz ID 1720）同為 PID 32816。app 收到 Safari B 並將 B 由二減為一，重開選單確認人數。Safari B 只在自己的編輯欄收到 `unassigned`，A 維持選取及伴隨視窗順序。重新加入後兩組各有兩窗。A1 與清理均 PASS，退出碼 0。

`/tmp/kawai-panel-wave1-final.log`（139783D4）以原隔離 release app 與整合 `19a5614` 的工具執行 `--terminal-host --groups-only`。先執行 A1，再執行 A2、A3。

| 案例 | 結果 | 實際觀察 |
| --- | --- | --- |
| A1 | PASS | Safari A（1800）與 Safari B（1804）同為 PID 32816。移出 B 後選單顯示 A (2)、B (1)。Safari B 收到 `unassigned`，A 留在選取狀態，重新加入後恢復 A (2)、B (2)。 |
| A2 | PASS | 點選與群組快捷鍵皆雙向通過。四個記號各只出現在目標編輯欄，伴隨視窗依群組調整前後順序，四窗位置與尺寸保持。 |
| A3 | FAIL | Dock、Command-Tab 與快速 A→B→A 通過。找到並確認 Safari A 提示欄焦點後，送出 ⌃⌥2 使 Safari B 取得 AX 焦點，提示操作失敗。 |

套件測試 30 項與 `--replay-focus` 通過，原隔離 app 通過 `codesign --verify --strict`。整合 GUI 因 A3 退出碼為 1，清理 PASS。已將記錄交給 PM 與焦點負責人，歸還桌面供 Wave 2 使用。
