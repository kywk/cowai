# cowwai 下一輪 PM 交接

**目前開工批次（2026-12-02）**　以 main 的 1580c3e 為審查基線，先認領 D1、D2，從實際開工 revision 取得基線讀值。分工、依賴與驗收分別見[任務表](tasks.md#十二月工作認領)、[分批計畫](implementation-plan.md#十二月分批交付)與[實機指南](../guides/acceptance.md#十二月增量驗收)。以下保留先前輪次的交接紀錄。

產品基線為本機 `develop` 的 `c0d2731`。cowwai 已改為 macOS 原生狀態列工具（`2214de7`），柯基圖示與打包腳本已提交（`ef13580`）。前輪已清理 feature、任務分支及 worktree。接手時重新核對 HEAD、工作樹與 worktree，保留後續使用者變更。

**第一個交付目標是從解鎖桌面的 Finder 啟動 cowwai，點開真正的狀態列圖示，完成 A1–A3。** 上輪完整套件測試 35/35、release 建置與嚴格簽章驗證通過。純狀態列版啟動及再次開啟均維持同一程序，沒有 Dock 圖示或常駐視窗；當時桌面鎖定，狀態選單與 A1–A3 記為 NOT_RUN。[整合紀錄](../tracking/integration.md) · [狀態列實測](../tracking/devlog/2026-11-28-status-item.md)

## 派工與結案條件

| 順序 | 既有證據與待辦 | 下一輪結案條件 |
|---|---|---|
| Wave 1・Finder 與狀態列 | Finder 啟動的隔離副本曾缺少輔助使用權限；已授權終端機是另一種啟動環境。 | 在解鎖桌面從 Finder 開啟準備好的副本，核對路徑、bundle ID、簽章、AX 權限及狀態圖示。從該圖示操作測試窗，再次開啟仍只有一個入口。若只在終端機通過，分開記錄。 |
| Wave 1・A1 成員 | 舊面板曾讀到尚未關閉的選單；修正驗收時序後，移除、輸入及重新加入已在舊入口通過。 | 從狀態選單把同程序的 Safari A、B 分到兩組，各配一個伴隨窗。移除 B 後該組剩一窗，原 Safari B 可輸入且 A 保持選取；重新加入後 B 回到兩窗。 |
| Wave 1・A2/A3 焦點 | 舊入口雙向快捷鍵、Dock、⌘Tab 與快速回切通過。Safari A 提示框曾被 B 快捷鍵打斷；產品修正 `4d54cc6` 已通過回歸測試，仍缺修正後實機證據。 | 同一人負責共用焦點協調器。雙向點選與快捷鍵後，文字只進目標窗、伴隨窗順序正確、四窗位置維持。另核對 app 啟用事件、快速 A→B→A；在 A 提示框按 B 快捷鍵後，仍能輸入並送出回覆。 |
| Wave 2・A4 桌面 | 舊版第一桌面的 60/40 已量到；第二桌面指令入口逾時，Mission Control 縮圖無法辨識，重排未執行。 | 在兩桌面各從狀態項目套用左右 60/40、上下均分。往返三次，再交換桌面順序，比對實際窗框；結束時還原桌面順序與目前桌面。 |
| Wave 2・A5 拖離 | 舊版邊角吸附、還原及分隔線比例回切通過。拖離後預覽消失，但等待視窗以原尺寸移動逾時，成因待查。 | 先用 AppKit 測試窗確認原生拖動，再用 Safari 重做。記錄按住時、放開前後的窗框與預覽，確認拖離取消吸附且保留原尺寸。 |
| 環境可用時 | 上輪只有一台內建螢幕，使用 macOS 27.2.1、Swift 6.4.2。 | 有延伸顯示器時合驗 A5 跨螢幕與 A6 拔插、接回復原；另列 macOS 13 實機及 Swift 5.9 編譯器結果。 |

**Safari 清理也要有可回查的證據。** 上輪一次重測後，已無當輪標記的測試窗，但 AX 回報的既有窗從兩個變成一個，原因未確認。建議使用專用測試帳號，操作前後核對既有視窗身分，只關閉本輪建立且可辨識的視窗。[Wave 2 實驗紀錄](../tracking/devlog/wave-qa.md)

## 實機入口與交付

在專案根目錄準備本輪的隔離副本。從 Finder 驗證日常啟動後，結束該測試副本，再用同一份準備產物比對終端機路徑。

```sh
scripts/build-app.sh
Tools/Acceptance/prepare.sh .build/cowwai.app
```

使用腳本輸出的 `cowwai-acceptance` 絕對路徑。在已授權終端機加上 `--terminal-host --groups-only` 可執行 A1–A3；定位單一失敗時可選 `--a1-only` 或 `--a3-only`。Wave 2 使用 `Tools/Acceptance/Wave2/prepare.sh .build/cowwai.app` 準備。鎖定、權限或硬體阻塞時，記下受影響的子案例與觀察，繼續可做的工作。[驗收工具](../../Tools/Acceptance/README.md) · [A1–A6 判準](../guides/acceptance.md)

## 給下任 PM agent 的 prompt

```text
請在 /Users/kywk/workspace/kawai 擔任 PM 與整合負責人。先讀 AGENTS.md、docs/planning/pm-handoff.md、docs/tracking/integration.md、docs/requirements/spec.md 與 docs/guides/acceptance.md。核對 develop、git status、worktree，以及產品基線 c0d2731 是否已包含在 HEAD。

依交接表實際派工、重現、修正並整合。從目前 develop 建立 feature，以 herdr-core 管理 GPT-6.2-sol、reasoning effort=max workers；可平行任務用獨立 worktree，將 worker ID、檔案範圍與驗收條件登記到 docs/planning/tasks.md。A2/A3 由同一人負責，全機同時只讓一人操作 GUI。

先在解鎖桌面從 Finder 驗證原生狀態列圖示及權限，再透過該入口完成 A1–A3。優先確認 Safari 提示框開啟時按另一組快捷鍵後仍能輸入並送出。操作前後核對既有 Safari 視窗身分。接著推進 A4 雙桌面與重排、A5 拖離；有外接螢幕時合驗 A5/A6。每項只做必要驗證，每個 wave 合回 feature 後檢查交界。

逐案記錄版本、啟動方式、環境、PASS／FAIL／NOT_RUN 與可重現證據。分開列出新版狀態列實機、舊入口歷史、直接協調器與合成回播。權限或硬體受阻時具體列出子案例，繼續其他工作。最後跑 scripts/test.sh、scripts/build-app.sh、codesign --verify --deep --strict .build/cowwai.app，更新驗收紀錄，合回本機 develop，清理已合併分支及乾淨 worktree，回報提交、通過案例與剩餘問題。遠端推送需另有授權。
```
