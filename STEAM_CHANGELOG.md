[h1]Minidoracat MiniMap - Map Watch for B42 42.23.0-0.11.1[/h1]
[i]2026-12-15[/i]

[b]English summary[/b]
[list]
[*] Requires Project Zomboid 42.23.0. Existing server settings files keep working without moving them.
[*] If the rental period or renewal retry window changes, you must confirm again before paying, even if the price and currency stay the same.
[*] Admins can close Map Watch Settings right after pressing "Apply Changes" without losing the changes. Reopen the window to check the server's settings.
[*] "Review & Apply" now shows the old and new positions of zombie drop rules even when only their order changes.
[*] After upgrading, the admin change log continues the old one. If two logs exist and can't be matched, applying stops; see the guide's "Server settings file" section.
[/list]

[h3]🔄 變更[/h3]
[list]
[*] [b]需要 PZ 42.23.0 正式版[/b]：本版起只支援 42.23.0，還在 42.22.2 的玩家與伺服器請先更新遊戲。原本的伺服器設定檔會自動沿用，不必手動搬。
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]套用後立即關窗，設定不再漏掉[/b]：管理員送出後就能關閉視窗。重新開啟時會讀取伺服器的設定，未確認套用前不會顯示成功。
[*] [b]租期或重試期限改變時不再沿用舊確認[/b]：付款前或等待報價時若有人調整地圖手錶的租用方案，即使金額與幣別相同，也會要求重新確認，不會按舊條件扣款。
[*] [b]掉落順位有變動也看得見[/b]：管理員只調整殭屍掉落規則的順序時，「檢查並套用」會列出每條移動的規則原本和現在的順位。
[*] [b]升級後修改紀錄會接續原有的[/b]：管理員第一次修改地圖手錶設定時，原有的修改紀錄會一起接到新位置。若無法確認舊紀錄完整，會停止套用，避免新紀錄蓋掉舊的。
[list]
[*] 在 42.23 用過前一版設定視窗的伺服器，新舊兩份紀錄並存時也會停止套用：請停服、把舊的那份移到別處保存後重開，照指南「伺服器設定檔」一節處理。
[/list]
[*] [b]設定檔損毀時不再被覆寫[/b]：設定視窗遇到損毀或無法辨識的設定時不會寫入檔案。寫入未確認時，請先查看伺服器紀錄再重試。
[/list]
