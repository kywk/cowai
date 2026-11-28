# 主機 AX 操作探針

環境為 arm64 macOS 27.2.1、單一顯示器、Swift 6.4.2。在主機執行的測試程序回報 AX 信任為 true；Herdr 開發沙箱看不到螢幕。

建立兩個有標題且可調整大小的 AppKit 測試視窗，以 Launch Services 啟動暫時簽署的 app。查詢程序的 AXWindows 得到兩筆，但對元素查詢 AXRole 都回報 AXApplication，查詢 AXPosition 回傳 -25205（attributeUnsupported）。測試無法確認尺寸或焦點。以 Swift 與獨立 Objective-C 程序唯讀查詢既有 app 也觀察到非視窗角色。原因待定位。

這項紀錄只涵蓋底層 AX 探針。正式驗收須從組裝好的 Kawai.app 重測，另外記錄 Safari 兩個實際視窗與群組回切結果。

實驗性 SkyLight 唯讀探針在主機辨認出一個顯示器及兩個一般桌面。當前桌面有 UUID，另一個桌面的 UUID 缺失。送出 Control＋方向鍵後取樣仍為同一桌面 ID，這次無法驗證跨桌面往返或桌面重排。缺少 UUID 的桌面不能單憑執行期編號跨登入恢復。

工作階段查核顯示 CGSSessionScreenIsLocked=1。雖已取得 AX 信任，螢幕鎖定期間無法驗收實際使用者焦點或快捷鍵切換；應在解鎖後重測以上觀察。

解鎖後以同一主機、同一探針及同一測試 app 重跑。兩個元素均正確回報 AXWindow，AXPosition 成功；尺寸回讀為預期的 (90,110,485,310)，焦點回讀與目標視窗的 AX 身分相同。底層移窗與焦點實機驗證 PASS。Control＋方向鍵仍未造成桌面 ID 變化。

以完整 Control 鍵按下／放開與方向鍵 flags 事件重試，取得原生桌面 ID 4 → 1 → 4，最後回到起始桌面。實機桌面識別往返 PASS，A4 的窗格配置與重排另行驗收。
