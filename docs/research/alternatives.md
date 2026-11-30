# 競品與開發方向

| 工具 | 可借鑑的能力 | 對 cowwai 的意義 |
|---|---|---|
| Shoji | 開窗自動入格、關窗補位、滿格堆疊，Setups 可叫回多螢幕排列。 | 適合作為後續自動排列的互動參考。[官網](https://shojimac.com/) |
| BetterStage | Stage 橫跨顯示器，每個原生桌面可維持自己的窗格；專用切換器能定位群組內視窗。 | 最接近目標。優先用相同的兩個 Safari 視窗測試 Dock、原生切換器與專用切換器的差異。[Stages](https://betterstage.app/docs/stages) |
| Rectangle | 多種吸附區、預覽、拖離還原及視窗尺寸限制處理。 | 若以完整並排為首要交付，fork 可降低起步成本；群組與桌面持久化仍需設計。[原始專案](https://github.com/rxhanson/Rectangle) |
| Nudge | 19 個動作、自訂快捷鍵、拖曳及跨螢幕操作。 | 適合小型並排原型；現有功能對焦點協調與桌面識別的直接幫助有限。[原始專案](https://github.com/mikusnuz/nudge) |

建議獨立開發群組模型與協調器。先驗證同 app 跨群組切換，通過後再按需求移植 Rectangle 的並排實作，記錄來源版本與授權聲明。Rectangle、Nudge 均使用 MIT。以上依官方文件比較，原生切換入口的實際行為待實測。
