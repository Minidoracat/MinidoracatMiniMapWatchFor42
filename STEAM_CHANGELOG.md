[h1]Minidoracat MiniMap - Map Watch for B42 42.22.2-0.11.0[/h1]
[i]2026-12-13[/i]

[b]English summary[/b]
[list]
[*] Redesigned Map Watch panel: each slot shows the module it holds, and an empty slot lists the modules that fit with their power drain. Pick one and press "Install Module".
[*] The sound volume slider moved into the adjust button on the title bar. Opening the panel without a watch on lists the watches in your inventory, each with a "Wear" button.
[*] Paid slots are now confirmed on the right side of the panel. Install and remove buttons are hidden while you confirm.
[*] Unlock Cards ask before use. With a controller the dialog starts on Cancel (needs the latest UI framework).
[*] Dead-battery notes now follow the server's minimap rule instead of always saying "No Signal".
[*] Admins: Map Watch Settings got a two-column overview and a per-slot editor. "Review & Apply" lists every change. Click a zombie drop rule to edit it; turn on "Add to batch edit" for bulk changes.
[/list]

[h3]🔄 變更[/h3]
[list]
[*] [b]地圖手錶面板改版[/b]：
[list]
[*] 每個槽位下方直接寫裝了什麼模組，不必一格一格點開看。
[*] 空槽的模組改成一張清單（等級色條、名稱、耗電），選好一種再按「安裝模組」；選中的那一列加外框，選中的模組說明寫在清單下方。一列放不下時先縮短耗電，模組名稱保持完整。
[*] 功能清單裡缺模組的項目可以直接按，會打開「取得方式」並選到那個模組。
[*] 音效音量收進標題列的調整鈕，按了才展開。
[*] 底部的電量多了一條電量條；需要電池的伺服器上，背包裡沒有備用電池時會寫出來。
[/list]
[*] [b]沒戴錶時打開面板[/b]：列出背包裡的地圖手錶和各自的電量，每支都有「戴上」按鈕；「查看取得方式」放在最下面。
[*] [b]付費槽位的確認改在面板右側[/b]：金額、餘額、價格變更、綁定帳號與條款列在同一頁，「到期自動續租」改成勾選框；確認時不再顯示拆裝模組的按鈕。
[*] [b]「取得方式」視窗[/b]：模組名稱下方多了摘要（等級、耗電、用途），限制說明移到最前面；標題的放大鏡圖示換成文件圖示（這個視窗沒有搜尋）。
[*] [b]地圖錶管理（管理員）[/b]：
[list]
[*] 一覽改成「項目｜目前」兩欄表，還沒套用的修改會標出來；有修改的頁籤名稱後面會加「·」。
[*] 槽位頁改成左邊選槽位、右邊只顯示那個槽位的設定；開啟方式不是經濟系統時，價格與租期欄位會收起來。左邊清單的開啟方式最多寫兩行，租買價格不再被截掉。
[*] 「檢查並套用」改成獨立視窗，依頁籤分組列出全部修改、可以捲動（之前最多只列 14 項）；沒填原因時直接標在原因欄。
[*] 殭屍掉落：點一列就是編輯；要批量修改時打開編輯列的「加入批量修改」開關（也可以按空白鍵）。
[*] 快速套用的三個方案改成一樣的按鈕樣式，不再把「標準」標成主要按鈕。
[/list]
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]錶沒電時的說明照伺服器的小地圖規則寫[/b]：之前不論規則都寫「小地圖顯示無訊號」，在「小地圖不需要錶」的伺服器上會誤導（小地圖其實照常可用）。現在依規則寫小地圖是不受影響、照常顯示、無訊號，或看錶時才有；面板的橫幅和沒電通知都一樣。
[*] [b]安裝模組不需要螺絲起子的伺服器[/b]，空槽說明不再寫要螺絲起子。
[*] [b]用解鎖卡開槽位前會先確認[/b]（面板的按鈕與右鍵選單都是），避免誤按用掉卡。用手把時預設停在「取消」，連按 A 也不會直接用掉卡。
[*] 殭屍掉落頁勾選規則時，不會再因為滑鼠位置差一點而勾錯列。
[*] 管理員按「套用變更」後、伺服器回覆前，「放棄修改」改成不能按：之前按下去，套用完成後會多出一批反向的未套用修改。
[*] 第三方 MOD 的槽位沒有自己的設定時，管理頁的表單會跟著「其他 MOD 的槽位預設」更新，不再顯示改之前的值。
[*] 租用確認頁開著時，伺服器關掉了自動續租：勾選會跟著取消，付款後不再多跳一句自動續租失敗。
[*] 遊騎兵錶面右上角的鉚釘不再壓到標題列的按鈕和電量。
[*] 管理頁幾句說明在德文、俄文、法文等語言被截掉，改短了；「檢查並套用」視窗的「返回」按鈕會照文字加寬。
[/list]
