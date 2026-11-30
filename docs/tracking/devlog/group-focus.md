# T9 群組焦點回歸

2026-11-29，`task/group-focus`，整合基線 `acc0ac5`，包含 T8 `fa2fd76`。環境為 arm64、macOS 27.2.1（26B131）、Swift 6.4.2。T7 的實機流程停在前置檢查，本輪沿用同 PID、不同視窗 ID 的 Safari A／B 回播資料。[R2／R3／R7 規格](../../requirements/spec.md) · [T7 入口基線](group-entry.md)

## 修正前重現

1. 在同一桌面確認 Safari A 的切換完成，再用群組快捷鍵事件建立 B 的計畫。B 包含 Safari B 及備忘錄伴隨窗。
2. 分別回播焦點讀回失敗（`nil`）、只有 app 啟用事件、以及對話框取消。送入舊的 B 完成回報，更新桌面快照，再送明確的 Safari B 視窗焦點。
3. 三種情境皆在修正前連續兩次定向執行重現。B 計畫已清除，狀態列名稱仍為 A，選單勾選來源 `activeGroupID` 卻已是 B，直接送入 B 焦點得到 `plan == nil`。已聚焦 B 的點擊確認也回傳 `false`。

## 實際呼叫路徑

- `FocusObserver.windowChanged` 將未配對預期的有效視窗通知送至 `receive(.windowFocused)`。`userFocused` 核對 AX 焦點及原生桌面，更新 workspace 後把視窗 ID 交給切換模型。A 已在該桌面重播且沒有執行中的切換時，`shouldReplay` 為 `false`，因此明確 B 焦點無法靠快捷鍵備援補回計畫。點擊路徑在 AX 命中比對前也使用模型的 `needsClickConfirmation`。[焦點觀察器](../../../Sources/CowwaiFocus/FocusObserver.swift) · [協調器](../../../Sources/CowwaiApp/CowwaiCoordinator.swift)
- `receive(.applicationActivated)` 與對話框診斷會取消切換。`perform` 也會在焦點讀回失敗時結束計畫。原模型建立計畫時便改寫 `activeGroupID`。狀態列用協調器的確認值，`menuNeedsUpdate` 則把模型的 `activeGroupID` 傳給 `GroupMenu.populate` 設定勾選。[切換模型](../../../Sources/CowwaiCore/GroupSwitchModel.swift) · [狀態列入口](../../../Sources/CowwaiApp/CowwaiApp.swift) · [群組選單](../../../Sources/CowwaiApp/GroupMenu.swift)
- 用實際 `FocusExpectations` 回播確認另一個時間邊界。B 的預期有效 500 ms，若讀回失敗後保留該預期，+350 ms 的明確 B 事件會配對到舊序號。以該序號取消預期後，同一事件可作為使用者焦點進入協調器。[AX 預期](../../../Sources/CowwaiFocus/FocusExpectations.swift)

## 修正與定向驗證

`activeGroupID` 現在只在目前計畫於期限內讀回正確目標時更新。選單勾選、狀態列名稱及焦點重試共用這個狀態。執行器失敗時一併清除該次 AX 焦點與 app 啟用預期。取消或失敗後，A 維持勾選與名稱。明確選取 B 會建立新序號，計畫先帶起備忘錄，再將焦點交還 Safari B。B 經讀回確認後才成為目前組。

| 驗證 | 結果 |
| --- | --- |
| `StatusItemGroupNameTests/interruptedSwitchKeepsConfirmedGroupAndRetriesOnExplicitSameAppFocus` | 修正前 FAIL，修正後 PASS。讀回失敗、app 啟用、對話框三種情境均可重試，舊完成回報維持 A。 |
| `GroupSwitchReplayTests`、`StatusItemGroupNameTests`、`WindowDialogTests`、`twoGroupUnplugSwitchReconnect` | PASS，共 20 項。涵蓋快速 A→B→A、舊回報、期限、對話框防護、伴隨窗及受影響的雙組復原。 |
| `focus-probe --replay` | PASS，既有 11 項 AX 預期及同程序切窗檢查。 |
| A2a／A3a／A7 實機 | NOT_RUN。本輪為無 GUI 的定向回播。實際窗框、前後順序、鍵盤落點及對話框送出由 PM 在 Finder 啟動版依驗收流程核對。 |

使用 repo 內的模組快取在此環境重跑。

```sh
env CLANG_MODULE_CACHE_PATH="$PWD/.build/t9-clang-module-cache" \
  SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/t9-swiftpm-module-cache" \
  scripts/test.sh --disable-sandbox --manifest-cache local \
  --filter 'GroupSwitchReplayTests|StatusItemGroupNameTests|WindowDialogTests|twoGroupUnplugSwitchReconnect'
```

實機接續時沿用兩個 Safari 文件窗與各組伴隨窗，先記錄 A 的名稱與位置。B 切換受阻後使用 macOS 同 app 切窗明確選到 B，讀回目標文件與輸入、記下伴隨窗順序及狀態列名稱，最後開選單核對勾選。[驗收流程](../../guides/acceptance.md)
