<a name="top"></a>

# PathGuide × EchoScape 研究證據

[產品定義](PRODUCT.md) · [技術架構](ARCHITECTURE.md) · [開發與驗收](DEVELOPMENT.md)

**2026-12-20 · 研究快照**　PathGuide 可由商場內直接選店。用戶確認，試用的 EchoScape 沒有獨立室內導航。它的升降機讀層教學只涵蓋其中一個環節。兩款 App 都缺少本輪跨層到店的完整實走證據。

[功能差距 20](#compare) · [EchoScape 27](#echo) · [真機證據 12](#media) · [技術實驗 21](#lab) · [原型核對 20](#proto)

## 室內帶路時，為何沒有物件提示？

```mermaid
flowchart TD
    A["1.12.3 候選原型"] --> B["首頁辨識"]
    A --> C["室內導航"]
    B --> D["vision 取得相機"]
    C --> E["route 取得相機"]
    D --> F["模型輸出物件與方位"]
    E --> G["地標比對與步行取樣"]
    G --> H["不產生一般物件結果"]
    E -.-> I["若再啟動 vision 預覽"]
    I -.-> J["原工作可能被要求停止"]
```

實線表示原型程式路徑，虛線表示直接加第二個預覽的風險推論。沒有證據可把錄影中的黑畫面歸因於相機爭用。點連結定位到相應紀錄，再展開標題。

| 想查甚麼 | 先看 | 再看 |
| --- | --- | --- |
| 錄路者與日常使用者怎樣操作 | [室內流程](#citem9) | [錄路片段 R5](#r5) |
| 哪些入口會取用相機 | [五個入口](#entrypoints) | [相機使用權](#conflict) |
| 做過哪些修正 | [本機 A／B](#ab) | [重構後驗收](DEVELOPMENT.md#stage-b) |
| 黑畫面出現在哪一步 | [AI 智能閱讀](#read-open) | [商場錄路](#preview) |
| 樓層與參考畫面有甚麼限制 | [跨層差距](#citem11) | [64 張邊界](#capacity11) |
| 新模型能否減少誤報 | [18 類測試集](#coremodel) | [房間反例](#techt3room) |

<a name="compare"></a>

## 功能差距 · 20 項

PathGuide 以 A／B 改動前的 1.12.3（36）候選為準。雙方有聲畫只代表兩邊都有相關片段，場景和角度不同。操作複雜度屬估計，改善構想未經使用者驗證。

```mermaid
pie showData
    title 20 項比較的證據範圍
    "雙方有聲畫" : 10
    "局部證據" : 5
    "用戶確認差異" : 1
    "待實測" : 4
```

<a name="citem1"></a>

<details>
<summary><b>01　首頁與任務入口</b>　·　雙方有聲畫</summary>

**差距摘要**　領路通能直接開始閱讀，重行戶外路線則要先選環境。瞰見聆境的導航選單較淺，閱讀入口未見。

**PathGuide · 領路通**　首頁直接選辨識、導航或閱讀。導航再分室內外，戶外才選搜尋、錄製或重行。

**EchoScape · 瞰見聆境**　探索、導航、設定三分頁。導航提供搜尋、我的路線和錄製。初次有七步偏好設定。

**證據與出處**　R5 00:00、00:26／V 00:14–01:12、R2 00:00

[領路通 1](#item1) · [瞰見聆境 1](#eitem1) · [瞰見聆境 2](#eitem2) · [瞰見聆境 4](#eitem4) · [navigation_hub_page.dart#L22](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_hub_page.dart#L22)

**已見問題與待查風險**　尚無迷失焦點的實測。錄路與重行相鄰，需驗證使用者能否分清兩者。

**操作複雜度**　中。由首頁到戶外清單有三次選擇，從探索到我的路線有兩次。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　首頁見三個任務及設定。戶外重行要依次揀路線導航、戶外導航、已錄戶外路線。首次使用可能先見教學。

**建議入口及流程**

1. 首頁
2. 路線導航
3. 搜尋目的地、室內導航或已錄戶外路線
4. 任務

**如何操作**　首頁保留辨識、路線導航、AI 智能閱讀。導航頁直接列出常用工作，另列「錄路及管理」。同一人可隨時換工作，毋須設定身份。

**減少操作及自動處理**　由首頁到戶外清單由三次選擇減至兩次。首次教學只說當前任務，容許略過及重聽。

**保留的確認、復原與退出**　返回上一層時回到原按鈕。有未儲存資料或進行中導航才問是否離開。

**粵語示例及英文控制名稱**　「路線導航。搜尋目的地、室內導航、已錄戶外路線。」　Navigation

**可省略或合併**　常用路線可從導航首頁直達，略過戶外分類。

**建議保留**　三個日常任務及獨立閱讀入口，首次說明可重聽。

**改善方案**　導航頁直接列「已錄戶外路線」和「室內導航」，另列「錄路及管理」。清單標明可用狀態。

**技術可行性**　高。可沿用導航選單與現有路線清單，需保留兩種資料來源。

**差距驗證方法 · 尚未實測**　分別由首頁開啟閱讀、戶外重行及商場找店再返回。記下誤入錄製次數，退出後焦點須回到原入口。

</details>

</details>

<a name="citem2"></a>

<details>
<summary><b>02　即時物件辨識</b>　·　雙方有聲畫</summary>

**差距摘要**　這次瞰見聆境讀到較多生活用品。兩段片的物件與角度不同，不能比較準確率。

**PathGuide · 領路通**　日常頁本機辨識及播報。預設模型列十類，驗證標記為 false。片中枕頭附近出現「門」，電腦附近出現「扶手電梯」。

**EchoScape · 瞰見聆境**　探索和導航畫面可見相機。房內聽到瓷碗、水杯、床等，另有附近街道地點摘要。

**證據與出處**　R5 00:03–10／R1 00:00–18、R2 00:20、S12

[領路通 2](#item2) · [瞰見聆境 5](#eitem5) · [瞰見聆境 7](#eitem7) · [detector.json#L8](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/assets/models/detector.json#L8)

**已見問題與待查風險**　領路通有畫面與分類不符的例子。瞰見聆境部分框亦待核對，無法由百分比判斷可否採信。

**操作複雜度**　低。啟動後自動報讀，主要負擔來自錯名和重複語句。

<details>
<summary>操作流程對照與研究建議</summary>

首頁已有即時物件辨識。室內導航畫面目前沒有這項能力，建議用同一鏡頭增加可選提示。 [查看室內鏡頭核對](#entrypoints)

**1.12.3（36）現況**

1. 首頁
2. 即時物件辨識
3. 自動播報
4. 暫停辨識或更多操作
5. 返回首頁

**建議入口及流程**

1. 首頁
2. 即時物件辨識
3. 聽有效結果
4. 重聽、問一下或暫停
5. 返回

**如何操作**　把狀態及常用控制放在相機旁固定位置。低視力用戶可放大預覽。旁白只讀分組摘要，不逐框搶焦點。

**減少操作及自動處理**　開始後自動報狀態，普通物件按變化合併。重複結果按需重聽。

**保留的確認、復原與退出**　暫停後停止新提示，繼續時等新畫面。返回首頁即停止本頁相機及語音。權限不足可去設定或返回。

**粵語示例及英文控制名稱**　「辨識已開始。暫時未認到支援嘅物件。」　Pause recognition

**可省略或合併**　同一物件持續出現時合併重複名稱，保留按需重聽。

**建議保留**　本機運算、暫停鍵和可追查的框。

**改善方案**　先以香港街道及室內負樣本查誤報，測試連續畫面一致才讀名對漏報與延遲的影響。

**技術可行性**　中。可在現有結果摘要層試驗。新類別仍需獨立標註與驗證。

**差距驗證方法 · 尚未實測**　兩機重播相同取景次序，含真門、枕頭、空景。分開統計每類誤報、漏報、首句延遲和每分鐘重複數。枕頭負例若再報門，該案例不通過。

</details>

</details>

<a name="citem3"></a>

<details>
<summary><b>03　物件方向及距離</b>　·　局部證據</summary>

**差距摘要**　領路通的日常頁與測距頁分開。瞰見聆境的耳機定位和實際數值準確度未測。

**PathGuide · 領路通**　框完全落入畫面左、中、右一區才報方位。開發測試頁另有框內表面距離估算。

**EchoScape · 瞰見聆境**　可選方向詞或鐘點。教學以音源方位及遠近傳達空間關係，片中未確認每件物件有米數。

**證據與出處**　R5 00:14–19／V 00:17、S14、IMG 2576–2577

[領路通 3](#item3) · [瞰見聆境 5](#eitem5) · [瞰見聆境 6](#eitem6) · [depth_page.dart#L439](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/depth/depth_page.dart#L439)

**已見問題與待查風險**　畫面方位、行走方向、表面距離和地圖距離容易混淆。跨區物件可能只讀名稱。

**操作複雜度**　高。要另入開發測試才能核對距離，切換後未必對準同一物件。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　日常辨識只報可判斷的畫面方位。估距另經設定、開發測試及測距頁。

**建議入口及流程**

1. 辨識
2. 詳情
3. 揀物件
4. 聽畫面位置和可用的距離
5. 返回辨識

**如何操作**　僅在測距通過驗證後提供「查距離」。同名物件用畫面方位分辨。取樣不足時仍可查名稱。

**減少操作及自動處理**　免為查一個物件退出相機。單一有效目標可省略選擇，多個目標仍須指定。

**保留的確認、復原與退出**　轉鏡或目標消失則停止讀舊值，可重查或關閉。說明以畫面為準，避免將方位當作行進指令。

**粵語示例及英文控制名稱**　「畫面左邊有門。暫時量唔到距離。」　Check distance

**可省略或合併**　若資料可靠，在原畫面查詢最近一次有效距離，免轉頁。

**建議保留**　無可靠方位時不猜，說明數值量度的是哪個表面。

**改善方案**　用「畫面左邊，門，表面約兩米」一類短句。資料過期或取樣不足時明說距離未知。

**技術可行性**　中。已有測距試驗，需核對支援裝置、相機共用和辨識框與深度的時間對齊。

**差距驗證方法 · 尚未實測**　固定目標於左中右及分界，量度 0.5、1、2 米的實際平面距離。記錄偏差及無效比例。遮擋後不得沿用舊米數，喇叭與耳機分組。

</details>

</details>

<a name="citem4"></a>

<details>
<summary><b>04　場景描述</b>　·　雙方有聲畫</summary>

**差距摘要**　兩片均沒有本次完整結果。領路通已見授權限制，瞰見聆境已見載入狀態。

**PathGuide · 領路通**　場景模式受授權、用量、預算及時限控制。片中剩 48 次仍因許可到期暫停新分析，畫面顯示未送出。

**EchoScape · 瞰見聆境**　可從相機切入，片末停在模型載入並有返回鍵。教學指描述期間暫停即時避障，另有本機或雲端選項。

**證據與出處**　R5 00:07–11／R2 00:22–25、S01、IMG 2578

[領路通 4](#item4) · [瞰見聆境 8](#eitem8) · [瞰見聆境 23](#eitem23) · [live_scene_controller.dart#L113](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/scene/live_scene_controller.dart#L113)

**已見問題與待查風險**　剩餘配額容易被理解為目前可用。未明確聽到描述結束時哪些提示會恢復。

**操作複雜度**　中。一次切換後還要判斷等待、可用性及如何回復。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 即時辨識
2. 場景模式
3. 同意並開始
4. 自動取樣描述或提示受限
5. 關閉

**建議入口及流程**

1. 辨識
2. 描述一次
3. 檢查可用性及上傳授權
4. 聽結果
5. 回到辨識

**如何操作**　把單次描述放在當前頁，連續描述另設開關。行走導航中須先暫停方向才可開始長描述，結束後須重新定位。

**減少操作及自動處理**　已知許可到期先交代原因，免重試。結果回來時先查畫面是否仍有效。

**保留的確認、復原與退出**　送圖前說明內容和用途。可停止等候或朗讀，未送出與已送出分開交代。按原設定恢復普通物件提示。

**粵語示例及英文控制名稱**　「場景許可已到期，未有傳相。物件辨識仍然開啟。」　Describe once

**可省略或合併**　先辨別已知不可用原因，免使用者反覆嘗試。把技術數字收進詳情。

**建議保留**　使用者可退出，限制期間保留物件播報的程式邏輯。

**改善方案**　顯示「許可到期，仍可辨識物件」及返回鍵。開始及結束時只讀一次當前可用功能。

**技術可行性**　提示層可行性高。已有停止原因及回退狀態。本機場景替代方案仍需量度裝置成本。

**差距驗證方法 · 尚未實測**　測有效許可、過期仍有餘額、斷網、取消後遲到的結果。已知到期不送圖，取消後不讀舊描述，能聽到恢復狀態。

</details>

</details>

<a name="citem5"></a>

<details>
<summary><b>05　語音問答與畫面查詢</b>　·　局部證據</summary>

**差距摘要**　領路通有明確的畫面查詢入口。瞰見聆境的咪按鈕不能證明有同類問答。

**PathGuide · 領路通**　「問一下」支援位置快捷鍵、粵語及文字。只查畫面中最多三項。約第 19 秒出現未能理解。

**EchoScape · 瞰見聆境**　看見語音搜尋、語音路標及描述，未找到可核實的自由追問流程。

**證據與出處**　R5 00:18–20／V 00:12、S06、S08、IMG 2581

[領路通 5](#item5) · [瞰見聆境 8](#eitem8) · [瞰見聆境 9](#eitem9) · [question_intent.dart#L72](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/question_intent.dart#L72)

**已見問題與待查風險**　無法確定這次是哪一種輸入失敗。聽不懂指令、無物件和過期畫面會導致不同補救動作。

**操作複雜度**　中。已有三個快捷問題，語音或打字仍要核對理解結果。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 辨識
2. 問一下
3. 粵語、位置快捷鍵或文字
4. 查詢或返回辨識

**建議入口及流程**

1. 問一下
2. 直接揀左、中、右或開咪
3. 聽結果
4. 再問或返回

**如何操作**　第一個焦點讀「查目前畫面」。旁白按輸入方式分組。收音中主鍵改為停止，提供文字替代。

**減少操作及自動處理**　按位置便提交。無法理解保留問題及例句，避免關閉再開。

**保留的確認、復原與退出**　只有主動開咪才收音。外送文字先確認。畫面過期須明示，取消即停收音並回到「問一下」。

**粵語示例及英文控制名稱**　「未聽清楚。可以揀「畫面左邊」，或者再講一次。」　Ask about this view

**可省略或合併**　常用方位按一次即查，失敗後原位改問題，避免關閉再開。

**建議保留**　離線粵語、文字替代及畫面位置免責提示。

**改善方案**　分開回覆「未聽清」「暫時未認到」「畫面已更新」。只在必要時另詢傳送文字的同意。

**技術可行性**　中。本機解析和輸入元件可用，雲端問題解析函數版本未核實。

**差距驗證方法 · 尚未實測**　用同一畫面分別按鍵、說粵語、輸入中英文，再測無結果及轉鏡。回答須對應新畫面，取消後停止收音，拒絕上傳仍可用快捷鍵。

</details>

</details>

<a name="citem6"></a>

<details>
<summary><b>06　碰撞風險與路面通行</b>　·　雙方有聲畫</summary>

**差距摘要**　瞰見聆境提供風險分類控制。兩邊均無本輪驗證的通行安全數據。

**PathGuide · 領路通**　「小心地滑」是辨識類別。設定頁明示未能可靠量測碰撞及判斷路面通行。

**EchoScape · 瞰見聆境**　選單分開物件、路面與懸空預警。房內聽到「不可通行」。關閉物件名稱後仍保留部分警報屬教學描述。

**證據與出處**　R5 00:03–16／R1 00:12–18、S02、S16

[領路通 6](#item6) · [瞰見聆境 7](#eitem7) · [瞰見聆境 19](#eitem19) · [prompt_settings.dart#L60](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/settings/prompt_settings.dart#L60) · [labels.dart#L227](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/labels.dart#L227)

**已見問題與待查風險**　在床邊聽到「小心地滑」可能被理解為地面已證實濕滑。另一邊的「不可通行」亦未有現場真值。

**操作複雜度**　低操作、高理解負擔。聲音自動出現，必須即時分辨物件和風險。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　辨識中自動報類別。提示設定顯示碰撞和路面判斷未有可靠量測。

**建議入口及流程**

1. 辨識或導航
2. 有根據的物件提示
3. 重聽或調整
4. 返回原工作

**如何操作**　分開物件名稱與經驗證的警報。現階段只說有證據的物件，未具備的能力附文字說明，避免看似可以開啟。

**減少操作及自動處理**　同一事件只報一次關鍵語句。將「小心地滑」改成辨識對象的描述，避免誤解為已測出濕滑。

**保留的確認、復原與退出**　沒有提示不代表前路暢通。暫停時交代哪些提示會停，警報功能日後另行驗證。

**粵語示例及英文控制名稱**　「疑似有小心地滑告示牌。」　Object alerts

**可省略或合併**　將物件類別和同一事件重複提示合併。風險控制與名稱開關各自保留。

**建議保留**　如實說明未支援的能力。

**改善方案**　能辨認牌時只稱「疑似小心地滑告示牌」。未驗證碰撞和地形前，避免用可通行、放心前進等指令。

**技術可行性**　命名調整高。可信風險判斷仍需獨立地面、懸空及負例測試，不能由類別直接推斷。

**差距驗證方法 · 尚未實測**　用標註影片比較告示牌、無牌反光地面、懸空物和空景。檢查不得將牌當濕滑事實或發出放行語句，分開記錄漏報與誤報。

</details>

</details>

<a name="citem7"></a>

<details>
<summary><b>07　戶外步行導航</b>　·　雙方有聲畫</summary>

**差距摘要**　領路通把辨識設為選項，瞰見聆境可在導航畫面調整感知。兩組距離相同也未證明起點、路線或時間估算條件相同。

**PathGuide · 領路通**　MapKit 搜尋及規劃，可選導航時辨識。預覽 941 米、14 分鐘，繁中介面夾雜英文步驟。

**EchoScape · 瞰見聆境**　搜尋、預覽、詳情、出發及校準。這組預覽為 941 米、27 分鐘。R4 終止後有語音確認。

**證據與出處**　R5 00:29–30／S07–S10、S12、R4 00:00–06

[領路通 7](#item7) · [瞰見聆境 10](#eitem10) · [瞰見聆境 11](#eitem11) · [瞰見聆境 12](#eitem12) · [瞰見聆境 14](#eitem14) · [瞰見聆境 26](#eitem26) · [navigation_page.dart#L790](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L790)

**已見問題與待查風險**　領路通路線文字混語，實際播報語言待查。兩者的偏航、回復和到達時機未有實地片。

**操作複雜度**　中。領路通由首頁三次選擇到搜尋，另需選地點及開始。瞰見聆境可直接由導航選搜尋。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 路線導航
2. 戶外導航
3. 搜尋目的地
4. 揀地點
5. 預覽
6. 開始導航
7. 暫停或結束

**建議入口及流程**

1. 路線導航
2. 搜尋目的地
3. 揀結果
4. 核對摘要並開始
5. 核對入口或結束

**如何操作**　摘要先讀地點、地區、距離及估計時間。完整路段按需展開。步行中固定重聽、暫停、求助及結束。

**減少操作及自動處理**　進搜尋少一層。保留原文地名，繁中介面用粵語交代動作，英文介面用英文。

**保留的確認、復原與退出**　同名地點讀地區作選擇。定位不足時暫停方向，恢復前核對位置。返回與結束共用確認，取消回原任務。

**粵語示例及英文控制名稱**　「請核對目的地同地區。開始後會提供步行提示。」　Start walking directions

**可省略或合併**　搜尋後先讀目的地和路線摘要，逐步詳情按需展開。

**建議保留**　開始前核對目的地，保留取消終止。

**改善方案**　出發前同屏交代辨識狀態。香港繁中介面優先用粵語讀動作，保留地名原文及英文介面。

**技術可行性**　中。可沿用導航頁，需區分地圖提供的文字及 App 自訂語句。

**差距驗證方法 · 尚未實測**　固定起終點、出發時間及語言，比較預覽、第一句、偏航、重算及取消終止。記錄實際步行時間，結束後不得再播舊轉向。

</details>

</details>

<a name="citem8"></a>

<details>
<summary><b>08　戶外錄路、標記與重行</b>　·　雙方有聲畫</summary>

**差距摘要**　領路通明示不能重行的原因。瞰見聆境可在導航中補標及管理姿態，但 0 米記錄不證明能重行。

**PathGuide · 領路通**　無可信 GPS 時可拒絕加標記。片中一份草稿僅一軌跡點、四路標，不能重行。支援復原上個路標、原地繼續。

**EchoScape · 瞰見聆境**　專用錄路頁有 16 類加三個管理鍵，導航面板有 12 類。等待 GPS 時面板可展開，寫入未知。兩條 0 米路線可見，姿態標註後清單更新。

**證據與出處**　R5 00:34–40／圖 A、S06、R2 00:00–09、R3 00:00–05

[領路通 8](#item8) · [瞰見聆境 15](#eitem15) · [瞰見聆境 16](#eitem16) · [瞰見聆境 22](#eitem22) · [瞰見聆境 27](#eitem27) · [outdoor_recording_page.dart#L204](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_recording_page.dart#L204) · [outdoor_route_page_state.dart#L211](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_route_page_state.dart#L211)

**已見問題與待查風險**　路標數容易被誤當路線完整度。兩方均缺保存後走完整條路的證據。

**操作複雜度**　錄路者高，需判斷定位、路標及保存。重行者中，主要要選對路線和起點。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 戶外導航
2. 錄製戶外路線
3. 等 GPS
4. 加路標
5. 結束並保存。另由已錄戶外路線進入重行。

**建議入口及流程**

1. 錄路及管理
2. 錄製戶外路線
3. 等可信起點
4. 加路標或暫停
5. 保存並聽狀態

**如何操作**　日常使用者由「路線導航 → 已錄戶外路線」進入，先聽可重行項，揀路線後核對起點及起步方向，到終點人工確認。錄路頁另列最近常用路標、所有類別及撤銷。

**減少操作及自動處理**　依定位自動判斷可否加標，成功讀出類別及總數。保存後自動分列可試行、草稿和原因。

**保留的確認、復原與退出**　失去 GPS 時不補造位置。原地繼續先核對位置，不吻合可保存先前部分。放棄錄製需確認，草稿不能開始重行。

**粵語示例及英文控制名稱**　「已保存草稿。只錄到一個位置，未能重行。」　Save recording

**可省略或合併**　清單先列可重行項。錄路時先列常用類別，文字、錄音和復原仍可直接找到。

**建議保留**　定位不足時不寫入錯誤位置，保留草稿及原因。

**改善方案**　錄路者可聽成功或拒絕和剩餘操作。重行者先聽起點、方向及可用狀態。

**技術可行性**　高。既有標記結果及草稿原因可用。補標到進行中路線另需核對位置及版本。

**差距驗證方法 · 尚未實測**　分測無定位、單點、斷軌、有效軌跡。失敗不加標，復原只刪最後一項，重開後草稿不能誤啟，完整測試路線按次序讀標記。

</details>

</details>

<a name="citem9"></a>

<details>
<summary><b>09　獨立室內導航、錄路與定位</b>　·　用戶確認差異</summary>

**差距摘要**　領路通設有從商場內直接開始找店的流程，前提是該手機有可用路網。這是獨立的產品特色。R5 只拍到選擇與部分建圖，尚未驗證帶路到店。

獨立室內導航入口值得保留。1.12.3 候選在室內帶路時沒有即時物件辨識。[對照其後 A／B 測試](#ab) [查看室內鏡頭核對](#entrypoints)

**PathGuide · 領路通**　有獨立入口。首頁 → 路線導航 → 室內導航 → 商場搵舖，毋須先啟動戶外導航。同行者錄路，日常使用者選已錄商場、起點面向及店舖。程式會比對畫面特徵、店招及步行訊號，室內帶路尚未提供即時物件名稱和框。

**EchoScape · 瞰見聆境**　用戶確認此版本沒有獨立室內導航功能。室內仍可使用部分環境感知功能，另有升降機讀層教學。

**證據與出處**　用戶確認 EchoScape 1.7.2 功能範圍／R5 00:44–01:28／S06、IMG 2587

[領路通 9](#item9) · [瞰見聆境 17](#eitem17) · [瞰見聆境 18](#eitem18) · [app_shell.dart#L165](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L165) · [navigation_hub_page.dart#L36](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_hub_page.dart#L36) · [mall_page.dart#L565](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L565) · [mall_page.dart#L624](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L624) · [mall_navigation.dart#L88](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L88)

**已見問題與待查風險**　R5 商場錄路預覽變黑，出現籠統重拍提示。位置及沿路證據的 5 秒、8 秒時限是程式設定，對停步的影響未量度。

**操作複雜度**　錄路者高，需辨認分叉與相片差異。日常使用者中，需確認起點及面向。

<details>
<summary>操作流程對照與研究建議</summary>

現行帶路只核對位置。建議加入「導航時辨識」，原頁切換物件提示，繼續定位及保留目的地。室內錄路供視健同行者使用，只做取景、地標及記錄檢查。 [查看室內鏡頭核對](#entrypoints)

**1.12.3（36）現況**

1. 路線導航
2. 室內導航
3. 商場搵舖
4. 起點及面向
5. 搜尋店舖
6. 搜尋結果上方的開始導航。新增及補錄入口分散在兩頁。

**建議入口及流程**

1. 路線導航
2. 室內導航
3. 選商場及店舖
4. 確認可用起點與面向
5. 核對位置
6. 帶路到門口

**如何操作**　直接進入搵舖，不增加選角色頁。先找目的地，才列出有路可達的起點。另設「錄路及管理 → 商場錄路」，空清單提供連結。兩個入口共用商場資料。

**減少操作及自動處理**　不再預設首個起點代表人所在位置。保留店舖選擇，換起點只更新可達性。選店後直接進核對頁，免向上找開始鍵。

**保留的確認、復原與退出**　起點不明可聽已錄地標或求助。到店後提供「完成導航」及「再確認入口」。中途離開需確認，日常頁不修改路網。

**粵語示例及英文控制名稱**　「已揀藥房。請核對你喺邊個入口，未開始帶路。」　Find a shop

**可省略或合併**　沿用商場及樓層，選既有位置時不重填名稱。日常頁隱藏建圖欄位。

**建議保留**　保留錄路者及使用者分工、同名店舖辨識和門口核對。

**改善方案**　按階段說明下一張要拍甚麼及成功條件。保存時列出已連通目的地與未完成路段。

**技術可行性**　表單及錯誤分流高。重定位成效需以真實畫面和行走資料評估。

</details>

<details>
<summary>日常使用者 · 找店時遇到的操作問題</summary>

<details>
<summary>選商場與找店</summary>

**現行操作**　商場清單同頁可新增錄路。進入後預設首個起點，改起點會清除已選店舖。搜尋可用別名或舖號。

**建議操作**　選商場後先揀店，保留別名、樓層及舖號。只列可由已錄路網到達的起點。已知自己位置者可先用「按起點篩選」。缺路網、無此店、已封閉及不同層要分別解釋。

**提示及決策**　先讀商場名和搜尋欄。每項讀店名、樓層、舖號及可用性。例「地下藥房 G12，有一個已錄起點。」

[mall_page.dart · 426](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L426) · [mall_page.dart · 585](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L585) · [mall_page.dart · 628](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L628)

</details>

<details>
<summary>確認起點</summary>

**現行操作**　起點清單可包含已錄起點及未封閉路段的到達方向。揀店後摘要、逐段地名及開始鍵出現在結果前。

**建議操作**　常用入口先列，已錄中途位置放「其他起點」。只有一個也只作候選。選店後在核對頁先讀地點及面向，再提供「開始核對位置」。完整路段另可展開。

**提示及決策**　首焦點讀所選店和起點。下一項是開始鍵，再到改起點、聽地標、返回。未確定身處哪裏可求助，不靠猜選。

[mall_page.dart · 565](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L565) · [mall_page.dart · 604](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L604) · [mall_page.dart · 624](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L624) · [mall_map.dart · 297](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L297)

</details>

<details>
<summary>開始及再定位</summary>

**現行操作**　按「開始導航」後核對起點。程式有未認到起點、步行訊號不可用、重新辨認、重新開相機等提示。

**建議操作**　按一次開始核對，讀出正在定位。位置和面向吻合後自動開始。失敗按原因提供「改起點」「重開相機」或「重試步行訊號」。保留目的地與搜尋字。

**提示及決策**　「未確認起點。可以改揀入口，或者求助。」不要只給無限重試。取消回核對頁。

[mall_guidance_page.dart · 107](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L107) · [mall_guidance_page.dart · 141](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L141) · [mall_guidance_page.dart · 282](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L282) · [mall_guidance_page.dart · 290](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L290)

</details>

<details>
<summary>行到分叉</summary>

**現行操作**　已有接近預告、當下轉向、重聽、我喺邊、標記封閉等。轉向要配合已錄來向。

**建議操作**　預告與執行分開。沿路畫面吻合時只說準備，分叉及來向吻合後才說在哪裏轉。證據不足就暫停方向，禁止重播失效轉向。

**提示及決策**　「就到中庭分叉，準備左轉。」確認後再說「中庭分叉，喺呢度左轉。」行走中不跳出要按的確認框。

[mall_guidance_page.dart · 301](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L301) · [mall_guidance_page.dart · 306](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L306) · [mall_guidance_page.dart · 446](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L446) · [mall_map.dart · 304](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L304)

</details>

<details>
<summary>失位、暫停或封路</summary>

**現行操作**　位置資料有時效，程式可重定位。標記封路會即時排除路段並嘗試寫入本機。

**建議操作**　失位先停方向，區分最後已確認與現在位置。短暫失位可自動再核對。使用者主動暫停及求助後必須自行繼續。先問「今次避開」，永久更改移到管理頁核對指定方向。

**提示及決策**　「最後確認係中庭，依家位置未確認。」未有替代路線要講清楚，提供求助或結束。保留「重聽狀態」。

[mall_navigation.dart · 88](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L88) · [mall_guidance_page.dart · 251](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L251) · [mall_guidance_page.dart · 344](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L344) · [mall_guidance_page.dart · 476](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L476) · [mall_guidance_page.dart · 502](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L502)

</details>

<details>
<summary>到店及退出</summary>

**現行操作**　程式可辨認入口並報入口側，到達後有「再確認入口」。結束鍵另列於下方，頂部返回及系統返回會執行結束。

**建議操作**　只見店招時保持待核對。確認入口後改為到達頁，主鍵「完成導航」，次鍵「再確認入口」。中途按返回才問是否結束，取消後先核對位置。

**提示及決策**　「已到藥房 G12 記錄嘅入口，入口喺左邊。」讀完把重點放在完成操作。結束後停鏡頭及方向，回到原店結果。

[mall_guidance_page.dart · 333](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L333) · [mall_guidance_page.dart · 409](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L409) · [mall_guidance_page.dart · 453](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L453) · [mall_guidance_page.dart · 527](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L527) · [mall_navigation.dart · 493](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L493)

**差距驗證方法 · 尚未實測**　從首頁直接進入室內導航，不開戶外導航。錄路者建兩店共用分叉，再由不熟路者選店。加入停步和錯店負例。失位時不發新轉向，恢復後才續行，須確認正確店門。

</details>

</details>

<details>
<summary>同行者 · 建圖及補錄的操作問題</summary>

<details>
<summary>選商場及樓層</summary>

**現行操作**　新增商場和補錄分散在清單及商場頁。可加樓層，錄路頁另按開啟相機。

**建議操作**　由錄路及管理選商場錄路，先選新增或補錄。選現有商場時沿用名稱，確認樓層，按「開始取景」一併請求已獲授權的相機。

**提示及決策**　「示例商場，地下。未開始錄路。」新樓層仍獨立錄製，不宣稱已接通其他層。

[mall_page.dart · 247](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L247) · [mall_page.dart · 359](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L359) · [mall_page.dart · 642](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L642) · [mall_record_page.dart · 493](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L493)

</details>

<details>
<summary>起點面向與離開方向</summary>

**現行操作**　確認起點有左、直行、右。返回錄路頁又有左、直行、右。前者相對拍攝方向，後者決定新路段。

**建議操作**　站在日後可再次找到的出發位置，鏡頭向固定景物。先核對位置名稱和相片參照方向，預設以鏡頭正前方為面向，提供修正。下一頁才問離開方向。

**提示及決策**　「起點係 A 入口內側，面向中庭。下一段點行？」不能單憑相片自動選左或右。

[mall_record_dialogs.dart · 23](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_dialogs.dart#L23) · [mall_record_dialogs.dart · 172](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_dialogs.dart#L172) · [mall_record_page.dart · 418](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L418)

</details>

<details>
<summary>接近畫面與長走廊</summary>

**現行操作**　選好方向後才可拍「沿路相」。目前每段有一個接近畫面，重拍會換掉它。另可在更多操作拍店招。

**建議操作**　在分叉或店門前仍有幾步、位置有辨識度時拍，畫面要和停靠點不同。長走廊另建議試驗可加有順序的中途參照，勿用「重拍」當新增。

**提示及決策**　「呢張用嚟預告，未到分叉。」重拍前提示會取代哪張。店招屬輔助線索，唔需要沿路每間店都拍。

[mall_record_page.dart · 315](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L315) · [mall_record_page.dart · 431](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L431) · [mall_record_page.dart · 457](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L457) · [mall_recording.dart · 250](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L250)

</details>

<details>
<summary>拍分叉及連接</summary>

**現行操作**　接近相拍妥可選「拍分叉」或「拍店門」。分叉可新建或選既有位置，亦可接駁已錄走廊。

**建議操作**　有需要決定方向才記分叉。站在轉向位置，先保持行近方向拍，核對位置，再選下一段。舊分叉要按來向核對可走出口，不能直接套用相反方向。

**提示及決策**　預覽標明「由 A 入口到中庭」。誤選起點回到位置清單，兩張畫面重複才提示檢查取景。

[mall_record_page.dart · 256](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L256) · [mall_record_page.dart · 439](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L439) · [mall_record_dialogs.dart · 144](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_dialogs.dart#L144) · [mall_recording.dart · 230](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L230) · [mall_recording.dart · 292](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L292)

</details>

<details>
<summary>記錄店門</summary>

**現行操作**　「拍店門」後確認店名、舖號或附近路標、別名及入口一側。已有入口側核對，取景無法分辨左右會要求再拍。

**建議操作**　在希望日後停低的位置，保持行近面向拍到可辨認的周邊特徵。沿路店招可另拍。店名候選必須核對，同名時補舖號，明示入口相對行近方向的哪一側。

**提示及決策**　「藥房 G12，行近時入口喺左邊，確認記錄？」轉彎向左與門在左邊是兩個獨立欄位。

[mall_record_page.dart · 111](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L111) · [mall_record_page.dart · 163](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L163) · [mall_record_dialogs.dart · 247](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_dialogs.dart#L247) · [mall_record_dialogs.dart · 261](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_dialogs.dart#L261)

</details>

<details>
<summary>再錄第二間店</summary>

**現行操作**　到第一間店後目前位置是剛完成的路段終點。可經更多操作選「由已錄位置繼續」。

**建議操作**　完成第一店後直接給「覆核並儲存」「再錄一間店」。如果共用分叉，先實際返回中庭，對準從 A 入口走來時的面向。選原來向、核對、錄另一出口。

**提示及決策**　「而家由中庭再錄，唔係由藥房起步。」首段毋須重拍。由另一入口進入同一分叉，仍須核對該來向的轉向關係。

[mall_record_page.dart · 189](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L189) · [mall_record_page.dart · 320](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L320) · [mall_recording.dart · 214](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L214) · [mall_recording.dart · 339](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L339)

</details>

<details>
<summary>中途結束或相機中斷</summary>

**現行操作**　已有起點、相機非忙碌且未選下一段方向時才顯示「完成錄路」。已選方向後，取消段落在更多操作。中斷可能清除未完成段。

**建議操作**　固定保留「結束錄路」。有未完成段時說明會保留和捨棄甚麼，先提供繼續，另可放棄這段並覆核。相機中斷時回到已錄位置再核對。

**提示及決策**　「已錄到中庭。書店嗰段未完成。」不讓放棄一段等同放棄全份。未有起點時只可取消本次建立。

[mall_record_page.dart · 49](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L49) · [mall_record_page.dart · 318](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L318) · [mall_record_page.dart · 500](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L500) · [mall_recording.dart · 237](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L237)

</details>

<details>
<summary>完成、覆核及保存</summary>

**現行操作**　「完成錄路」會先停止相機，進入店招覆核。要核對或略過待處理店招，再按「儲存路網」才寫入。

**建議操作**　改名「結束並覆核」，列出起點、連通目的地、無法到達的店和未完成段。無待核事項只需一次明確儲存。有未完成內容建議另存草稿，未驗收前不當成熟路。

**提示及決策**　儲存回覆成功才說「已儲存，兩間店已連接，未試行」。失敗留在覆核頁，重試或返回。版本衝突先核對新資料。

[mall_record_page.dart · 504](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L504) · [mall_record_page.dart · 520](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L520) · [mall_record_page.dart · 556](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L556) · [mall_record_page.dart · 565](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L565) · [mall_record_page.dart · 572](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L572)

</details>

</details>

</details>

<a name="citem10"></a>

<details>
<summary><b>10　室內外導航接續</b>　·　待實測</summary>

**差距摘要**　一方處理接手後的商場計劃，另一方描述如何找到門口。到達建築物與已定位商場起點是兩件事。

**PathGuide · 領路通**　可預選室內計劃。在目的地附近確認入口後終止戶外導航，交給商場頁，重新辨認起點及面向。

**EchoScape · 瞰見聆境**　教學提及戶外到達時可轉為尋找建築物入口。用戶確認沒有獨立室內導航。現有資料亦未展示由入口接續到指定店舖。

**證據與出處**　程式 navigation_page、mall_page／IMG 2578、S07

[領路通 10](#item10) · [瞰見聆境 14](#eitem14) · [瞰見聆境 17](#eitem17) · [navigation_page.dart#L443](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L443) · [app_shell.dart#L180](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L180) · [mall_page.dart#L556](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L556)

**已見問題與待查風險**　領路通未有連續交接片段。若確認後室內起點對不上，使用者可能失去下一步指示。

**操作複雜度**　高。核對入口、商場、樓層及面向時容易把不同確認當作重複。

<details>
<summary>操作流程對照與研究建議</summary>

現行轉入前會停止戶外物件辨識。建議保留使用者偏好，室內有第一個有效結果才宣告辨識已恢復。 [查看室內鏡頭核對](#entrypoints)

**1.12.3（36）現況**

1. 可預選室內路線
2. 接近目的地
3. 核對入口或結束
4. 結束戶外
5. 重新核對室內資料

**建議入口及流程**

1. 到入口
2. 聽商場及店舖摘要
3. 確認轉入或留在戶外
4. 室內起點核對
5. 續行

**如何操作**　預選只存意向。有效預選沿用，沒有預選可在接續前查有沒有可用路網。確認後清楚宣告哪一項已結束。

**減少操作及自動處理**　同一商場、目的地不重填，仍須重新核對實際入口與面向。

**保留的確認、復原與退出**　轉入前取消保留戶外任務。已轉入但找不到起點時，讓使用者改起點、求助或重新規劃戶外路線，不能沿用舊轉向。

**粵語示例及英文控制名稱**　「戶外導航已結束。正核對室內起點，未開始帶路。」　Continue indoors

**可省略或合併**　預選有效時沿用資料並讀一次摘要，毋須重選同一商場及店舖。

**建議保留**　保留入口確認及室內重新定位，允許取消接續。

**改善方案**　宣告「戶外導航已結束，正在核對室內起點」。錯入口可改選或退出，明確說明當前任務。

**技術可行性**　中。已有接續條件及計劃，需核對過期計劃和後退路徑。

**差距驗證方法 · 尚未實測**　測正確門、相鄰錯門、定位變差、路網更新及取消。取消後戶外仍可用，錯門不得發室內方向，成功後只保留一套導航語音。

</details>

</details>

<a name="citem11"></a>

<details>
<summary><b>11　跨樓層與升降機</b>　·　待實測</summary>

**差距摘要**　讀層可獨立協助乘梯。領路通的跨層到店目標另需連接兩層路網及出𨋢定位，兩者要分開驗收。

**PathGuide · 領路通**　商場一般路段拒絕兩端不同樓層。開發工具有合成演練，未確認正式跨層導航入口。

**EchoScape · 瞰見聆境**　教學及商店描述讀取樓層、亮燈按鈕、收藏與再次乘搭提醒。未證實出𨋢後能接續至店舖。

**證據與出處**　程式 mall_map、route_memory_mock_page／IMG 2582–2583、商店介紹

[領路通 11](#item11) · [瞰見聆境 18](#eitem18) · [瞰見聆境 17](#eitem17) · [mall_map.dart#L252](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L252)

**已見問題與待查風險**　亮燈不代表到達，讀到樓層也未確認出口和朝向。模擬不能當作乘梯成果。

**操作複雜度**　高。需在候梯、乘搭、離開及重新定位之間切換。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　現行商場一般路段只支援同層。另一層店舖不可按該路線出發。跨層演練只在開發測試。

**建議入口及流程**

1. 選另一層店舖
2. 核對乘搭點
3. 暫停步行方向
4. 核對到達樓層及出口
5. 重新定位
6. 續行

**如何操作**　本月必做，實作及驗證前保持不可用。錄路者須分別記錄兩層的候梯位置、出口面向及可達店舖，再核對兩端是否配對。

**減少操作及自動處理**　保留店舖和目標樓層，出𨋢後免重選。讀取樓層只作線索，不自動確認出𨋢或轉向。

**保留的確認、復原與退出**　錯層、未認到出口或面向不明時不發步行指令。可再核對、求助或結束。

**粵語示例及英文控制名稱**　「目標係三樓。未確認出口位置，方向提示已暫停。」　Check floor and exit

**可省略或合併**　沿用已選目的地和目標樓層，免出𨋢後重選店舖。

**建議保留**　保留同層路段檢查及到達後的獨立定位。

**改善方案**　分開記錄目標樓層、觀察到的樓層和已確認出口。資訊矛盾時暫停並提供重新核對。

**技術可行性**　需原型。先核對兩層的出入口及連接資料，現有普通路段無法直接表達跨層。

**差距驗證方法 · 尚未實測**　先以合成輸入測錯層、按鈕已亮但未抵達、同層不同出口及中途退出。再在受控環境驗證正確出口後能去兩個不同目的地。

</details>

</details>

<a name="citem12"></a>

<details>
<summary><b>12　AI 智能閱讀與查價</b>　·　局部證據</summary>

**差距摘要**　領路通有明確閱讀任務及實作路徑。瞰見聆境資料不足，不能列作不支援。

**PathGuide · 領路通**　獨立入口。照片模式支援留空讀相、輸入問題及重聽。雲端請求版本不同，R5 可見開鏡、取景及返回閱讀頁，未見送出。用戶確認只有錄影呈黑。

**EchoScape · 瞰見聆境**　有場景描述和不同語音入口，未認出整頁朗讀、原文查價或追問同一張相的專用流程。

**證據與出處**　R5 00:22–26／S01、S08、IMG 2581

[領路通 12](#item12) · [瞰見聆境 9](#eitem9) · [瞰見聆境 8](#eitem8) · [menu_page.dart#L664](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L664)

**已見問題與待查風險**　同一箭嘴因輸入和既有結果而變換作用。未核對部署，無法宣稱實際讀相成功或失敗。

**操作複雜度**　中。入口短，使用者仍需知道現在會上傳、追問還是重播。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 首頁
2. AI 智能閱讀
3. 拍攝或選相
4. 留空讀相或輸入問題
5. 按箭嘴
6. 結果或重試

**建議入口及流程**

1. 首頁
2. AI 智能閱讀
3. 取景或選相
4. 朗讀全文或提問
5. 聽結果、重聽或重拍

**如何操作**　拍後主鍵顯示實際動作。文字和語音問題共用輸入區。查價可直接問，金額不清提供原文或重拍。

**減少操作及自動處理**　重聽使用已有答案。保留同一張相追問，換相後清除舊上下文。

**保留的確認、復原與退出**　外送相片前說明資料去向及當次動作。可停讀、取消等候或回取景，已送出的請求須說明狀態。

**粵語示例及英文控制名稱**　「相片已準備好。可以揀朗讀全文，或者問價錢。」　Read aloud

**可省略或合併**　同一照片保留提問及重聽，毋須重拍。重聽已有結果避免重送。

**建議保留**　語音和文字替代輸入、主動送出、可重聽。

**改善方案**　將動態動詞直接呈現在畫面及旁白。金額不清時讀出無法核對，提供局部重拍。

**技術可行性**　介面高。結果品質取決於拍攝及 analyzeMenu 實際服務版本，仍需端到端驗證。

**差距驗證方法 · 尚未實測**　用中英混排餐牌、兩欄同名不同價及反光樣本，逐項核對原文和價錢。遮蔽金額不得猜價，重聽不新增請求，取消後可回到取景。

</details>

</details>

<a name="citem13"></a>

<details>
<summary><b>13　相機、感測器與暫停</b>　·　雙方有聲畫</summary>

**差距摘要**　一方著重不同工作接手鏡頭，另一方提供握持偏離控制。未證實兩者恢復速度或能源差異。

共用相機管理器只能協調使用權，沒有把同一份畫面同時交給兩種分析。 [查看室內鏡頭核對](#entrypoints)

**PathGuide · 領路通**　原生協調器處理相機切換，進背景停止，回前景容許重新請求。閱讀開鏡只在錄影見黑，手機實際顯示正常。另一段商場錄路預覽亦曾呈黑色再恢復。室內帶路及錄路用路線相機，兩頁均未接入即時物件辨識。

**EchoScape · 瞰見聆境**　有偏離偵測，畫面選一分鐘後關相機。R4 頂部偵測計時與中央暫停訊息同時出現。

**證據與出處**　R5 01:09–24／R1 00:16、R4 00:00–06、圖 B

[領路通 13](#item13) · [瞰見聆境 20](#eitem20) · [瞰見聆境 21](#eitem21) · [瞰見聆境 26](#eitem26) · [CameraCoordinator.swift#L178](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L178)

**已見問題與待查風險**　商場錄路預覽呈黑仍未能判斷是預覽、取景還是遮擋。瞰見聆境同屏文字可能指不同工作，對使用者有歧義。

**操作複雜度**　高。靜默或黑畫面不能告訴使用者相機是否有新影格。

<details>
<summary>操作流程對照與研究建議</summary>

室內頁沿用單一路線相機。建議讓物件分析讀取新影格，避免再啟動一個相機工作。 [查看室內鏡頭核對](#entrypoints)

**1.12.3（36）現況**

1. 進入辨識、閱讀或商場相機
2. 各頁取得鏡頭
3. 中斷或轉到背景
4. 重新請求

**建議入口及流程**

1. 進入需要鏡頭的工作
2. 說明用途
3. 核對新影格及必要訊號
4. 使用
5. 釋放

**如何操作**　共用「相機啟動中、已暫停、重新開啟」區塊，分開交代定位、步行訊號及影像。日常使用者毋須經開發頁。

**減少操作及自動處理**　選定工作並已授權後自動開鏡頭。只切換設定面板毋須重新開始任務。

**保留的確認、復原與退出**　相機黑屏或無新畫面時可重試或離開。回前景先覆核任務及新畫面，導航另外核對位置。中斷錄路要說明未完成段。

**粵語示例及英文控制名稱**　「相機已開，畫面未更新。方向提示仍然暫停。」　Restart camera

**可省略或合併**　由系統偵測第一個有效影格，免使用者反覆退出重開。

**建議保留**　相機使用權檢查、手動退出及明示暫停。

**改善方案**　分開回報相機、辨識、導航狀態。只有收到新影格後才宣告恢復，失敗可在原頁重試。

**技術可行性**　中。協調器已有前背景事件，仍需比對預覽與分析的影格時間。

**差距驗證方法 · 尚未實測**　連續切換辨識、閱讀、商場並進出背景，另外測遮擋。逐次記錄最後及首個新影格、讀音及重試。未有新影格不得報已恢復。

</details>

</details>

<a name="citem14"></a>

<details>
<summary><b>14　語音播報與優先次序</b>　·　雙方有聲畫</summary>

**差距摘要**　領路通有可查的搶佔邏輯，瞰見聆境有真機衝突片段，兩者不能據此排高下。

**PathGuide · 領路通**　同一協調器內導航優先，物件提示不排隊，場景可短暫等候。戶外導航與重行可協調物件語音。室內頁另用 RouteSpeech，未接入物件提示。R5 未同時觸發。

**EchoScape · 瞰見聆境**　旁白關閉仍聽到路標及不可通行等語句重疊。可調提示量，未確認完整優先規則。

**證據與出處**　R5 00:03–10、00:29、00:34／R1 00:12–18、R2 00:04–09

[領路通 14](#item14) · [瞰見聆境 7](#eitem7) · [瞰見聆境 19](#eitem19) · [瞰見聆境 25](#eitem25) · [瞰見聆境 26](#eitem26) · [speech_coordinator.dart#L40](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/tts/speech_coordinator.dart#L40)

**已見問題與待查風險**　重疊可能遮蓋關鍵動詞。頁面切換後會否讀舊指令及旁白插入後的行為未測。

**操作複雜度**　聽覺負擔高。同一刻需要分辨方向、物件及狀態。

<details>
<summary>操作流程對照與研究建議</summary>

現行室內路線語音未整合物件播報。日後優先讀定位失效及有效轉向，普通物件不補讀過時結果。 [查看室內鏡頭核對](#entrypoints)

**1.12.3（36）現況**

1. 各工作發出物件、場景及導航事件
2. 戶外同一協調器按優先處理，室內另用路線語音
3. 不同頁面交接未實測

**建議入口及流程**

1. 事件抵達
2. 核對有效任務和時效
3. 播最需要的短句
4. 再查其餘事件
5. 按需重聽

**如何操作**　失位先撤銷舊方向。有效轉彎指令可打斷一般物件名。收音、旁白讀控制及長描述要避免同時競讀。

**減少操作及自動處理**　不排隊補讀整串物件。重聽先核對當前狀態，過期就交代原因。

**保留的確認、復原與退出**　暫停、結束或求助時立即撤銷舊任務語音。未經驗證的危險分類不得自動升格為安全指令。

**粵語示例及英文控制名稱**　「位置未確認，上一個方向已失效。」　Repeat current instruction

**可省略或合併**　同源重複合併，失效提示丟棄，免手動靜音再重開。

**建議保留**　現有時效檢查及導航中不累積舊物件語音。

**改善方案**　先定義有效事件和可中斷條件。中斷後只重讀仍有效的指示，另設按需重聽。

**技術可行性**　中。先測現有語音協調器及頁面交接，無須先假定要重寫。

**差距驗證方法 · 尚未實測**　以同組時間序列注入導航、描述和物件，分別關開旁白。記錄起止、中斷、遺漏。兩句不得相疊到聽不清，結束任務後不得播過期轉向。

</details>

</details>

<a name="citem15"></a>

<details>
<summary><b>15　VoiceOver 獨立操作</b>　·　待實測</summary>

**差距摘要**　兩邊都有語音回饋，均未取得本輪開啟 VoiceOver 的完整操作證據。

**PathGuide · 領路通**　程式有語義標題、狀態提示及閱讀取景分支，未錄到旁白操作。

**EchoScape · 瞰見聆境**　商店列出旁白支援。R1、R2 在關閉旁白時仍可聽到設定值。

**證據與出處**　拍攝者確認 R1–R5 關閉旁白／V 00:57、商店無障礙聲明

[領路通 15](#item15) · [瞰見聆境 4](#eitem4) · [瞰見聆境 19](#eitem19) · [瞰見聆境 25](#eitem25) · [task_home_page.dart#L28](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/task_home_page.dart#L28)

**已見問題與待查風險**　焦點遺失、雙重朗讀及達不到退出鍵是待測風險，未判作已發生。

**操作複雜度**　未知。可見按鈕數不等於左右掃的次數。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　已有部分標題及狀態宣告。R1–R5 關閉旁白，實際焦點和掃動順序待驗。

**建議入口及流程**

1. 進頁聽標題及狀態
2. 聚焦主動作
3. 依次操作
4. 退出後回原控件

**如何操作**　標題、任務和下一步先讀，補充資訊稍後。操作完成才移焦，普通偵測不搶焦點。大字可重排，按鈕保留文字與圖示，不只靠顏色。

**減少操作及自動處理**　同一訊息指定一個朗讀來源。手勢可加速，所有主要動作另有可聚焦按鈕。

**保留的確認、復原與退出**　彈窗取消回觸發鍵。列表更新保留目前項，項目消失移到最近可用項並解釋。

**粵語示例及英文控制名稱**　「商場搵舖。已選藥房。下一步，核對起點。」　Check starting point

**可省略或合併**　標題和當前狀態各宣告一次，關閉彈窗後回到觸發鍵。

**建議保留**　可見文字與語音操作並存，保留取消及返回。

**改善方案**　為模式切換、動態按鈕及失敗提示標明名稱、狀態和下一步。

**技術可行性**　中。已有語義元件，需配合 iOS 原生焦點及兩種語言真機核對。

**差距驗證方法 · 尚未實測**　開旁白、手機喇叭，分別以繁中和英文完成進入、調整、取消、退出。記錄掃動、焦點及重讀。不可有無名鍵、焦點陷阱或只能靠視覺完成的步驟。

</details>

</details>

<a name="citem16"></a>

<details>
<summary><b>16　設定、語言與個人化</b>　·　雙方有聲畫</summary>

**差距摘要**　領路通可直接改部分設定，導航中的調節與語言一致性仍要核對。

**PathGuide · 領路通**　提供 English、繁體中文（香港）及語速。辨識頁有描述詳略、物件名稱開關與未支援能力說明。

**EchoScape · 瞰見聆境**　初次分步揀偏好。探索四項、導航六項，另有方位詞、佩戴及手勢設定。

**證據與出處**　R5 00:14–16、00:29／R1 00:04–11、R2 00:11–18、S11、S14

[領路通 16](#item16) · [瞰見聆境 2](#eitem2) · [瞰見聆境 19](#eitem19) · [瞰見聆境 20](#eitem20) · [prompt_settings.dart#L53](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/settings/prompt_settings.dart#L53)

**已見問題與待查風險**　繁中預覽混入英文步驟。瞰見聆境不同模式的相同選項是否共用及長期保留未知。

**操作複雜度**　中。首次七項選擇可能增加開始前負擔，任務內調整則縮短往返。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 設定與使用教學
2. 語言或語速。即時辨識內另可改提示詳略與物件播報。

**建議入口及流程**

1. 任務內「提示設定」
2. 調整及試聽
3. 完成回原工作。首頁設定管理全域偏好

**如何操作**　常用控制位置一致。顯示這次、這個模式或全部工作，讓使用者知道設定影響。應用程式語速與系統旁白分開。

**減少操作及自動處理**　首次只講當前必要選項，其他日後再設。試聽不更改目前任務，完成後才套用。

**保留的確認、復原與退出**　取消還原舊值並回原鍵。正在導航時先讓當前有效方向讀完，暫停設定示例。

**粵語示例及英文控制名稱**　「已套用到物件辨識。導航提示保持原有設定。」　Prompt settings

**可省略或合併**　首次只要求當下必要選項，其他提供稍後再設，常用選項可原位改。

**建議保留**　香港粵語與英文選擇，保留簡潔及詳盡模式。

**改善方案**　在設定旁標示只改今次、此模式或全部工作，改動時讀一個例句。

**技術可行性**　高。已有設定物件及提示介面。地圖來源文字需另測。

**差距驗證方法 · 尚未實測**　改一項、換模式、重開 App、切語言。核對保存範圍、按鍵標籤、廣東話讀音及英文錯誤提示。

</details>

</details>

<a name="citem17"></a>

<details>
<summary><b>17　異常處理及恢復</b>　·　雙方有聲畫</summary>

**差距摘要**　兩者都要令使用者知道已保存甚麼、失去甚麼、下一步做甚麼。

**PathGuide · 領路通**　分叉核對後顯示重拍，預覽一度變黑。相同位置、沿路與終點相片或特徵相同等錯誤共用提示。

**EchoScape · 瞰見聆境**　先見路標距離再等待 GPS，之後路線資訊消失。另一次終止有確認及結束聲音。

**證據與出處**　R5 01:04–28／R2 00:04–09、R4 00:00–06

[領路通 17](#item17) · [瞰見聆境 16](#eitem16) · [瞰見聆境 21](#eitem21) · [瞰見聆境 22](#eitem22) · [瞰見聆境 26](#eitem26) · [mall_recording.dart#L292](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L292) · [mall_record_page.dart#L85](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L85)

**已見問題與待查風險**　領路通部分錯誤只叫重拍，選錯位置未必可靠重拍排除。未有證據把該錯誤與黑屏連成因果。

**操作複雜度**　高。若錯誤處理不對，可能反覆重拍或錯誤離開任務。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　錄路多種錯誤共用核對位置再拍。戶外、商場和辨識各有不同恢復鍵。

**建議入口及流程**

1. 停止失效工作
2. 說明受影響功能及已保留內容
3. 一個針對性重試
4. 成功續用或安全退出

**如何操作**　問題在原任務處理。位置相同改選位置，取景重複只重拍該張，沒有新影格才重開鏡頭。未知原因不假定。

**減少操作及自動處理**　保留商場、目的地及已確認路段，免從首頁重做。重試無效時提供替代動作。

**保留的確認、復原與退出**　取消未完成段前讀出影響。導航未確認前不讀方向，退出不刪已保存資料。

**粵語示例及英文控制名稱**　「起點已保留。呢段未完成，可以由上個位置重新錄。」　Retry this step

**可省略或合併**　只重做出錯的一步，已核對資料沿用。

**建議保留**　保留重試、取消和防止使用失效位置。

**改善方案**　同位置提示改選分叉，相同畫面提示換取景，相機無新影格則提供重新取景。

**技術可行性**　錯誤分流可行性高，已有不同錯誤原因。黑屏根因另需有時間碼的相機事件。

**差距驗證方法 · 尚未實測**　分別製造同位置、重複影像、無新影格和 GPS 失效。每例要指出正確下一步，已保存段不丟失，未確認前不續播方向。

</details>

</details>

<a name="citem18"></a>

<details>
<summary><b>18　效能、耗電與網絡依賴</b>　·　待實測</summary>

**差距摘要**　兩方都要區分可離線工作、首次準備及網絡服務。現有聲畫不能比較耗電或延遲。

**PathGuide · 領路通**　基本物件辨識使用本機模型，場景及 AI 讀相有網絡路徑。讀相及照片提問的客戶端逾時分別為 40、85 秒。

**EchoScape · 瞰見聆境**　有約 1.7 GB 本機場景下載說明，片中見下載進度及載入。另有偏離後關相機選項。

**證據與出處**　R5 00:07–20／V 00:20、00:58–01:11、R2 00:22、S11

[領路通 18](#item18) · [瞰見聆境 21](#eitem21) · [瞰見聆境 23](#eitem23) · [menu_ai.dart#L98](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_ai.dart#L98)

**已見問題與待查風險**　倒數及請求上限不能當作實際等待，亦不能憑電量圖示評估相機耗電。

**操作複雜度**　中。讀者要判斷是否仍在下載、等待網絡或已失敗。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　辨識有本機路徑，場景及雲端讀相要等服務。測試資料包括用量和請求狀態。

**建議入口及流程**

1. 啟動工作
2. 檢查所需服務
3. 可用即做，否則提供本機選項或退出
4. 完成停止工作

**如何操作**　只需知道正在做甚麼、有何選擇。診斷數值移入詳情。可停用非必要鏡頭工作，不靜默關閉導航相關訊號。

**減少操作及自動處理**　已知服務不可用時免循環提交。只在已有本機原文時提供本機朗讀。

**保留的確認、復原與退出**　連線恢復後不自動補傳私人相片。取消時說明已送出與否，提供重試及返回。

**粵語示例及英文控制名稱**　「而家未能連線。可以讀手機已有嘅文字。」　Read available text

**可省略或合併**　重用已完成的本機結果，下載有進度，網絡不可用時免重複送出。

**建議保留**　本機基本辨識、明確停止與取消。

**改善方案**　分別顯示準備模型、等待服務、離線可用及重試，保留可用的其他功能。

**技術可行性**　量度可行性高。新增本機模型需評估容量、記憶體、語言及熱狀態。

**差距驗證方法 · 尚未實測**　同機同亮度同音量，冷啟及再開各重複，固定 15 分鐘比較電量、溫度狀態、流量及首句時間。分開 Wi-Fi 和離線。失敗需可退出，無數據不排名。

</details>

</details>

<a name="citem19"></a>

<details>
<summary><b>19　私隱、回饋及資料管理</b>　·　局部證據</summary>

**差距摘要**　需按工作比較送出的資料及時機。使用本機場景功能也不能推定回饋只留本機。

**PathGuide · 領路通**　室內及戶外路線使用加密儲存路徑。讀相可送 JPEG，問題理解可送文字。程式的回饋頁另有本機保存說明。

**EchoScape · 瞰見聆境**　記錄反饋可附先前 60 秒畫面、位置及感測資料，加上最多 30 秒語音。設定文字和協議對保存的敘述各有適用情境。

**證據與出處**　V 00:01–14、00:23、00:58、S11、協議／R5 00:07–20

[領路通 19](#item19) · [瞰見聆境 1](#eitem1) · [瞰見聆境 23](#eitem23) · [瞰見聆境 24](#eitem24) · [feedback_page.dart#L286](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/feedback/feedback_page.dart#L286)

**已見問題與待查風險**　未見完整送出、刪除或雲端保留證據。程式中 consent 欄位不足以證明使用者理解資料用途。

**操作複雜度**　高。視障使用者需先知道哪些畫面及位置可能離開裝置。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**　不同工作各有授權或傳送說明，路網、已錄路線和回饋分開保存。

**建議入口及流程**

1. 工作需要資料
2. 說明用途及去向
3. 接受或拒絕
4. 查看本機資料
5. 按需要刪除

**如何操作**　建議設定加入「本機資料」索引，列路網、錄音與回饋。刪商場前讀受影響的起點、店舖和已錄段數。

**減少操作及自動處理**　相同目的說明可展開，送圖、外送問題、永久刪除仍明示。拒絕後直接列剩餘功能。

**保留的確認、復原與退出**　刪除前先讀名稱及範圍。若路網正用於導航，先要求結束或取消刪除。分清本機刪除與遠端紀錄。

**粵語示例及英文控制名稱**　「只會刪除呢部手機嘅測試路網。要繼續嗎？」　Manage on-device data

**可省略或合併**　相同目的的說明可簡化為可展開摘要，新的資料種類或用途仍要明示。

**建議保留**　本機保存及對外送出分開，保留取消和刪除。

**改善方案**　按鍵旁列清楚會送甚麼、目的、保存方式及撤回途徑。錄音開始前說明會否包含過往畫面。

**技術可行性**　介面高。實際保留期及遠端刪除須對照服務版本與記錄。

**差距驗證方法 · 尚未實測**　只用合成資料。拒絕時不送出，允許後核對欄位及目的地，刪除後重開查本機，再分開核實伺服器狀態。

</details>

</details>

<a name="citem20"></a>

<details>
<summary><b>20　其他功能 · 求助、教學與過街資訊</b>　·　局部證據</summary>

**差距摘要**　領路通可保留暫停求助。分幕試聽可用於熟習方向和警報。各產品的求助、回饋及模擬用途不同。

**PathGuide · 領路通**　求助先暫停導航，關閉不自動重開。可記錄本機回饋。標籤表有斑馬線，但預設十類模型未列其編號 16。

**EchoScape · 瞰見聆境**　有分幕模擬、語音回饋和佩戴選項。過街辨識有教學，斑馬線方向修正只列作 1.7.3 更新。

**證據與出處**　R5 00:03、V 00:35–48、IMG 2574、2589、S15、版本紀錄

[領路通 20](#item20) · [瞰見聆境 3](#eitem3) · [瞰見聆境 13](#eitem13) · [瞰見聆境 20](#eitem20) · [瞰見聆境 24](#eitem24) · [navigation_help.dart#L22](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_help.dart#L22) · [labels.dart#L163](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/labels.dart#L163) · [detector.json#L8](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/assets/models/detector.json#L8)

**已見問題與待查風險**　標籤存在不能當作已支援過街。遇上困難時若把記錄回饋當成即時求助，可能延誤聯絡。

**操作複雜度**　求助要短而清楚，教學可分段。過街操作未在本批驗收。

<details>
<summary>操作流程對照與研究建議</summary>

**1.12.3（36）現況**

1. 導航求助先暫停
2. 聯絡人對話框
3. 關閉後手動繼續。記錄回饋另有本機清單。

**建議入口及流程**

1. 求助
2. 暫停指引
3. 核對聯絡人及動作
4. 取消或聯絡
5. 回到暫停頁
6. 重新定位

**如何操作**　把求助留在導航固定位置。回饋列明只存本機。設定另設分段試聽，模擬過街或導航須先後宣告「示範」。

**減少操作及自動處理**　求助不用先開設定。缺聯絡人仍可返回或結束。練習可逐段重聽，毋須播放整套。

**保留的確認、復原與退出**　不自動撥號或傳送資料。取消求助不自動續行。練習中止後撤銷所有示範語句。

**粵語示例及英文控制名稱**　「導航已暫停。未有致電。請重新核對位置先繼續。」　Pause and get help

**可省略或合併**　在任務內聽當前提示示例，免退出再搜尋教學。

**建議保留**　求助先停導航、關閉後自行決定何時繼續。

**改善方案**　明示「聯絡求助」「儲存回饋」「試聽示例」三種結果。示例前後標明模擬，避免被當作當前指令。

**技術可行性**　求助及示例可用現有對話框和語音。過街感知需獨立研究及安全驗證。

**差距驗證方法 · 尚未實測**　不致電，用測試聯絡人確認取消仍暫停，無聯絡人有說明。模擬可中止，結束後不播殘留方向。僅用已標註影片核對過街內容。

</details>

</details>

[返回研究索引](#top)

<a name="echo"></a>

## EchoScape 操作 · 27 項

用戶回報「1.72」，依商店畫面暫記作 1.7.2。各項標明主要來源。教學或官方介紹不能證明實際使用結果。

| 錄影 | 截圖 | 教學 | 官方描述 | 用戶確認 | 待補 |
| --- | --- | --- | --- | --- | --- |
| 14 | 5 | 5 | 1 | 1 | 1 |

<a name="eitem1"></a>

<details>
<summary><b>01　首次啟動與權限</b>　·　錄影</summary>

上手 · V 00:01–00:14

**操作流程與分支**

1. 查看條款／勾選同意
2. 開始使用
3. 開始體驗
4. 系統權限
5. 開始設定

**資料顯示**　勾選後「開始使用」由灰轉藍，按下有等待狀態。介紹頁列相機、位置、運動、麥克風、通知。可清楚讀到相機、麥克風及通知的允許／不允許視窗。約 12 秒已有廣東話衛星搜尋提示。

**使用影響及證據限制**　另外兩個權限未看清選項。未見逐一拒絕後如何重試。錄影中的語音與系統視窗同時出現，須核對旁白會否被蓋過。

**如何核對**　保留拒絕某項後的畫面與聲音，記錄可用功能、重新授權入口及返回焦點。

</details>

<a name="eitem2"></a>

<details>
<summary><b>02　七步偏好與完成分流</b>　·　錄影</summary>

上手 · V 00:14–00:36 · S11 · S15

**操作流程與分支**

1. 語速
2. 方向
3. 地圖
4. 場景模型
5. 記錄反饋
6. 頭部手勢
7. 佩戴方式

**資料顯示**　約 15 秒選 1／2／3 倍速，17 秒選方位詞或鐘點，19 秒選 Apple 或 Google 優先，20 秒選下載或只用雲端，23 秒選反饋，25 秒選 AirPods，29 秒選手持直向、倒掛或橫屏。後段有「上一步」。完成可先聽模擬或直接使用。

**使用影響及證據限制**　每頁集中一個選擇，但首次使用者要在聽過示例前決定語速和方位。畫面未見一次跳過全七步的入口。後來設定值只代表截圖當刻。

**如何核對**　記錄回上一步後有否保留選項，改語速後是否立即可聽，跳過模擬後能否從設定找回。

</details>

<a name="eitem3"></a>

<details>
<summary><b>03　四套模擬與常見異常</b>　·　錄影</summary>

上手 · V 00:35–00:48 · IMG 2574、2576–2578、2580–2583 · 商店 1.7.1

**操作流程與分支**

1. 先去聽模擬出行
2. 使用幫助
3. 揀情境
4. 整段或分幕
5. 返回

**資料顯示**　錄影見到打開陌生路、向下瀏覽及返回。四套涵蓋陌生地點、熟路、手動錄路和升降機。「開始模擬」與每幕「從這裡聽」分開。陌生路七幕由預覽、訊號、物件、碰撞、過街、場景去到終點。下方另列異常解答。

**使用影響及證據限制**　官方稱可離線試聽。瀏覽教學未能驗證播放、停止、音場或實地反應。分幕可減少重聽整段的需要。

**如何核對**　先用模擬第 3、4 幕核對方位及警報，測試中斷後能否重播指定一幕，記錄耳機及聲道。

<details>
<summary>查看截圖 · IMG 2574 · 四套模擬與常見異常</summary>

![IMG 2574 · 四套模擬與常見異常](assets/research/img2574.jpg)

</details>

</details>

<a name="eitem4"></a>

<details>
<summary><b>04　三分頁與首次引導</b>　·　錄影</summary>

上手 · V 00:48–01:12 · S05、S07、S12 · 圖 A · R4

**操作流程與分支**

1. 探索／導航／設定
2. 讀首次說明
3. 我知道了
4. 進入任務

**資料顯示**　約 54 秒導航有三張大按鈕，由上至下為搜尋目的地、我的路線、錄製新路線。約 57 秒設定引導解釋左右滑動與點兩下。探索顯示相機和四個圓形圖示。導航進行中左上操作圖示轉為地圖，中央下方另見旗幟。

**使用影響及證據限制**　左邊兩鍵從圖示和幫助推斷為升降機及場景，右邊為調整和反饋。圖 A 有新增路標面板，未見打開它的觸控位置。旗幟的旁白名稱、焦點與跨頁狀態待查。

**如何核對**　不看畫面逐個讀出名稱及狀態，核對第二次進入是否略過說明，返回時焦點是否留在原按鈕。

</details>

<a name="eitem5"></a>

<details>
<summary><b>05　即時物件與地圖地點同屏</b>　·　錄影</summary>

環境感知 · R1 00:00–00:18 · R2 00:20 · S05、S12 · IMG 2590 · 協議

**操作流程與分支**

1. 探索或步行導航
2. 相機影像
3. 上方位置摘要與辨識框

**資料顯示**　探索截圖同時顯示室內畫面、GPS 弱、街道朝向及附近地點。導航截圖在校準起點時已有綠黃框、bed 和 toilet 等英文字及百分比。R1 房內聽到瓷碗、水杯、水樽、床等詞。R2 可聽到手提電腦。

**使用影響及證據限制**　個別框與物件看來不符，百分比定義、輸出門檻、框跟讀音是否逐一對應仍未知。幫助提到反光或陰影可造成誤識。地圖地點距離不能當作鏡頭測距結果。

**如何核對**　用已知物件逐一對照實物、框、語音和地圖摘要。記錄錯名、憑空出現、漏報及畫面有框但無聲四類結果。

</details>

<a name="eitem6"></a>

<details>
<summary><b>06　空間音訊、距離與方向</b>　·　教學</summary>

環境感知 · IMG 2576–2577 · V 00:17 · S11、S14 · 商店介紹 · 協議

**操作流程與分支**

1. 設定方位表達
2. 選物件提示範圍
3. 留意聲音位置和遠近

**資料顯示**　設定可見方位詞或鐘點選擇，探索參數顯示近距。教學稱物件名稱從對應方位傳出，聲音遠近表達距離。商店稱單位跟隨系統。協議列出深度估計。

**使用影響及證據限制**　未見每個物件都用語音讀出米數的證據。無法由設定推斷實際誤差、LiDAR 依賴或耳機追蹤方法。

**如何核對**　靜止比較左、中、右及近遠目標，分開記錄物件聲、轉向語句及地圖距離。R1–R4 使用手機喇叭，未測試耳機的雙耳方向感及頭部追蹤。

</details>

<a name="eitem7"></a>

<details>
<summary><b>07　物件名、上身警報與路面提示</b>　·　錄影</summary>

環境感知 · R1 00:12–00:18 · R2 00:04–00:09 · S02、S14、S16 · IMG 2577、2591 · 商店 1.7.2

**操作流程與分支**

1. 開啟偵測
2. 分別設定三種提示
3. 按情況減少一般播報

**資料顯示**　R1 可聽到物件名與「不可通行」接近同時出現。探索參數把物件、路面、懸空碰撞分成三列。教學將腰至略高於頭頂的碰撞風險與地面凹凸積水分開。按教學，關閉物件名仍可保留懸空預警，關閉路面提示仍保留梯級及碰撞提示。

**使用影響及證據限制**　幫助列出地面投影、落葉等誤報來源。聲音類別分開不代表有三套獨立偵測模型，亦未能確認多種警報同時出現的次序。

**如何核對**　先聽模擬比較名稱與警報，再核對關閉普通提示後的聲音。只用現有片段或受控靜止示範，毋須走近障礙。

<details>
<summary>查看截圖 · S02 · 物件名、上身警報與路面提示</summary>

![S02 · 物件名、上身警報與路面提示](assets/research/s02.jpg)

</details>

</details>

<a name="eitem8"></a>

<details>
<summary><b>08　場景描述的進入、暫停與返回</b>　·　錄影</summary>

環境感知 · R2 00:22–00:25 · S01、S05、S12、S18 · IMG 2578 · 商店介紹

**操作流程與分支**

1. 探索或導航
2. 進入描述
3. 模型準備中
4. 聽描述及返回待核

**資料顯示**　錄影尾段見場景描述準備中、模型載入中及「返回帶路模式」，未聽到完整描述。教學指進入描述期間即時避障暫停。官方介紹先交代街道、朝向和地標，再說鏡頭所見。手勢設定把左傾列為從探索進入，右傾返回。 R2 這次能見到返回按鈕。

**使用影響及證據限制**　手勢頁只明列探索，導航中左傾是否同樣生效待查。未見取消、逾時或返回後的恢復提示。用戶可能聽到敘述卻不知道即時警報停了。

**如何核對**　靜止錄下啟動前、首句、取消、返回後第一條偵測提示。再核對無網絡或載入失敗時能否退出。

<details>
<summary>查看截圖 · S01 · 場景描述的進入、暫停與返回</summary>

![S01 · 場景描述的進入、暫停與返回](assets/research/s01.jpg)

</details>

</details>

<a name="eitem9"></a>

<details>
<summary><b>09　自由語音問答與 AI 智能閱讀</b>　·　待補</summary>

環境感知 · V 00:12、00:54 · S01、S06、S08 · IMG 2581 · 協議

**查證範圍**

1. 已見語音輸入
2. 核對輸入用途
3. 自由問答及讀相入口待核

**資料顯示**　可辨認的用途有語音路標、搜尋時的麥克風、反饋錄音及場景描述。協議提到語音標註轉文字用於路線命名。

**使用影響及證據限制**　未見可對同一張圖連續追問、讀整份文件、查餐牌價錢或核對原文的流程。商店文案中的問答語氣不足以證明自由對話。保留未知狀態。

**如何核對**　如有相關入口，提供入口至第二次追問的片段，分別核對場景敘述、文字朗讀和互動問答。

</details>

<a name="eitem10"></a>

<details>
<summary><b>10　目的地搜尋、預覽與出發</b>　·　截圖</summary>

導航 · V 00:54 · S07–S10、S12 · 商店 1.7.2

**操作流程與分支**

1. 導航
2. 搜尋目的地
3. 輸入並選地點
4. 預覽
5. 步行導航或詳情後出發
6. 校準起點

**資料顯示**　搜尋頁有取消、清除、鍵盤及咪圖示。調景嶺站搜尋結果顯示 588 米。預覽為 941 米、27 分鐘、11 個路標，另有大眾運輸、叫車及取消。詳情按路段列出 8 條指引，頂底均可返回，底部可出發。導航截圖顯示校準精度約 6 米、下一路標和距終點 900 米。

**使用影響及證據限制**　由多張截圖重組，未見連續按鍵。搜尋距離的計法未標明，路標數與指引條數亦屬不同欄位。官方稱最多三條候選，這組只見一條。

**如何核對**　用旁白逐項讀出距離所指、道路、路段和出發按鈕，核對兩條進入路徑及取消後焦點。

</details>

<a name="eitem11"></a>

<details>
<summary><b>11　外部分享遇到進行中的任務</b>　·　教學</summary>

導航 · S04、S07 · 商店 1.7.2

**操作流程與分支**

1. 外部分享地址或地圖連結
2. 回到 App
3. 檢查目前任務
4. 預覽或稍後搜尋

**資料顯示**　按使用幫助，幫助涵蓋 Apple、高德、Google、百度及通訊軟件。未自動返回時可於 30 分鐘內切回。有導航時先選繼續或結束再查新路線。錄製中暫存到最近目的地，完成後再搜尋。

**使用影響及證據限制**　一般分享可以省略重新輸入。最重要的分支是保留原任務。超時、同時收到兩個地址、無法解析連結的處理未知。

**如何核對**　以公開地點測試取消切換、保留原導航、錄製中收到新地址，檢查原進度有否丟失。

<details>
<summary>查看截圖 · S04 · 外部分享遇到進行中的任務</summary>

![S04 · 外部分享遇到進行中的任務](assets/research/s04.jpg)

</details>

</details>

<a name="eitem12"></a>

<details>
<summary><b>12　偏離路線、轉彎預告與重複提示</b>　·　教學</summary>

導航 · IMG 2584、2585、2580 · S07

**操作流程與分支**

1. 偏離
2. 提示下一點
3. 持續偏離
4. 確認重算或保留原路

**資料顯示**　教學分開短暫繞行及較大且持續的偏離。可用畫面或已啟用的點頭／搖頭回應。熟路會提示回原路。預告、鏡頭見路口和地圖折點可於不同時刻發聲。

**使用影響及證據限制**　實際轉角可能早於地圖折點，轉完仍收到重複提示。這是開發者描述的可能情況，未量得觸發距離、秒數、逾時預設或誤報率。

**如何核對**　以既有片段對齊三個時間點，包括預告、真實轉角和轉完後首句，記錄拒絕重算會否再次追問。

<details>
<summary>查看截圖 · IMG 2584 · 偏離路線、轉彎預告與重複提示</summary>

![IMG 2584 · 偏離路線、轉彎預告與重複提示](assets/research/img2584.jpg)

</details>

</details>

<a name="eitem13"></a>

<details>
<summary><b>13　交通燈、斑馬線與方向修正</b>　·　官方</summary>

導航 · IMG 2577、2589 · S15 · 商店 1.7.3

**操作流程與分支**

1. 教學中的路口提示
2. 確認燈號資訊來源
3. 方向糾偏與結束待核

**資料顯示**　教學提到反光及拍到其他方向燈號的風險。1.7.3 更新列出裝置端斑馬線方向糾偏，預設開啟，可在實驗功能改動，並有升級確認頁。S15 只有三項佩戴及手勢設定。

**使用影響及證據限制**　未拍到新開關或實際糾偏。燈號辨識、斑馬線方位、確認能否過路及確認完成過路，是不同判斷。官方亦指提示只供參考。

**如何核對**　只需新版設定截圖或過街模擬聲音，核對預告、修正、結束的措辭。毋須實地過路測試。

</details>

<a name="eitem14"></a>

<details>
<summary><b>14　終點附近找入口與保存行程</b>　·　教學</summary>

導航 · IMG 2578 · S07 · 商店 1.7.2

**操作流程與分支**

1. 接近目標
2. 詢問找入口
3. 繼續原路或轉入找入口
4. 考慮保存

**資料顯示**　模擬寫明大型地點約 60 米內如提早看見招牌或大門，可能先詢問是否改為找入口。描述包括門的方向、類型及進入方式。提前結束亦可能儲存已走的一段。

**使用影響及證據限制**　這個距離是有條件的教學例子。未能確認多個相似門口、認錯入口、拒絕轉換後的處理。未見由入口自動接到店舖的定位。

**如何核對**　記錄詢問原句、保留導航選項、未找到入口時的返回方法及取消儲存有否改動路線。

</details>

<a name="eitem15"></a>

<details>
<summary><b>15　錄路者的 19 個操作</b>　·　截圖</summary>

錄路 · S06 · IMG 2581 · V 00:54

**操作流程與分支**

1. 錄製新路線
2. 檢查軌跡
3. 加路標
4. 復原或繼續
5. 儲存或離開

**資料顯示**　畫面顯示精度 19 米、3 秒、0 米、0.0 km/h、1 軌跡點及 0 路標。頂列為離開、儲存、復原。下方 4 行依次為梯級／路口／門口／廁所，行人隧道／行人天橋／巴士站／停車場，左轉／左前／右前／右轉，左繞／右繞／錄音／文字。

**使用影響及證據限制**　分類鍵省去部分輸入，但 19 個控制的旁白滑動成本未知。「左前」是斜向，「左繞」用於繞開，選錯會影響重行。未見復原對象及離開確認。

**如何核對**　先用同一類路標加一次、復原、再補文字，對照路標數和讀音。核對未儲存離開有否確認，保留原有路線。

</details>

<a name="eitem16"></a>

<details>
<summary><b>16　日常重行與熟路更新</b>　·　錄影</summary>

錄路 · R2 00:00–00:09 · R3 00:00–00:05 · S13 · IMG 2580 · 商店 1.7.2

**操作流程與分支**

1. 我的路線
2. 更多選單
3. 標註錄製姿態
4. 選胸前掛繩
5. 返回清單

**資料顯示**　兩條路線各有 4 和 5 個路標，均為 0 米。R2 清單後出現路標指示，稍後顯示等待定位。R3 更多選單提供改名、標註錄製姿態、刪除和取消。可選手持直屏、胸前掛繩（倒掛）、掛脖支架（橫屏）或返回。片末首項已顯示胸前掛繩。教學稱可跳過規劃詳情，佩戴不符時先確認，可手動補標，終點詢問寫入。若明顯較快可提出升級，並告知佩戴方式變更。

**使用影響及證據限制**　標註可供下次辨認佩戴姿態，未證實會改動定位計算。兩條 0 米記錄未能證明可正確重行。未見重開後保存、拒絕升級或保留舊版的結果。

**如何核對**　以測試路線核對保存後重新開啟、路標出現順序、拒絕更新後原路是否仍可選。

</details>

<a name="eitem17"></a>

<details>
<summary><b>17　獨立室內導航與室內輔助的分別</b>　·　用戶確認</summary>

室內 · 用戶補充 · S06、S07、IMG 2578、2582、2587

**功能界線**　用戶確認瞰見聆境 1.7.2 沒有獨立室內導航。領路通則可由「路線導航」直接選「室內導航」，從商場內開始搵舖。

**仍可在室內使用的輔助**　R1 在房內有物件提示，R2 可進入場景載入畫面。教學另有升降機讀層。找建築物入口、環境描述、讀層各有用途，均不能單獨證明有完整到店路線。

**比較方法**　GPS 錄路歸入戶外。獨立找店、戶外接續及跨樓層帶路分開評估，領路通仍需實際驗證路線。

[查看第 9 項比對](#citem9)

</details>

<a name="eitem18"></a>

<details>
<summary><b>18　升降機讀層、收藏及再次乘搭</b>　·　教學</summary>

室內 · IMG 2582、2583 · S05 · 商店介紹、1.7.3

**操作流程與分支**

1. 開啟樓層辨識
2. 對準顯示器
3. 聽樓層與亮燈按鈕
4. 退出
5. 核對起訖樓層再收藏
6. 同一部升降機選記錄

**資料顯示**　教學稱常規避障暫停，未見顯示器會提示調整姿勢。再按樓層按鈕退出並恢復。記錄可左滑或用旁白轉子改名、刪除。官方稱再次選用同一部升降機記錄可按氣壓變化離線提醒。1.7.3 提及有新結果時中斷未辨識提示。

**使用影響及證據限制**　亮燈代表選擇，樓層顯示代表讀值。兩者都不能確認已停穩開門。未見離開升降機後辨認朝向和繼續去店舖。

**如何核對**　分開核對首次辨識、讀錯時取消收藏、已有記錄提醒及退出後常規提示是否恢復。優先用模擬或已有片段。

<details>
<summary>查看截圖 · IMG 2582 · 升降機讀層、收藏及再次乘搭</summary>

![IMG 2582 · 升降機讀層、收藏及再次乘搭](assets/research/img2582.jpg)

</details>

</details>

<a name="eitem19"></a>

<details>
<summary><b>19　快速調整與長期設定</b>　·　錄影</summary>

設定 · R1 00:04–00:11 · R2 00:11–00:18 · V 00:57–01:12 · S02、S11、S14

**操作流程與分支**

1. 探索或導航
2. 開啟當前模式參數
3. 調整並聽取選項
4. 完成
5. 返回相機

**資料顯示**　兩個模式共用周圍物體提示、路面通行提示、懸空障礙物碰撞預警、場景描述等級。導航多出路口轉彎輔助及導航提示等級。R2 約 12 秒顯示近距、開啟、近距、簡短・頻繁、開啟、適中。其後可聽到頻繁、少、適中等選項。S11 見 1 倍、金屬、場景本機、Apple 優先、方位詞、偏離開啟 1 分鐘，另有實驗功能、反饋、使用幫助、聯絡、贊助與評分。

**使用影響及證據限制**　R1、R2 在 VoiceOver 關閉時仍聽到參數選項讀音，並見圓點改變。可確認 App 提供語音回饋，未見實際手勢。相同項目跨模式有否共用數值、重開有否保留待查。

**如何核對**　只改一項，完成後重開面板，再切到另一模式核對旁白讀到的選項值。

<details>
<summary>查看截圖 · S14 · 快速調整與長期設定</summary>

![S14 · 快速調整與長期設定](assets/research/s14.jpg)

</details>

</details>

<a name="eitem20"></a>

<details>
<summary><b>20　倒掛、橫屏與 AirPods</b>　·　截圖</summary>

設定 · S03、S15–S18 · V 00:25–00:33

**操作流程與分支**

1. 設定
2. 實驗功能
3. 選佩戴方式或頭部手勢
4. 校準或返回

**資料顯示**　S15 顯示倒掛開、橫屏及手勢關。倒掛頁可改相機離地及距頭頂高度，預設 105 和 70 公分，可恢復預設。橫屏說明提到橫放固定約一秒切換。手勢頁列點頭兩次確認、搖頭兩次拒絕、左傾入場景、右傾退出。

**使用影響及證據限制**　倒掛黑屏防觸與系統鎖屏的相機狀態有別。頁面提到日後才加入個人動作幅度校準。未見佩戴、誤觸或耳機斷線實測。

**如何核對**　比較有／無耳機的畫面後備鍵，同一操作只回應一次。檢查高度修改與恢復預設的旁白數值。

<details>
<summary>查看截圖 · S16 · 倒掛、橫屏與 AirPods</summary>

![S16 · 倒掛、橫屏與 AirPods](assets/research/s16.jpg)

</details>

</details>

<a name="eitem21"></a>

<details>
<summary><b>21　相機偏離、關閉相機計時與鎖屏</b>　·　截圖</summary>

恢復 · R1 00:16 · R4 00:00–00:06 · 圖 B · IMG 2588 · S11 · V 00:48 · 商店 1.7.3

**操作流程與分支**

1. 相機偏離或遮擋
2. 暫停偵測
3. 逾時關相機
4. 扶正或點狀態恢復

**資料顯示**　R1 後段出現舉起手機對準方向的提示。R4 有暫停遮罩，觸發原因未明。圖 B 顯示開啟／關閉及 30 秒、1 分鐘、2 分鐘、永不關閉，當刻選開啟和 1 分鐘。按文字，計時從暫停持續時計。教學說鎖屏保留路線語音，周邊避障、燈號和場景暫停。

**使用影響及證據限制**　未見完整一分鐘倒數。靜止、暫停偵測、關相機和系統鎖屏不可混為一談。1.7.3 列出夜間誤判遮擋修正，未核實改善程度。

**如何核對**　記錄遮擋、首次暫停、相機關閉、扶正及第一個有效結果各自時間，分開確認自動和手動恢復。

</details>

<a name="eitem22"></a>

<details>
<summary><b>22　GPS 等待、弱訊號與指南針干擾</b>　·　錄影</summary>

恢復 · R2 00:04–00:09 · 圖 A · S05、S12 · IMG 2586、2587

**操作流程與分支**

1. 等待定位
2. 檢查精度與方向
3. 校準或提示受干擾
4. 恢復待核

**資料顯示**　R2 先出現路標距離，之後顯示等待 GPS，再回到相機畫面而路線資訊消失。圖 A 仍在取 GPS，下一路標和終點距離均等待計算，新增路標已展開。S05 弱訊號仍有附近地點，S12 校準時已有距離。三張圖片屬不同時刻。

**使用影響及證據限制**　幫助將位置不足與方位受磁場干擾分開，後者可用連續位置重新估向或重新校準。不能把三張圖排成一次成功恢復。

**如何核對**　同一段片核對等待時加標記會被阻止、暫存還是套入舊位置，再記錄恢復後距離與方位何時更新。

</details>

<a name="eitem23"></a>

<details>
<summary><b>23　離線模型、雲端及效能</b>　·　錄影</summary>

設定 · V 00:20、00:54–01:11 · S11 · 商店介紹 · 協議

**操作流程與分支**

1. 選下載或雲端
2. 背景下載
3. 檢視目前模式
4. 確認可用性

**資料顯示**　設定文字標示約 1.7 GB，下載期間先用雲端，完成後自動切換。片中聽到開始下載，約 58 秒見 10% 及雲端，探索時 11% 與模型載入同時出現。S11 另見本機模式。

**使用影響及證據限制**　載入遮罩沒有標識模型名稱，無法證明它與下載進度屬同一項。協議描述本機視覺語言模型與雲端上傳壓縮圖像到伺服器再由通義千問分析。實際服務版本、斷網回退和耗電未量度。

**如何核對**　同一靜物比較下載中、本機完成及斷網狀態，記錄按鍵至首句、失敗後提示、取消時間及裝置溫度變化。

</details>

<a name="eitem24"></a>

<details>
<summary><b>24　記錄反饋、資料上傳與刪除</b>　·　錄影</summary>

設定 · V 00:23、00:58 · S11 · 商店私隱、1.7.0 · 協議

**操作流程與分支**

1. 選擇開關
2. 顯示反饋入口
3. 主動觸發
4. 錄音及附加資料

**資料顯示**　設定說明預設關閉，錄影稍後可見已開啟。畫面說明可錄 30 秒語音，連同先前 60 秒畫面、位置及感測資料上傳，雲端最長保留 90 天。商店披露可能連結身份的資料包括位置、環境掃描、使用者 ID 和付款資料。

**使用影響及證據限制**　未見實際送出。協議另述由捷徑等觸發的診斷日誌在問題解決後 90 天內刪除，起算點與介面不同，未證實是同一渠道。離線場景也不代表所有反饋只留本機。

**如何核對**　毋須傳送房間影像。先核對說明是否讀出上傳範圍、關閉後按鈕是否消失，以及可否從聯絡入口提出刪除要求。

<details>
<summary>查看截圖 · S11 · 記錄反饋、資料上傳與刪除</summary>

![S11 · 記錄反饋、資料上傳與刪除](assets/research/s11.jpg)

</details>

</details>

<a name="eitem25"></a>

<details>
<summary><b>25　廣東話播報、VoiceOver 與聲音重疊</b>　·　錄影</summary>

設定 · R1 00:12–00:18 · R2 00:04–00:09 · R4 00:06 · V 00:57 · 商店無障礙、1.7.2、1.7.3

**操作流程與分支**

1. 按模式調整提示
2. 聽選項
3. 返回相機
4. 聽物件、路況及路標
5. 結束任務

**資料顯示**　R2 聽到前往路標、不可通行、到達廁所等語句，部分重疊。R4 終止後聽到廣東話確認。商店列明支援旁白，版本說明提到路線預覽焦點、弱 GPS 提示及跨語言口音。

**使用影響及證據限制**　R1–R4 使用手機喇叭，VoiceOver 關閉。R2 的重疊可在旁白關閉時發生，尚未確定 App 如何排定各句的播放時間。當物件、導航和警告同時播出，單靠聽覺可能難以分辨要停下還是繼續。未取得視障使用者評價或完整優先規則。

**如何核對**　保留手機喇叭輸出，用同一段模擬分別關閉和開啟 VoiceOver，核對彈窗標題、逐項焦點、取消後焦點，並逐句記下何時被打斷、是否重播及是否仍合時。

</details>

<a name="eitem26"></a>

<details>
<summary><b>26　相機狀態有歧義與終止導航</b>　·　錄影</summary>

恢復 · R4 00:00–00:06 · 圖 B

**操作流程與分支**

1. 導航畫面
2. 暫停遮罩
3. 終止導航？
4. 取消或終止
5. 回到導航選單

**資料顯示**　頂部「偵測中」的秒數由 13 秒變至 19 秒，中央一度同時顯示「檢測已暫停」。仍見下個路標 75 米及終點 901 米。約 4 秒出現確認，約 6 秒回到三個入口並聽到「導航已結束」。

**使用影響及證據限制**　可觀察到兩個不同狀態文字，可能指不同工作。未見觸發暫停的原因，不能據此確定鏡頭是否關閉、GPS 是否更新或避障仍在執行。語音確認的是導航結束。

**如何核對**　固定手機、記錄遮擋前後的狀態和旁白。分兩次核對取消及終止，檢查焦點、路線及物件提示各自的去向。

</details>

<a name="eitem27"></a>

<details>
<summary><b>27　導航中新增路標與專用錄路頁</b>　·　截圖</summary>

錄路 · 圖 A · S06 · R4

**操作流程與分支**

1. 導航分頁
2. 新增路標
3. 選類別或取消
4. 寫入結果待核

**資料顯示**　圖 A 顯示 GPS 等待中，面板有三行共 12 個選項，另有取消。第一行為梯級、路口、門口、廁所。第二行為行人隧道、行人天橋、巴士站、停車場。第三行為左繞、右繞、錄音、文字。S06 另見左轉、左前、右前、右轉及三個管理鍵。

**使用影響及證據限制**　同一類路標的排列相近，但圖 A 沒有專用轉向一行。無法確認由哪個按鈕打開、GPS 未定時能否寫入，或自動生成轉向。

**如何核對**　在測試路線上先取消，再選同一類別，比對路標數、語音確認、儲存與重開後的位置。

</details>

[返回研究索引](#top)

<a name="media"></a>

## 真機證據 · 12 項

V 是 12 月 16 日錄影。R1 至 R5 是翌日房內操作，使用手機喇叭，VoiceOver 關閉。時間碼按各片起點計算。此處提供觀察紀錄，沒有內嵌原片。

| 代號 | 錄影時間 | 主要任務 |
| --- | --- | --- |
| [V](#v) | 12 月 16 日 · 06:38:16 | 瞰見聆境 · 首次使用 |
| [R1](#r1) | 12 月 17 日 · 06:19:46 | 瞰見聆境 · 探索 |
| [R2](#r2) | 12 月 17 日 · 06:22:51 | 瞰見聆境 · 我的路線 |
| [R3](#r3) | 12 月 17 日 · 06:26:10 | 瞰見聆境 · 改錄製姿態 |
| [R4](#r4) | 12 月 17 日 · 06:26:50 | 瞰見聆境 · 終止導航 |
| [R5](#r5) | 12 月 17 日 · 06:32:25 | 領路通 · 多項任務 |

<a name="v"></a>

<details>
<summary><b>V　瞰見聆境 · 首次使用</b>　·　錄影</summary>

12 月 16 日 · 06:38:16　00:01–14 條款及權限

| 片內時間 | 觀察 |
| --- | --- |
| 00:01–14 | 條款及權限 |
| 00:14–36 | 七步設定 |
| 00:35–48 | 模擬與幫助 |
| 00:48–01:12 | 探索、導航、設定和模型進度。 |

[首次啟動與權限](#eitem1) · [七步偏好與完成分流](#eitem2) · [三分頁與首次引導](#eitem4)

</details>

<a name="r1"></a>

<details>
<summary><b>R1　瞰見聆境 · 探索</b>　·　錄影</summary>

12 月 17 日 · 06:19:46　00:00–02 相機及地點摘要

| 片內時間 | 觀察 |
| --- | --- |
| 00:00–02 | 相機及地點摘要 |
| 00:04–11 | 四列參數與選項聲音 |
| 00:12–18 | 返回，聽到瓷碗、不可通行、水杯等，末段提示舉機對準。 |

[即時物件與地圖地點同屏](#eitem5) · [快速調整與長期設定](#eitem19) · [相機偏離、關閉相機計時與鎖屏](#eitem21)

</details>

<a name="r2"></a>

<details>
<summary><b>R2　瞰見聆境 · 我的路線</b>　·　錄影</summary>

12 月 17 日 · 06:22:51　00:00–04 兩條 0 米路線

| 片內時間 | 觀察 |
| --- | --- |
| 00:00–04 | 兩條 0 米路線 |
| 00:04–09 | 出現約 20 米路標提示，幾句語音相疊，再顯示等候 GPS |
| 00:11–18 | 六列導航參數 |
| 00:20–25 | 回到相機、場景準備及載入。未錄到完整描述。 |

[日常重行與熟路更新](#eitem16) · [GPS 等待、弱訊號與指南針干擾](#eitem22) · [廣東話播報、VoiceOver 與聲音重疊](#eitem25)

</details>

<a name="r3"></a>

<details>
<summary><b>R3　瞰見聆境 · 改錄製姿態</b>　·　錄影</summary>

12 月 17 日 · 06:26:10　00:00–01 路線管理

| 片內時間 | 觀察 |
| --- | --- |
| 00:00–01 | 路線管理 |
| 00:03 | 三種姿態 |
| 00:05 | 第一條路線顯示胸前掛繩，4 路標、0 米。未辨出清晰語音。 |

[倒掛、橫屏與 AirPods](#eitem20) · [日常重行與熟路更新](#eitem16)

</details>

<a name="r4"></a>

<details>
<summary><b>R4　瞰見聆境 · 終止導航</b>　·　錄影</summary>

12 月 17 日 · 06:26:50　00:00–03 同見偵測計時及暫停遮罩

| 片內時間 | 觀察 |
| --- | --- |
| 00:00–03 | 同見偵測計時及暫停遮罩 |
| 00:04 | 終止確認 |
| 00:06 | 回到三項導航選單，聽到結束提示。 |

[相機狀態有歧義與終止導航](#eitem26)

</details>

<a name="r5"></a>

<details>
<summary><b>R5　領路通 · 多項任務</b>　·　錄影</summary>

12 月 17 日 · 06:32:25　00:00–20 首頁、辨識、場景許可、提示設定、問一下

| 片內時間 | 觀察 |
| --- | --- |
| 00:00–20 | 首頁、辨識、場景許可、提示設定、問一下 |
| 00:22–26 | 智能閱讀開鏡、取景及返回 |
| 00:29–40 | 路線預覽、等待 GPS、草稿 |
| 00:44–01:04 | 商場清單至確認分叉 |
| 01:09–24 | 預覽變黑、核對提示、切換 App 及恢復 |
| 01:25–28 | 收結錄路並返回清單。 |

拍攝者確認智能閱讀開鏡時手機畫面正常。01:14 是商場錄路的另一段預覽，當時手機實況未核實。

[即時物件辨識](#item2) · [閱讀黑畫面](#read-open) · [室內錄路及同層定位](#item9) · [商場預覽](#preview) · [房間反例](#techt3room)

</details>

<a name="shot27"></a>

<details>
<summary><b>07　圖 A · 新增路標面板</b>　·　截圖</summary>

12 月 17 日 · 06:14:06 · 截圖文字紀錄

GPS 等待期間，三行共 12 個選項，另有取消。畫面未顯示寫入結果。

[查閱操作分析](#eitem27)

</details>

<a name="shot21"></a>

<details>
<summary><b>08　圖 B · 相機偏離暫停偵測</b>　·　截圖</summary>

12 月 17 日 · 06:19:01 · 截圖文字紀錄

已選「開啟」及「1 分鐘」。可選 30 秒、1 分鐘、2 分鐘或永不關閉。未見計時結束及恢復的連續操作。

[查閱操作分析](#eitem21)

</details>

<a name="sources"></a>

<details>
<summary><b>09　檔名、截圖編號、商店版本及私隱來源</b>　·　索引</summary>

錄影代號可用檔名日期與時間查回。V 為 ScreenRecording_12-16-2026 06-38-16_1.MP4。R1 至 R5 對應 ScreenRecording_12-17-2026 及本節各片的時間。本輪按檔名時間與大小對應本機副本。圖 A 為 12 月 17 日上午 6.14.06 新增路標，圖 B 為 6.19.01 相機偏離暫停偵測。

原始壓縮檔內，IMG 代號沿用 2574、2576–2578、2580–2591。S01 至 S18 依次對應 12 月 16 日上午螢幕截圖的時間。

| 截圖與時間 | 截圖與時間 | 截圖與時間 |
| --- | --- | --- |
| S01　6.49.32 | S02　6.49.47 | S03　6.49.56 |
| S04　6.50.04 | S05　6.53.23 | S06　6.54.06 |
| S07　6.54.33 | S08　6.55.11 | S09　6.55.34 |
| S10　6.55.46 | S11　6.59.36 | S12　7.01.05 |
| S13　7.02.41 | S14　7.04.02 | S15　7.04.47 |
| S16　7.05.07 | S17　7.05.26 | S18　7.05.48 |

[香港 App Store · 瞰見聆境](https://apps.apple.com/hk/app/%E7%9E%B0%E8%A6%8B%E8%81%86%E5%A2%83-%E7%A9%BA%E9%96%93%E9%9F%B3%E8%A8%8A%E5%B0%8E%E7%9B%B2%E5%8A%A9%E6%89%8B/id6754217576?l=zh-Hant-TW) 的產品介紹、版本記錄、私隱及輔助使用披露以開發者說明處理。V 約 00:55 的商店畫面見 1.7.2，當時查閱商店見 1.7.3，新增過街方向修正及最近 20 則通知等說明。拍攝者回覆「1.72」，按版本格式記為 1.7.2，適用於 12 月 17 日 R1–R4。1.7.3 的新增及修正只列作後續官方說明，不計入房內實測。另查閱[開發者協議及私隱說明](https://ua.stepsense.cn/)，畫面所列日期為 2026 年 1 月 6 日。

本輪只根據原始聲畫、公開說明、裝置紀錄及程式作判斷。本頁只保留時間碼及部分截圖，沒有嵌入完整錄影。程式連結以最相符提交定位，有關版本差異見[版本對照](#version)。

</details>

<a name="version"></a>

<details>
<summary><b>10　1.12.3（36）裝置與程式版本對照</b>　·　版本紀錄</summary>

38527ae 是研究候選，無法單憑版本號證明實機與某次提交完全一致。

**01　裝置紀錄**　2026 年 12 月 15 日 13:28（香港時間）留存的 devicectl 查詢成功，顯示「領路通」1.12.3（36）。裝置識別碼與本機安裝工具相符。今次未能連線即時重查。

**02　原始碼比對**　編譯目錄與 [GitHub 38527ae](https://github.com/actiondarr/pathguide/tree/38527ae4a87f4747d32a8ab74e42799c340036e9/app) 比對，333 個追蹤檔案有 332 個完全一致。唯一差異是 pubspec.yaml 內的版本由 1.12.2+32 改為 1.12.3+36。

**03　核對範圍**　已掃描 127 個 Dart 檔案的引用關係及盤點 19 個 iOS Swift 檔案，抽查主要操作路徑。尚未逐檔讀完。此版本核對步驟未量度真機表現，離線實驗另列。

**有兩個服務需要另外核對**　手機會呼叫 [analyzeMenu](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_ai.dart#L98) 及 [interpretRecognitionQuestion](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/question_intent.dart#L82)。在 [該提交的後端](https://github.com/actiondarr/pathguide/tree/38527ae4a87f4747d32a8ab74e42799c340036e9/backend/functions) 未找到相應實作。本機另一份開發目錄有同名函數，但未核實實際部署版本。R5 未展示這兩個服務的完整請求，部署狀態仍待查證。

</details>

<a name="read-open"></a>

<details>
<summary><b>11　智能閱讀開鏡與黑畫面</b>　·　用戶確認</summary>

R5 · 00:22–00:24　手機正常，錄影的黑色過場未證明故障。

用戶確認手機實際畫面正常，只有錄影呈黑，不列作閱讀相機故障。重看 R5。00:22.20 見「正在開啟相機或相簿」和過場黑色區域，00:22.27 已見房內局部影像，00:22.67 見拍攝介面，00:24 回到閱讀頁。抽幀時間並非啟動耗時測量。這段未見持續停在全黑，也沒有送出圖片。約 01:14 是另一段商場錄路預覽，該段手機實際顯示情況待核對。

普通模式會開系統相機，VoiceOver 啟用時走語音取景。先分開測冷啟動、辨識後切換、導航後切換、取消再入及背景返回。記錄可見影像與可拍攝時間，若無影像，核對手機畫面與錄屏是否一致、有沒有聲音、能否取消或改選相片。取得相片後才另測朗讀及查價。

[閱讀證據](#item12) · [menu_page.dart · 92](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L92) · [MenuPlugin.swift · 221](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/MenuPlugin.swift#L221)

</details>

<a name="preview"></a>

<details>
<summary><b>12　商場錄路預覽變黑</b>　·　待核實</summary>

R5 · 約 01:14　仍見操作鍵，未能證明持續收到影格。

R5 約 01:14 的預覽變黑時仍見「拍分叉」「拍店門」。按程式，這組控制只在頁面認為相機運行中才出現。這縮窄了排查範圍，但沒有證明相機仍有新影格。現有擷取流程會把部分失敗轉成空結果，錄路頁可能只提示取景不清。

[mall_record_page.dart · 175](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L175) · [mall_record_page.dart · 429](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L429) · [mall_record_page.dart · 483](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L483) · [mall_camera.dart · 172](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_camera.dart#L172) · [mall_camera.dart · 199](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_camera.dart#L199) · [RouteCameraPlugin.swift · 390](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L390) · [RouteCameraPlugin.swift · 437](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L437)

下次重現時，按相同時間碼對照預覽是否仍連接、新影格序號和時間、相機使用者、相機中斷及擷取回應。不必記錄原始照片。若影格仍更新，查預覽綁定及畫面內容。若影格停滯，查相機中斷、工作切換及回前景。若畫面正常但無定位，另查影像質素與地標比對。

</details>

[返回研究索引](#top)

<a name="lab"></a>

## 技術實驗 · 21 項

區分測試集報表、權重驗證紀錄、合成輸入與 Mac CPU 實驗。容量、角度和深度以對照表呈現。第 15 項保留兩個模型全部 50 輪數值。

| 比較項目 | YOLO11s | YOLO26s |
| --- | --- | --- |
| 測試集精確率 | 91.40% | 88.79% |
| 測試集召回率 | 85.49% | 88.31% |
| Mac CPU 單張前向推理中位數 | 49.47 ms | 56.39 ms |

兩個模型在三張房內畫面都曾誤判斜道。Mac 時間不能代替 iPhone 的端到端延遲。

<a name="tests10"></a>

<details>
<summary><b>01　GPS 反覆、相似樓層與走廊失位</b>　·　離線重現</summary>

9 組邏輯檢查和 1 組畫面模擬。異常仍存在，不能把成功重現當作已修正。

**同一走廊，改變到達分叉時間**

4–5 秒　右轉 → 6 秒　失位 → 7–10 秒　重新取證後右轉

合成輸入每秒重播接近位置。停留時間並非唯一變數，詳見下方對照組。

使用同一提交的臨時副本和既有測試資料，未改 App。1 組 Flutter 畫面測試用模擬位置及相機，9 組邏輯檢查涵蓋下列情境。重跑只計一次。沒有在 iPhone 上行走、啟動實體相機或測量推理速度。

**可重現的輸入、結果及產品影響**

| 檢查 | 觀察 | 處理 |
| --- | --- | --- |
| 戶外 GPS 與辨識 | 手動開啟後，模擬精度值按 26 → 5 → 26 → 5 米交替。畫面開關一直開啟，但模擬辨識來源釋放兩次，累計建立三次。 | 將使用者偏好、相機實際狀態和導航定位分開。戶外定位轉弱不應自行關鏡。 |
| 定位界線 | 精度值 25 米、年齡 10 秒仍可用。只改至 25.1 米或 10.001 秒均被拒。 | 在入口前後重試，尤其定位剛失效時。此處是規則，並無量度 GPS 真實誤差。 |
| 兩層路網重開 | 兩層資料經 toMap 及 fromMap 後，直接跨層查路得到空值，建立跨層導航會拋錯。上層同層路徑可用，封閉後只影響該段。 | 改動須涵蓋查路、導航建立與畫面預選。此測試只驗記憶體序列化，尚欠新資料格式的加密儲存重開。 |
| 兩層出口相似 | 模擬特徵差值 2 和 2.5，數值小較相似。只提交上層候選就選中上層。兩層同時提交則判定模糊，缺一項則沒有有效匹配。 | 跨層核對須保留兩層候選和完整性檢查。現有同層比對不能獨自確認樓層。 |
| 路網容量 | 兩層合共 64 個起點參照可建立，65 個會被拒。這是資料結構試驗。 | 研究原型預算為起點數 ＋ 2 × 有向路段數 ＋ 店招數，上限 64。兩個起點、六段、四個店招已用 18 個。新增照片另計。 |
| 位置期限 | 起點已確認後無新觀察，5 秒仍定位，5.001 秒呼叫 tick 即失位。 | 實機狀態在下一次檢查才改變。記錄停步後有效地標有否更新，不能把時間差直接當成實地失位時間。 |
| 辨識框方位 | 寬 10% 的框放在 20%、50%、80% 得到左、中、右。中央寬 40% 的框和中心 32% 寬 8% 的框均無方位。 | 語音可保留名稱。另測闊門和邊界跳動，再決定是否修改判斷。 |
| 時間戳 | 以 3 秒前的辨識時間測試會被拒，2.999 秒前只餘 1 毫秒。把開機後計時當作日曆時間亦會被拒。 | 室內曝光用主機時鐘，辨識接收端用日曆毫秒。保留原始曝光及序號，清楚轉換時基，不能用推理完成時間當拍攝時間。 |

**另外兩組走廊試驗 · 點解停得耐反而又有方向？**　先確認起點，再以步數 3 看到接近位置。每秒重播同一接近位置，步數維持 3，到分叉時才改為 6。第一輪以為第 10 秒一定無方向，實際收到右轉。再做對照後發現，失位後的新接近畫面可以重新建立候選。

**合成每秒一次觀察 · 由第一次接近至分叉**

| 時間 | 分叉當刻 | 原因 |
| --- | --- | --- |
| 4、5 秒 | 右轉 | 原有接近證據及移動仍有效。 |
| 6 秒 | 失位，無方向 | 該次先檢查逾時並清除接近證據，剩下分叉畫面。 |
| 7 至 10 秒 | 先失位，到分叉再右轉 | 失位後又看到接近位置，之後收到分叉及新的步數差。 |

第 10 秒的對照組中，期間沒有匹配、零步增量、只多一步、最後仍是接近畫面，四種均沒有方向。研究原型允許新證據恢復。這不證明真機一定錯轉。須在實地記錄影格和步數先後，尤其是停步、步數遲到、相似分叉及轉身。**最低驗收條件** 　不能只靠舊步數或同一畫面發出新轉向。

[route_progress.dart · 186](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/route_progress.dart#L186) · [frame_region.dart · 13](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/frame_region.dart#L13) · [vision_source.dart · 36](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/vision_source.dart#L36) · [mall_map.dart · 286](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L286) · [mall_navigation.dart · 159](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L159) · [mall_navigation.dart · 410](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L410) · [mall_navigation.dart · 556](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L556) · [mall_navigation_test.dart · 52](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/test/mall_navigation_test.dart#L52)

</details>

<a name="ab"></a>

<details>
<summary><b>02　GPS 波動與共用鏡頭的後續結果</b>　·　A／B 紀錄</summary>

以下是匯入前的本機 A／B 工作副本紀錄。匯入後的回歸結果見[開發與驗收](DEVELOPMENT.md#stage-0)。

| A · 同一模擬序列內建立辨識來源的次數 | 數值 |
| --- | --- |
| 修正前 | 3 次 |
| 修正後 | 1 次 |

**A · 模擬定位精度波動**　26 → 5 → 26 → 5 米，辨識開關一直開啟。修正後整段只建立一個來源，方向可用性依序為否、是、否、是。

**B · 共用影格**　本機測試涉及相機串流、過期回呼、語音優先及開關切換。模擬攝影機與合成影格未能驗證真機並行時的延遲或耗電。

本機 local/ab-camera 以 f17d546 為起點，與早期 38527ae 研究樣本分開。紀錄來自 2026-12-20 的驗證摘要和 AB-checks 日誌，沒有重新執行。

| 證據 | 通過 | 範圍 |
| --- | --- | --- |
| phase-a3.log | 111 | A 專項 |
| phase-b2.log | 71 | B 專項 |
| verified-ab.log | 840 | Flutter 完整套件，另跳過 8 項 |
| verified-native.log | 70 | iOS 模擬器 |

專項與完整套件重疊，不能相加。測試與無簽署建置成功，未確認手機安裝或實地成效。

</details>

<a name="capacity11"></a>

<details>
<summary><b>03　64 張參考畫面的限制與用量試算</b>　·　離線重現</summary>

建議目標為每個商場 128 張、每層及單次比對各最多 64 張。研究原型仍是兩層合計 64 張。

**估算兩層用量**　研究原型每個起點用 1 張，每條有方向的路段用 2 張，分別為接近及終點，每張店招另計 1 張。共用路段只計一次，另錄回程按新路段計。前後兩個樓層的升降機地標如重用已有參考，不重複計。新增的任何獨立照片放入額外欄。

**單層張數** ＝ 起點數 ＋ 2 × 有向路段數 ＋ 店招數 ＋ 額外參考數。

| 情境 | 出發層 | 目的層 | 總數 | 判讀 |
| --- | --- | --- | --- | --- |
| 兩層各 1 起點、3 段、2 店招 | 9 | 9 | 18 | 原型餘 46 張 |
| 每層 1 起點，分別 15、16 段 | 31 | 33 | 64 | 原型已滿，第 65 張被拒 |
| 兩層各 1 起點、18 段、3 店招 | 40 | 40 | 80 | 原型超額，僅建議方案容納 |
| 兩層合計少於 128，單層超額 | 65 | 33 | 98 | 建議方案仍須分區 |

只檢查張數，未模擬容量、照片質素或延遲。不會改動 App。

**本次三組補充離線檢查 · 1.12.3（36）候選原碼**

| 測試 | 實際結果 | 適用範圍 |
| --- | --- | --- |
| 兩層儲存重開 | 用合成資料分別錄 15 和 16 段，每層 1 個起點。31 ＋ 33 共 64 張，128 份媒體。第 65 張被拒，原 64 張可寫入及重開，兩條同層路均可查。 | 原有加密儲存及測試金鑰，沒有實拍或跨層行走。 |
| 連續儲存 | 第 8 版有 15 張。第 9 次儲存被容量規則拒絕，原第 8 版仍可讀。 | 這是同一路網的歷史版本，與 HTML 版本無關。加張數不會解除限制。 |
| 單次特徵比對 | 64 份特徵有送到模擬通道，65 份由 Dart 拒絕。Swift 也有獨立的 64 份檢查。 | 沒有在 iPhone 實測 Apple Vision 比對速度。 |

**點樣提高上限**

**開發範圍 · 不修改全域 64 常數來代替分層**

| 位置 | 現有約束 | 建議改動 |
| --- | --- | --- |
| 錄路與地圖 | MallRecording 預留路段兩張，MallMap 以全圖參考總數拒絕超過 64。 | 商場專用總上限 128，每層最多 64。錄路前顯示餘額，開始路段前預留兩張，計入未覆核店招。 |
| 儲存與讀取 | 寫入上限 64 張，舊索引只容許 128 份媒體。每張通常有 JPEG 及特徵各一。 | 商場寫入、索引讀回和格式驗證一起改。最多 256 份媒體，仍須檢查每個參考的歸屬及完整性。原有非商場資料保持原規則。 |
| 定位與出𨋢 | 一般定位只提交當層參考。Dart 和 Swift 每批上限均是 64。 | 維持單次 64。出𨋢另組兩層相關出口候選，保留可能混淆的對照。資料缺失或模糊一律停方向。不得只截取最先 64 張。 |
| 步行效能 | 定位頁約每 800 毫秒輪詢，逾 2 秒的影格可被拒。Swift 逐一解碼參考特徵。 | 同路線 16、32、64 張分組，比較辨識開關前後的定位間隔、過期率和語音延遲。若變慢先找原因，勿延長舊證據。 |

**儲存上限比張數更早用盡的情況**　目前每張 JPEG 最多 512 KiB、特徵最多 64 KiB。若兩者都到上限，128 張原始媒體已達 72 MiB，超過每路網 64 MiB 預算。實際檔案大小未量。還有加密封裝及舊版本，另有 256 KiB 文件、2 MiB 目錄與 256 MiB 資料庫上限。儲存前應按實際大小計算，分別提示張數、空間或版本不足。保留舊檔及未完成內容，不自動刪歷史。

**超過 64 張仍不一定改善走廊定位。**  研究原型每段只有一個接近位置，重拍會替換。當時建議先利用可核實的中途地標分段。要在同一路段順序記多個位置，須另設順序、方向及移動驗證。單層超過 64 張的後續方案須保留相似地標和重新定位候選，先在測試路線驗證。

[mall_recording.dart · 166](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L166) · [mall_recording.dart · 250](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L250) · [mall_map.dart · 286](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L286) · [mall_map.dart · 316](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L316) · [route_media.dart · 8](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_media.dart#L8) · [encrypted_route_store.dart · 55](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/encrypted_route_store.dart#L55) · [encrypted_route_store.dart · 337](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/encrypted_route_store.dart#L337) · [encrypted_route_store.dart · 759](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/encrypted_route_store.dart#L759) · [encrypted_route_store.dart · 790](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/encrypted_route_store.dart#L790) · [encrypted_route_store.dart · 824](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/encrypted_route_store.dart#L824) · [route_landmark_client.dart · 102](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_landmark_client.dart#L102) · [RouteLandmarkPlugin.swift · 97](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteLandmarkPlugin.swift#L97) · [RouteLandmarkAnalyzer.swift · 82](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteLandmarkAnalyzer.swift#L82)

</details>

<a name="coreevidence"></a>

<details>
<summary><b>04　192 項測試覆蓋了哪些行為？</b>　·　測試紀錄</summary>

在 38527ae 的臨時副本執行 16 個 Flutter 測試檔。重跑核對同一批項目，沒有重複計數。

| 測試組分布 · 通過項數 | 數值 |
| --- | --- |
| 戶外規劃 | 43 |
| 錄路重行 | 39 |
| 商場 | 38 |
| 辨識語音 | 45 |
| 跨層模擬 | 27 |

**程式測試涵蓋範圍**

| 測試組 | 通過 | 仍要驗證 |
| --- | --- | --- |
| 戶外規劃與辨識 | 43 | GPS 遮擋、兩個入口接近、確認後相機交接。 |
| 戶外錄路與重行 | 39 | 實際偏離、重開、起點面向及路標提示。 |
| 商場定位、錄路與介面 | 38 | 長廊、慢行、店門與相似樓層。當中有測試要求另一層店舖不可點。 |
| 辨識工作階段與語音 | 45 | 兩種語言、喇叭與 VoiceOver 同開，現場聽到的先後。 |
| 跨層控制及模擬 | 27 | 沒有經過真實升降機或兩段正式商場路線。 |

重點核對 mall_page_test.dart 第 509–519 行。現有測試要求顯示「只提供同層路線」、不能按店舖、沒有「開始導航」。日後應保留缺接續的反例，另加兩端完整才可選、資料過期不能用、錯層不能報方向及回到正確出口可恢復。

[mall_page_test.dart · 509](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/test/mall_page_test.dart#L509) · [navigation_recognition_test.dart · 13](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/test/navigation_recognition_test.dart#L13) · [navigation_test.dart · 721](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/test/navigation_test.dart#L721) · [cross_floor_contract.dart · 3](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/cross_floor_contract.dart#L3)

</details>

<a name="coremall"></a>

<details>
<summary><b>05　另一層店舖可見，為何仍不能出發？</b>　·　程式核對</summary>

跨層店舖已能顯示，但無法選擇。要同時處理預選、儲存、尋路及升降機出口核對。

**原有規則** 　普通路段不能連接兩層。尋路以到達路段為單位，查核來向與下一段之間已記錄的轉向。跨樓層搜尋會回傳空值，預選也會因缺路徑而失效。只啟用按鈕無法開始導航。

[mall_map.dart · 252](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L252) · [mall_map.dart · 344](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L344) · [mall_page.dart · 454](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L454) · [mall_navigation.dart · 88](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L88) · [mall_navigation.dart · 431](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L431) · [mall_guidance_page.dart · 139](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L139) · [mall_page_test.dart · 509](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/test/mall_page_test.dart#L509)

</details>

<a name="techt1"></a>

<details>
<summary><b>06　T1 · 相機取得、首幀與恢復</b>　·　程式核對</summary>

取得鏡頭、開始送影格、看見預覽、取得定位證據，是四個獨立結果。

**1.12.3（36）· 38527ae** 　相機有四個使用者，由 CameraCoordinator 排他管理。新要求到達先撤銷舊授權、等候停止確認，再批出新授權。停止期間只保留最近一個等候要求。背景會取消等候，回到前景只容許重新請求。各頁決定是否重開。

**T1 · 按實際入口追查**

| 入口 | 開始與資料來源 | 停止、恢復或缺口 |
| --- | --- | --- |
| 即時辨識／場景 | vision 先開預覽，再載入及核對模型。已有場景取樣和辨識分流。 | 首頁辨識頁會處理權限視窗及按狀態重開。導航的 RecognitionSession 是另一套控制。不可假設兩頁有相同失敗處理。 |
| 戶外規劃／重行／錄路 | 規劃導航在帶路或附近狀態且未被阻擋才開辨識。重行另有開關。錄路頁目前用位置服務，未見持續物件分析。 | 規劃導航轉入室內前停止辨識和戶外任務。若要讓辨識偏好延續，應分開保存使用者意願與目前鏡頭狀態。 |
| 室內導航 | route 取得後置廣角影格，啟動步行取樣。影格連同對應步數、靜止證據送地標比對。 | 停鏡時要求重新定位。回前景會提示已暫停，使用者可按「開相機辨認位置」。模型開關不應再走這條停鏡路徑。 |
| 室內錄路 | route 保留最新影格，按需擷取地標。同行者無需一般 YOLO。 | 已在運行時暫停或中斷會取消未完成段，清除方向、接近相片、段內店招及目前來向。已完成內容可留在當頁草稿，需正式儲存才可依賴重開。 |
| AI 智能閱讀 | menu 一般模式用系統相機，VoiceOver 語音取景會另建一個 AVRouteCaptureDriver。相簿選取不申請相機。 | 語音取景退出先停取樣和相機，再關閉畫面。系統拍攝完成亦要等釋放確認。手機顯示正常、錄影呈黑這項不計入已證實故障。 |
| 測距試驗 | depth 由 ARSession 提供畫面、姿態與深度。 | 中斷時停止，等待模型工作完成。直接啟動此頁同樣會取代 route，不能當作室內導航的附加開關。 |

**需要修正的差異**　VisionPlugin 監聽進入背景，未見與路線相機對等的工作階段中斷及執行錯誤監聽。路線相機把兩種通知合併為 interrupted，Dart 再映射為 paused。建議保留原始原因，分開處理短暫中斷與重新初始化。研究原型路線停止失敗有重試入口，PlatformVision.dispose 則忽略平台釋放錯誤，畫面退出不證明可以重新開鏡。

另一個待測情況是導航中預覽已開，但模型載入失敗。首頁辨識在初始化失敗時會呼叫停止，導航辨識流程會保留來源直到切換或釋放。需測失敗後是否仍佔用鏡頭。建議沒有其他用途就釋放，有定位用途就只停失敗分支。

[CameraCoordinator.swift · 135](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L135) · [CameraCoordinator.swift · 199](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L199) · [AppDelegate.swift · 48](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/AppDelegate.swift#L48) · [VisionPlugin.swift · 117](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L117) · [demo_page.dart · 836](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L836) · [demo_page.dart · 966](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L966) · [platform_vision.dart · 354](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/platform_vision.dart#L354) · [recognition_session.dart · 117](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/recognition_session.dart#L117) · [navigation_page.dart · 138](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L138) · [outdoor_replay_page.dart · 269](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L269) · [outdoor_route_page_state.dart · 121](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_route_page_state.dart#L121) · [RouteCameraPlugin.swift · 358](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L358) · [route_observation_source.dart · 31](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_observation_source.dart#L31) · [mall_guidance_page.dart · 120](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L120) · [mall_record_page.dart · 42](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L42) · [mall_recording.dart · 237](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L237) · [mall_recording.dart · 257](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L257) · [MenuPlugin.swift · 149](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/MenuPlugin.swift#L149) · [GuidedMenuCamera.swift · 76](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/GuidedMenuCamera.swift#L76) · [DepthPlugin.swift · 356](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L356)

</details>

<a name="techt1test"></a>

<details>
<summary><b>07　T1 · 交接、影格與正放姿態</b>　·　模擬輸入</summary>

8 個相機交接情境、3 組影格檢查、正放面向測試。全部符合研究原型邏輯，當中包括不適合產品要求的結果。

在 macOS 以 Swift 6.4.4 從 38527ae 讀取原始碼執行獨立測試。協調器使用可手動觸發的計時器和模擬停止回覆。影格測試只抽出儲存及切換邏輯，像素與時刻用數值代替。面向測試保留原計算，輸入模擬矩陣與重力。未啟動 App、攝影機、GPS 或 iPhone 系統服務，亦未執行整套 RunnerTests。

**結果紀錄 · 同一情境重跑不重複計數**

| 項目 | 操作 | 實際觀察 |
| --- | --- | --- |
| 交接 1–2 | route 使用中請求 vision。另一組在停止期間再請求 menu。 | 第一組等 route 確認停止後才批出 vision。第二組 vision 被取代，只有 menu 獲批。 |
| 交接 3–4 | 觸發停止超時後送出新要求、再補送確認。另一組等待時進入背景。 | 超時使等候失敗，再要求也被阻擋。遲來確認只回到閒置，新要求才獲批。背景取消等候，返回沒有自動重啟。 |
| 交接 5–6 | 明確回覆停止失敗。另一組先進入背景，再要求啟動。 | 停止失敗時 depth 無法接手。背景要求 vision 被拒絕。 |
| 交接 7–8 | CameraLeaseClient 停止過時及其後重試。另一組即時確認停止。 | 超時與遲來確認之前重試均失敗。補回確認後重試成功。另一組立即回到閒置。 |
| 影格 1–3 | 順序送 100 幀、改成 270°、再用新代次接收遲來舊幀及第一張新幀。 | 只保留第 100 幀。改方向清空舊幀。拒收舊代次，新代次序號由 1 開始，但旋轉值仍沿用 270°，直到再次更新。 |
| 正放姿態 | 以同一向北方向、已校準、靜止的理想條件，每 0.1 秒輸入一次，共 11 次。 | 正放得到 0°。戶外重行的起點檢查要求重力 y 小於 −0.8。這項限制獨立於相機旋轉。 |

**設計影響** 　新工作必須收到本次佩戴方向才可以發出方位。測試掛架鬆動再扶正、重新開相機後的首幀。方向未穩定期間仍可讀取可靠物件名稱。將物理佩戴方向與介面方向分開，先把姿態轉到統一座標，再沿用穩定度、校準與時效檢查。不要直接刪除條件。

[CameraCoordinator.swift · 218](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L218) · [CameraCoordinator.swift · 278](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L278) · [RouteCameraPlugin.swift · 145](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L145) · [NavigationPlugin.swift · 11](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/NavigationPlugin.swift#L11) · [outdoor_replay_page.dart · 118](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L118) · [RunnerTests.swift · 36](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/RunnerTests/RunnerTests.swift#L36) · [RunnerTests.swift · 730](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/RunnerTests/RunnerTests.swift#L730) · [正放視野試算](#tech5)

</details>

<a name="techt1b"></a>

<details>
<summary><b>08　T1 · 預覽黑屏與取景失敗的區別</b>　·　診斷假設</summary>

先找出失效的是顯示、取景、影格品質、分析還是應用程式狀態。

R5 約 01:14 仍見「拍分叉」和「拍店門」。目前 route 按 isRunning 回傳 running，未見等待首張有效影格才顯示相機可用。預覽是獨立圖層，取景失敗也可能發生在正常預覽期間。以下為診斷方法，未確定該次原因。

**T1 · 同一時間點需要的證據**

| 觀察 | 下一步核對 | 使用者處理 |
| --- | --- | --- |
| 手機正常，只有錄影呈黑 | 如 R5 閱讀開鏡。另記錄手機能否操作、是否有回饋。 | 不強制重開相機，不歸因於模型或網絡。 |
| running，但沒有首幀或序號停滯 | 分開記錄啟動回覆、首幀及最後影格時間、掉幀、權限及系統中斷。 | 說明「未收到新畫面」。撤回依賴相機的舊結果，提供重試及退出。 |
| 持續有新影格，手機預覽仍黑 | 查看圖層是否連接到現有工作、isPreviewing、視圖尺寸及遮蓋。比較亮度和紋理指標。 | 先重接預覽。能否繼續定位由獨立證據決定。無需立即丟棄錄路工作。 |
| 收到影格，取景不合格 | 現有縮圖平均亮度需在 15 至 240，梯度至少 4。這是程式篩選值，未經現場校準。 | 未夠光、遮擋、缺固定細節分開提示。確認有證據才叫使用者重拍。 |
| 影格合格，分析或資料驗證失敗 | MallCamera 會把空影格、品質失敗及例外收斂成 null。另有 FormatException 會進入籠統核對提示。 | 保留原始失敗分類。模型、分析逾時與重複位置應有不同處理。不要推斷相片必然模糊。 |
| 停止超時 | 協調器預設等 3 秒。失敗後維持封鎖，只有相符的遲來成功確認可以解除。 | 提示尚未停妥，提供重試停止及離開。遲來確認不能自動開啟先前排隊的閱讀或導航。 |

建議只記錄該次工作隨機編號、擷取代次、影格序號、時差、預覽狀態、錯誤分類及播報時機。預設不保存畫面、音訊、文字內容或精確位置。iOS 系統相機不能假定有與自訂預覽相同的監測資料，改記呈現、取消、取得相片及關閉的時間。

[RouteCameraPlugin.swift · 434](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L434) · [RouteCameraPlugin.swift · 520](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L520) · [RouteCameraPlugin.swift · 390](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L390) · [mall_camera.dart · 162](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_camera.dart#L162) · [mall_record_page.dart · 173](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L173) · [route_frame_quality.dart · 40](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_frame_quality.dart#L40) · [CameraCoordinator.swift · 111](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L111) · [閱讀與錄影核對](#read-open) · [Apple · 預覽狀態](https://developer.apple.com/documentation/avfoundation/avcapturevideopreviewlayer/ispreviewing) · [Apple · Session](https://developer.apple.com/documentation/avfoundation/avcapturesession)

</details>

<a name="entrypoints"></a>

<details>
<summary><b>09　五個入口的相機用途</b>　·　程式核對</summary>

**iPhone 版的現行處理**

| 入口 | 物件辨識 | 實際做法與來源 |
| --- | --- | --- |
| 首頁 · 即時物件辨識 | 有 | 實機模式啟動 PlatformVision，畫面疊加辨識框，按提示設定讀物件。　[demo_page.dart · 719](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L719) · [demo_page.dart · 1514](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L1514) · [VisionPlugin.swift · 625](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L625) |
| 戶外步行導航 | 可開，初始關閉 | 有導航任務時見「導航時辨識」。只在合適導航狀態運作，收音、確認結束及背景期間受限制。　[navigation_page.dart · 88](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L88) · [navigation_page.dart · 140](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L140) · [navigation_page.dart · 790](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L790) · [navigation_camera_preview.dart · 20](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_camera_preview.dart#L20) |
| 戶外已錄路線重行 | 可開，初始開啟 | 有獨立辨識開關。須在支援的裝置及有效重行中，暫停、到達或播放路標錄音時會限制運作或讀名。　[outdoor_replay_page.dart · 180](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L180) · [outdoor_replay_page.dart · 195](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L195) · [outdoor_replay_page.dart · 269](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L269) · [outdoor_replay_page.dart · 467](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L467) |
| 室內導航 · 商場搵舖 | 未接入 | MallGuidancePage 經 MallCamera 定期核對路線。會報地標及入口，沒有通用物件結果。　[mall_page.dart · 487](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L487) · [mall_guidance_page.dart · 48](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L48) · [mall_guidance_page.dart · 164](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L164) · [mall_guidance_page.dart · 449](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L449) |
| 商場錄路 · 新增及補錄 | 未接入 | 同用 MallCamera。按操作拍攝起點、沿路相、分叉、店門或店招，供建立路網。　[mall_record_page.dart · 35](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L35) · [mall_record_page.dart · 174](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L174) · [mall_record_page.dart · 484](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L484) |

在戶外按確認轉入室內後，程式先停止戶外辨識和導航，再交出預選商場計劃。室內頁重新取得路線相機，未有啟動物件辨識的步驟。即使剛才室外有播報，室內亦不會自動延續。

[navigation_page.dart · 469](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L469) · [navigation_page.dart · 478](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L478) · [navigation_page.dart · 492](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L492) · [app_shell.dart · 165](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L165) · [app_shell.dart · 175](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L175)

</details>

<a name="conflict"></a>

<details>
<summary><b>10　為何同時開兩個入口會中斷定位？</b>　·　程式核對</summary>

**現有相機只讓一項工作持有使用權**　路線相機用 .route，PlatformVision 初始化會要求啟動預覽，原生辨識用 .vision。兩者預設用同一個 CameraCoordinator。已有工作時，新請求會先要求停止舊工作，確認停止後才交給下一項。這是目前 App 的實作選擇。

[platform_vision.dart · 151](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/platform_vision.dart#L151) · [platform_vision.dart · 225](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/platform_vision.dart#L225) · [VisionPlugin.swift · 100](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L100) · [VisionPlugin.swift · 304](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L304) · [RouteCameraPlugin.swift · 338](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L338) · [RouteCameraPlugin.swift · 480](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L480) · [CameraCoordinator.swift · 151](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L151) · [CameraCoordinator.swift · 199](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L199) · [CameraCoordinator.swift · 218](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L218) · [CameraCoordinator.swift · 283](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L283)

若直接照搬戶外開關，路線相機可能被要求停下，步行取樣停止，影格失效，預覽解除連接。帶路頁會進入暫停處理。錄路時更可能取消未完成段。這是對擬議改法的風險推論，不能用來解釋既有黑屏。

[RouteCameraPlugin.swift · 483](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L483) · [RouteCameraPlugin.swift · 499](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L499) · [mall_guidance_page.dart · 120](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L120) · [mall_record_page.dart · 44](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L44)

**語音亦須接通**　室內帶路透過 RouteSpeech 讀最新指令或交給讀屏。戶外有 SpeechCoordinator 的環境與導航通道。建議用同一個室內播報決策處理兩類訊息，不另開第二個朗讀器。失位先撤回方向，轉彎時略過一般物件，禁止把模型讀到的「門」當成已確認的店門。

[route_speech.dart · 20](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/route_speech.dart#L20) · [mall_guidance_page.dart · 245](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L245) · [navigation_page.dart · 96](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L96) · [speech_coordinator.dart · 127](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/tts/speech_coordinator.dart#L127)

</details>

<a name="techt2"></a>

<details>
<summary><b>11　T2 · 廣角、同步深度及 ARKit 的取捨</b>　·　方案比較</summary>

建議首月採用 AVFoundation 後置廣角共用 2D 影像，ARKit 保留在獨立測距試驗。

**同一評估條件 · 尚未量度相機效能**

| 候選方案 | 能解決甚麼 | 整合成本與判斷 |
| --- | --- | --- |
| 現有兩個開鏡流程同時啟動 | 可沿用現有畫面。 | 協調器會交接，無法維持同時運作。排除直接並開，保留原有獨佔機制。 |
| A · AVFoundation 廣角 RGB | 沿用 route 的單一 720p 來源、旋轉和拍攝時鐘，分流至地標與 YOLO。 | 優先試行。可沿用路網及錄路，但沒有深度。不能宣稱可識別未分類障礙。 |
| B · AVFoundation LiDAR 同步 | 同一相機來源提供校時的彩色與深度資料。 | 若 A 穩定後需要連續測距，先試這條。要選支援的輸入及格式。同步器會接管原 delegates，原有影格接收器不能照舊等回呼。要處理兩種輸出的缺失。 |
| C · ARKit 單一 ARSession | ARFrame 同時提供相機影像、姿態與可用深度，適合評估步行相對位移。 | 保留對照。涉及預覽、時間、運動配對、記錄格式及中斷恢復。若實測定位收益能抵銷切換成本才考慮升為主來源。 |
| D · 每個功能重開鏡頭 | 便於保留閱讀相機及獨立測距頁。 | 適合工作目的明確切換。日常開關物件時會破壞連續定位，不作步行方案。 |

**為何不能只替換相機類別？**　RouteCameraFrame 產生 avfoundation-back-wide、route-camera-engineering-v1、coremedia-host 及每次工作時鐘識別。RouteObservationSource 在接收時核對，RouteMedia 在驗證錄路資料時再查來源及格式。換成 ARKit 或不同 LiDAR 輸入時，需要準確描述實際來源、建立新版驗證及舊檔讀取測試，不可沿用不相符的名稱或略過檢查。

VisionPlugin 以回呼時的系統日期表示辨識時間，route 則把曝光時間戳換成主機時間，深度試驗使用 ARFrame.timestamp。建議每份影像保存來源、代次、序號、實際擷取時刻及座標轉換。先在同一時間基準比較。無法配準就不附上距離或步數。辨識的 3 秒有效期、route 的 1 秒取景限制及導航的 2 秒影格限制用途不同，不能當作容許的預警延遲。

[RouteCameraPlugin.swift · 122](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L122) · [route_observation_source.dart · 254](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_observation_source.dart#L254) · [route_media.dart · 113](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_media.dart#L113) · [VisionPlugin.swift · 565](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L565) · [vision_source.dart · 36](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/vision_source.dart#L36) · [mall_navigation.dart · 89](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L89) · [DepthPlugin.swift · 231](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L231) · [Apple · 同步深度影像](https://developer.apple.com/documentation/avfoundation/capturing-depth-using-the-lidar-camera) · [Apple · 同步器接管輸出](https://developer.apple.com/documentation/avfoundation/avcapturedataoutputsynchronizer/init%28dataoutputs:%29) · [Apple · ARKit 深度](https://developer.apple.com/documentation/arkit/ardepthdata) · [Apple · ARFrame 時間](https://developer.apple.com/documentation/arkit/arframe/timestamp)

</details>

<a name="tech5"></a>

<details>
<summary><b>12　胸前正放的視野盲區</b>　·　幾何試算</summary>

手機頂部向上，後置鏡頭向前。只研究此佩戴方式下的視野、晃動及恢復。

iPhone 研究原型介面限定直向，一般辨識預設將感測器影像旋轉 90°。先以左右兩個不同物件測實際方位。起步前記一次鏡頭高度及俯仰角，測試自然步幅、停步、轉身、衣物遮擋、支架滑動後扶正。短暫晃動不可反覆開關鏡頭，持續偏離才提示調整。當方向不可信時撤回方向，恢復後重取新影格及位置。

**正放視野試算 · 哪個目標最先離開畫面？**　鏡頭離地 1.3 米，垂直視角 70°。假設貨物頂部、頭部、店招高度分別為 0.2、1.7、2.3 米。以下純屬幾何示例，並非手機規格、安裝指示或已驗證的提示距離。

| 向下傾角 | 貨物頂部近界 | 頭部近界 | 店招近界 |
| --- | --- | --- | --- |
| 0° | 1.57 米 | 0.57 米 | 1.43 米 |
| 5° | 1.31 米 | 0.69 米 | 1.73 米 |
| 10° | 1.10 米 | 0.86 米 | 2.14 米 |
| 15° | 0.92 米 | 1.10 米 | 2.75 米 |

近界是目標高度差除以鏡頭相應邊緣仰角或俯角的正切。顯示的是水平距離，繼續靠近時該高度的點會離開垂直視野。例子只計畫面正前方及平坦地面。鏡頭向下有利近地覆蓋，可能更早失去高處店招。模型辨認能力、遮擋、步幅和深度量程需分開量度。

[Info.plist · 74](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/Info.plist#L74) · [VisionPlugin.swift · 629](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L629) · [NavigationPlugin.swift · 15](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/NavigationPlugin.swift#L15) · [正放起點檢查](#techt1test) · [Apple · 影像格式與水平視角](https://developer.apple.com/documentation/avfoundation/avcapturedevice/format/videofieldofview)

</details>

<a name="coremodel"></a>

<details>
<summary><b>13　18 類測試集與逐類 AP50</b>　·　測試報表</summary>

26s 召回率較高，11s 精確率較高。兩者的 mAP50 只相差 0.03 個百分點。

| 精確率 | 數值 |
| --- | --- |
| 11s | 91.40% |
| 26s | 88.79% |

| 召回率 | 數值 |
| --- | --- |
| 11s | 85.49% |
| 26s | 88.31% |

**18 類測試報表 · 與 T3 驗證集分開**

| 指標 | YOLO11s | YOLO26s | 26s 差距（百分點） |
| --- | --- | --- | --- |
| mAP50 | 89.37% | 89.40% | +0.03 |
| mAP50–95 | 72.31% | 72.86% | +0.55 |
| 精確率 | 91.40% | 88.79% | -2.61 |
| 召回率 | 85.49% | 88.31% | +2.82 |
| F1 | 88.34% | 88.55% | +0.21 |

兩款均測同一批樓梯、門、固定桿、斑馬線、交通錐和臨時路障，另保留沒有目標物件的路段。只在同一條香港路線、相同誤報預算下比較每類提示。若 11s 在關鍵類別同樣少漏報而語音誤報更少或延遲更低，就改選 11s。研究原型 10 類作基準，只比較共同的 8 類。新模型缺行人和單車，不能視為全面替代。

**不主動播報的候選** 　貨物及手推車 AP50 較低，測試框亦少。斜道雖然 AP50 高，房間重播仍見誤判。這三類先只記錄，不讓它們打斷導航。資料列明 elevator 和 doorhandle 沒有樣本。升降機接續用已錄路段、樓層及出口，不依賴 YOLO 認𨋢或門。

**測試集逐類 AP50 · 由低至高按 26s 排列**

| 類別 | 測試框數 | 11s | 26s |
| --- | --- | --- | --- |
| 貨物 · cargo | 74 | 32.26% | 29.49% |
| 手推車 · push_cart | 22 | 53.74% | 55.04% |
| 交通錐 · traffic_cone | 300 | 89.36% | 86.43% |
| 樓梯 · stairs | 971 | 89.33% | 90.37% |
| 臨時路障 · temporary_barrier | 319 | 91.60% | 90.55% |
| 扶手電梯 · escalator | 514 | 91.04% | 91.01% |
| 斑馬線 · zebra_crossing | 2037 | 91.89% | 92.76% |
| 圍欄 · fence | 71 | 91.47% | 93.64% |
| 斜道 · ramp | 978 | 95.01% | 95.64% |
| 護柱 · bollard | 1130 | 95.83% | 95.95% |
| 定位引路磚 · tactile_positional_tiles | 591 | 96.91% | 96.52% |
| 方向引路磚 · tactile_directional_tiles | 694 | 96.59% | 96.63% |
| 垃圾桶 · bin | 310 | 98.48% | 98.77% |
| 圖像指示牌 · sign_pictogram | 379 | 98.93% | 98.93% |
| 固定桿 · fixed_pole | 777 | 98.98% | 98.97% |
| 警示引路磚 · tactile_warning_tiles | 158 | 98.54% | 99.18% |
| 門 · door | 306 | 99.51% | 99.63% |
| 地滑牌 · caution_slippery | 63 | 99.10% | 99.69% |

依據 comparison_screenshots.zip 的 model_comparison_summary.csv、per_class_ap50_comparison.csv 和兩份 train/results.csv，另核 data.yaml 及 eda_summary.json。兩份訓練紀錄各 50 輪，逐輪四個指標與權重一致，18 類順序相同。清理後 43,272 圖，訓練 30,294、驗證 6,495、測試 6,483，測試共 9,694 框。共列 118 張困難負例。框數與獨立場景數有別。

以上為提供的測試報表，未能逐圖核實場地分組或重跑原圖。AP50 不等同實際播報準確率。測試每個模型時應保留同一條路的負例，逐次記有否出框、方位、語音開始時間、重複次數及未報原因。未用報表的訓練機 FPS 估算手機速度。[房間反例](#techt3room) · [輸出格式](#techt3ios)

</details>

<a name="techt3room"></a>

<details>
<summary><b>14　T3 · 同一房間三張畫面都誤判斜道</b>　·　離線重播</summary>

三張無舊框的相機預覽，經 Swift 解碼及去重後，兩款模型都有斜道框。

| 11s · 斜道候選分數 | 數值 |
| --- | --- |
| 06.010 秒 | 0.393 |
| 10.010 秒 | 0.741 |
| 23.013 秒 | 0.624 |

| 26s · 斜道候選分數 | 數值 |
| --- | --- |
| 06.010 秒 | 0.759 |
| 10.010 秒 | 0.775 |
| 23.013 秒 | 0.821 |

R5 06-32-25 房內錄影。畫面見床鋪、枕頭、電腦及桌邊，未見斜道或手推車。取即時辨識頁兩張和 AI 智能閱讀取景一張。第三張只用作測試輸入，智能閱讀當時沒有運行這兩份新模型。

**同一畫面輸入兩模型 · 數值是候選框分數**

| R5 時間 | YOLO11s | YOLO26s |
| --- | --- | --- |
| 00:06.010 | 手推車 0.422、斜道 0.393 | 斜道 0.759 |
| 00:10.010 | 斜道 0.741 | 斜道 0.775 |
| 00:23.013 | 斜道 0.624 | 斜道 0.821 |

從 1290 × 2796 螢幕畫面裁出預覽。前兩張取寬 24–76%、高 22–59.5%，第三張取寬 1–99%、高 16.5–71.6%。按比例補邊至 640，RGB / 255。用兩個 .pt 的一般輸出，將前四欄像素座標除以 640，再交由 38527ae 的 IOSYoloDecoder，使用模型序號、測試門檻 0.30、同類別 NMS 0.45、上限 100。斜道框中心橫座標約為 0.51–0.52，足以成為畫面中間的候選。未經 App 追蹤、語音篩選或 iPhone 真機執行。

**改少少取景，有幾大影響？**　把第 1 張每邊再裁 10%，26s 的最高斜道分數從 0.759 降至 0.233，11s 最高類別變成扶手電梯 0.548。第 3 張同樣裁剪後，斜道仍達 0.717（26s）及 0.816（11s）。調高全局門檻或連續多幀確認，都可能保留穩定誤判。

**先處理斜道語音。**  測試版只記錄候選，暫不據此主動播斜道或轉向。加入床鋪、平滑地面、地毯、桌邊及走廊等負例，與真斜道、斜道兩端、不同傾角配對驗證。按場地劃分，保留未參與調校的房間。這三張壓縮畫面屬同一房間，不能估算實際誤報率或判定整體輸贏。

[VisionPlugin.swift · 1006](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L1006) · [VisionPlugin.swift · 1101](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L1101) · [platform_vision.dart · 91](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/platform_vision.dart#L91)

</details>

<a name="techt3"></a>

<details>
<summary><b>15　T3 · 50 輪驗證曲線與 Mac 推理時間</b>　·　本機實驗</summary>

26s 驗證分數較高，11s 在本機 CPU 較快。兩個模型均出現斜道誤判，未適合直接取代研究原型。

| Mac CPU 單張推理中位數 · 越短越快 | 數值 |
| --- | --- |
| 11s | 49.47 ms |
| 26s | 56.39 ms |

![兩個模型 50 輪驗證集 mAP50–95 曲線。實線是 YOLO26s，虛線是 YOLO11s。](assets/research/validation.svg)

**兩份 best.pt 內的驗證紀錄 · 第 50 輪**

| 指標 | YOLO11s | YOLO26s | 26s 差距（百分點） |
| --- | --- | --- | --- |
| Precision 精確率 | 88.876% | 89.568% | +0.692 |
| Recall 召回率 | 84.475% | 85.519% | +1.044 |
| mAP50 | 86.693% | 87.905% | +1.212 |
| mAP50–95 | 70.576% | 71.817% | +1.241 |

兩次最高 mAP50–95 都在第 50 輪。最後十輪平均分別為 70.336% 及 71.421%。26s 在 50 輪中有 49 輪較高。各輪來自同一次訓練，不能當成 50 次獨立實驗。mAP50–95 綜合多個框重疊門檻，71.817% 不能換算成每百次步行發現幾多個障礙。

<details>
<summary>逐輪驗證成績 · 每欄依次為 11s / 26s，單位為 %</summary>

| 輪次 | 精確率 | 召回率 | mAP50 | mAP50–95 |
| --- | --- | --- | --- | --- |
| 1 | 68.191 / 71.810 | 56.435 / 53.113 | 63.065 / 58.295 | 42.178 / 38.661 |
| 2 | 63.199 / 71.420 | 40.590 / 59.633 | 41.531 / 64.574 | 24.352 / 41.522 |
| 3 | 55.964 / 68.443 | 40.464 / 48.817 | 37.387 / 54.576 | 21.747 / 32.529 |
| 4 | 71.671 / 73.286 | 56.424 / 61.525 | 61.451 / 66.019 | 38.774 / 42.515 |
| 5 | 80.399 / 84.193 | 62.645 / 65.693 | 67.461 / 72.138 | 45.346 / 48.252 |
| 6 | 78.789 / 83.723 | 67.013 / 69.240 | 71.405 / 75.760 | 49.224 / 52.579 |
| 7 | 84.899 / 85.497 | 67.813 / 71.814 | 74.088 / 77.443 | 52.532 / 54.095 |
| 8 | 87.788 / 89.451 | 71.085 / 73.607 | 76.970 / 80.214 | 54.541 / 57.100 |
| 9 | 80.330 / 84.472 | 73.375 / 73.452 | 78.447 / 78.594 | 56.563 / 56.635 |
| 10 | 89.472 / 85.137 | 72.915 / 73.723 | 78.535 / 80.068 | 56.959 / 58.121 |
| 11 | 89.556 / 92.106 | 72.838 / 74.531 | 78.902 / 81.364 | 58.066 / 59.895 |
| 12 | 81.989 / 84.274 | 74.767 / 78.081 | 80.867 / 82.697 | 59.438 / 61.844 |
| 13 | 87.736 / 90.053 | 75.580 / 77.331 | 80.733 / 82.597 | 60.471 / 61.910 |
| 14 | 87.887 / 87.476 | 77.640 / 79.387 | 81.971 / 83.881 | 61.654 / 62.796 |
| 15 | 81.548 / 90.872 | 78.170 / 79.304 | 82.265 / 84.029 | 62.785 / 63.421 |
| 16 | 84.397 / 86.617 | 77.895 / 79.369 | 82.557 / 84.095 | 62.887 / 64.161 |
| 17 | 90.248 / 89.854 | 78.083 / 80.177 | 83.067 / 84.778 | 63.590 / 64.901 |
| 18 | 84.976 / 91.788 | 79.060 / 79.967 | 83.398 / 85.073 | 64.554 / 65.670 |
| 19 | 84.374 / 88.735 | 80.643 / 81.284 | 84.041 / 85.774 | 65.073 / 66.594 |
| 20 | 84.498 / 87.710 | 80.606 / 81.532 | 84.426 / 85.585 | 65.603 / 66.774 |
| 21 | 84.315 / 86.857 | 82.145 / 81.617 | 84.574 / 85.935 | 65.567 / 66.951 |
| 22 | 84.183 / 87.726 | 80.915 / 81.100 | 84.492 / 85.870 | 66.168 / 67.245 |
| 23 | 86.020 / 87.037 | 80.300 / 81.940 | 84.455 / 85.287 | 66.607 / 67.313 |
| 24 | 85.207 / 87.559 | 82.048 / 82.977 | 85.020 / 85.959 | 67.124 / 67.960 |
| 25 | 88.066 / 88.945 | 80.670 / 83.017 | 84.928 / 86.366 | 67.346 / 68.584 |
| 26 | 85.930 / 89.295 | 82.161 / 82.627 | 85.341 / 86.420 | 67.830 / 68.578 |
| 27 | 85.915 / 89.468 | 82.314 / 82.821 | 85.611 / 86.741 | 68.205 / 68.840 |
| 28 | 87.160 / 89.143 | 81.649 / 83.696 | 85.654 / 87.091 | 68.405 / 69.168 |
| 29 | 88.009 / 88.766 | 81.938 / 83.463 | 85.898 / 86.598 | 68.575 / 69.270 |
| 30 | 88.058 / 88.818 | 82.337 / 83.347 | 86.060 / 86.769 | 68.796 / 69.554 |
| 31 | 88.088 / 89.838 | 83.277 / 82.844 | 86.123 / 86.547 | 68.923 / 69.599 |
| 32 | 88.771 / 88.143 | 83.048 / 84.403 | 86.193 / 87.119 | 68.974 / 69.731 |
| 33 | 89.044 / 88.278 | 83.172 / 84.099 | 86.468 / 86.712 | 69.192 / 69.975 |
| 34 | 88.568 / 88.858 | 83.154 / 83.777 | 86.357 / 86.854 | 69.268 / 70.126 |
| 35 | 89.502 / 88.860 | 82.748 / 84.078 | 86.295 / 87.017 | 69.437 / 70.221 |
| 36 | 88.830 / 88.288 | 83.129 / 84.449 | 86.351 / 87.214 | 69.503 / 70.447 |
| 37 | 88.488 / 88.270 | 83.303 / 84.495 | 86.394 / 87.286 | 69.624 / 70.550 |
| 38 | 88.207 / 89.110 | 83.763 / 84.582 | 86.430 / 87.377 | 69.702 / 70.711 |
| 39 | 89.341 / 88.427 | 83.673 / 84.858 | 86.595 / 87.442 | 69.837 / 70.783 |
| 40 | 88.680 / 89.137 | 83.685 / 84.384 | 86.649 / 87.415 | 69.920 / 70.965 |
| 41 | 89.499 / 89.670 | 83.619 / 85.053 | 86.620 / 87.821 | 70.033 / 71.049 |
| 42 | 89.413 / 89.827 | 83.698 / 85.017 | 86.590 / 87.789 | 70.042 / 71.151 |
| 43 | 89.303 / 89.908 | 83.845 / 85.040 | 86.678 / 87.817 | 70.169 / 71.259 |
| 44 | 88.864 / 88.933 | 84.315 / 85.181 | 86.757 / 87.589 | 70.281 / 71.298 |
| 45 | 88.670 / 89.131 | 84.613 / 85.395 | 86.770 / 87.624 | 70.383 / 71.348 |
| 46 | 88.736 / 89.085 | 84.761 / 85.496 | 86.811 / 87.668 | 70.449 / 71.428 |
| 47 | 88.696 / 89.278 | 84.497 / 85.482 | 86.655 / 87.701 | 70.396 / 71.494 |
| 48 | 88.644 / 89.535 | 84.678 / 85.956 | 86.655 / 88.118 | 70.455 / 71.639 |
| 49 | 88.654 / 89.125 | 84.398 / 85.759 | 86.675 / 87.844 | 70.574 / 71.722 |
| 50 | 88.876 / 89.568 | 84.475 / 85.519 | 86.693 / 87.905 | 70.576 / 71.817 |

</details>

兩份均為 640 × 640、50 輪、批次 64、種子 42、MuSGD、預訓練起步、相同類別順序及 val 路徑。單憑路徑無法核實影像、標註、分組或訓練集重疊。本段驗證分取自權重紀錄，新增的 [逐類測試集報表](#coremodel) 已另列，尚欠獨立重跑、信賴區間和 App 固定門檻實測。

**本機實測 · 單張前向推理，不含相機、前後處理及語音**

| 項目 | YOLO11s | YOLO26s |
| --- | --- | --- |
| 權重檔（十進制 MB） | 19.18 | 20.33 |
| 模型內總參數 | 9,434,758 | 9,961,796 |
| 中位耗時 | 49.47 ms | 56.39 ms |
| 第 95 百分位 | 56.36 ms | 63.91 ms |
| 訓練套件版本 | 8.4.234 | 8.4.235 |

Mac arm64 CPU，PyTorch 2.15.0，Ultralytics 8.4.182（早於訓練版本），FP32，4 執行緒，未融合，batch 1。兩個模型用同一張種子 42 的隨機張量，各預熱 6 次後交替先後次序各量 40 次。只比較運算成本，未量度 iPhone、LiteRT、耗電或持續運行降速。結果不能推算手機 FPS。

權重識別 · SHA-256　YOLO11s_best.pt　050789f91e5ae5f2d62609a011a2dbfa40d78e1fd4c3c5e2b39e7a52a8d80248　YOLO26s_best.pt　af2156c6668d0550552b0bfc0fe3bba4681aac431e801877ed65e77c68d7111a

[Ultralytics · 驗證指標](https://docs.ultralytics.com/modes/val/) · [查看房間誤判](#techt3room)

</details>

<a name="techt3ios"></a>

<details>
<summary><b>16　T3 · 模型輸出形狀與座標單位</b>　·　輸出檢查</summary>

必須先認清輸出形狀和座標單位。看見 18 個類別也可能解不出任何框。

**實際推理與匯出合約分開核對**

| 情況 | 證據 | 處理 |
| --- | --- | --- |
| 兩份 .pt 直接推理 | 本機均為 [1,22,8400]。4 項框座標加 18 個分數。 | 此處是像素中心及寬高。直接交給研究原型 Swift，三張房間畫面共六次均沒有保留框。正規化後六次均有框。 |
| 26s 切換 end2end | 只在記憶體開啟，實測 [1,300,6]。 | 研究原型以較短維度減 4，會得到 2 類，與 18 類不符。不能套用原解碼。 |
| LiteRT 一般輸出 | 官方文件列 nms=None 為正規化中心、寬高和逐類分數。 | 優先驗證此路徑，查實檔 Float32、RGB、NCHW 或 NHWC、補邊及座標。已正規化就不可再除 640。 |
| LiteRT 免 NMS 輸出 | 官方文件列 nms=False 可輸出像素角點、分數、類別。列數依設定。 | 須另外解碼。不可重複去重。實際匯出版本與參數須記錄，不能將 300 寫死。 |

**建議第一輪對照。**  保持同一 640 輸入和相同後處理，核對兩個浮點 LiteRT 檔。用有標註的左、中、右目標及空畫面，逐張比對 PyTorch、LiteRT 和 Swift，檢查門檻附近差異、框中心、寬高和類別。再考慮量化或 Core ML。舊模型屬不同類別及驗證集，歷史分數不能直接相減。

尚未匯出或安裝新模型。主辨識及深度分別限制候選數，深度另做可見度及遮擋檢查。兩個流程須分別測試，不能單憑畫到框就宣稱已量到正確物件。

[Ultralytics · LiteRT](https://docs.ultralytics.com/integrations/litert/#output-format) · [VisionPlugin.swift · 472](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L472) · [VisionPlugin.swift · 1068](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L1068) · [DepthPlugin.swift · 408](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L408)

</details>

<a name="techt3map"></a>

<details>
<summary><b>17　T3 · 18 類與舊模型的標籤差異</b>　·　類別對照</summary>

與現有 10 類重疊 8 類，新加 10 類，少了行人和單車。

1.12.3（36）隨附的 detector.json 對應 10 類，標記為試驗，驗證欄為 false。新模型第 0 類是垃圾桶，舊模型第 0 類是行人。即使重用舊版的前幾個編號，亦會造成錯誤播報。兩份權重均有 cargo，沒有懸掛樹枝或升降機專類。

**兩個新模型順序相同 · 建議映射，尚未改動**

| 模型序號及英文 | 建議繁中名稱 | App ID | 處理 |
| --- | --- | --- | --- |
| 0 · bin | 垃圾桶 | 7 | 保留 |
| 1 · bollard | 護柱 | 8 | 保留，與固定長桿分開 |
| 2 · traffic_cone | 交通錐 | 9 | 保留 |
| 3 · caution_slippery | 小心地滑牌 | 24 | 看到告示不等於量到濕滑 |
| 4 · stairs | 樓梯 | 1 | 未分上落，勿推斷方向 |
| 5 · escalator | 扶手電梯 | 49 | 未分方向或運行狀態 |
| 6 · temporary_barrier | 臨時路障 | 新增 | 不可一律當水馬或工程圍網 |
| 7 · fence | 圍欄 | 26 | 與臨時路障核對邊界 |
| 8 · push_cart | 手推車 | 13 | 核對搬運車及嬰兒車混淆 |
| 9 · cargo | 貨物 | 31 待核 | 核對是否涵蓋箱、袋、堆貨及室內貨物 |
| 10 · ramp | 斜道 | 4 | 先隔離主動播報，保留測試結果 |
| 11 · tactile_directional_tiles | 方向性引路磚 | 獨立新 ID | 辨識紋理不等於知道行進方向 |
| 12 · tactile_positional_tiles | 定位引路磚 | 獨立新 ID | 不可作為商場絕對定位 |
| 13 · tactile_warning_tiles | 警示引路磚 | 獨立新 ID | 不推斷前方必為路口或樓梯 |
| 14 · zebra_crossing | 斑馬線 | 16 | 不能判定燈號或可過路 |
| 15 · door | 門 | 18 | 不能判定門已打開或為目的地 |
| 16 · sign_pictogram | 圖像指示牌 | 20 | 方向和文字需另外核對 |
| 17 · fixed_pole | 固定桿 | 新增 | 不借用路燈、標誌桿或護柱 ID |

三類引路磚須保留不同識別碼供評估，可在語音層合稱「引路磚」，避免連續播三次。深度模組明確要求 ID 唯一。中英文用詞和固定桿、貨物、路障的標註範圍，先用樣本逐項核對。

**保留研究原型能力的做法。**  如果行人及單車仍須命名，先核對原圖有否漏標，再整合同場標註訓練單一模型。不要直接合併有大量未標註行人的相片。雙模型輪流執行會分薄每個模型的取樣機會，當時建議先不採用。若只測 18 類，清楚標示該版本的缺項。

[detector.json · 8](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/assets/models/detector.json#L8) · [labels.dart · 31](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/labels.dart#L31) · [DepthPlugin.swift · 390](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L390)

</details>

<a name="techt4"></a>

<details>
<summary><b>18　T4 · 前方有近物，為何仍回傳背景距離？</b>　·　合成輸入</summary>

用研究原型 Swift 跑了 26 組前後景比例，以及 3 組信心和斜距測試。

**離線試驗。**  直接執行 38527ae 的 DepthSampling.inspect。固定一個 5 × 5 區域，讓近物佔 0 至 25 點。所有點信心為 2，近物 Z = 1 米，背景 Z = 3 米，兩個射線分量均設為 0，以獨立測試篩選邏輯。沒有實際 LiDAR 取樣。

**研究原型實際回傳 · 單一取樣區**

| 1 米點數 | 3 米點數 | 結果 |
| --- | --- | --- |
| 0–5 | 25–20 | 接受 3 米背景。1–5 點的前景消失。 |
| 6–19 | 19–6 | 拒絕混合深度，沒有有效距離。 |
| 20–25 | 5–0 | 接受 1 米前景。 |

研究原型先取高信心有效點，至少 70% 有效，再要求其中 80% 接近中位數並限制分散程度。另測全為 1 米時，17 個有效點會拒絕，18 個會接受。把 rayX 改成 0.75，Z 仍為 1 米，沿視線距離為 1.25 米。量到表面斜距與身體向前尚餘距離有別。

物件模式依次嘗試框內取樣區，第一個合格區便回傳。準星模式只看固定位置。結果只說明此函式可能保留背景，不能估計整機漏報機率。保留它作停定查詢，步行阻擋須分析多區近物，亦不應直接改成單一最小值，避免噪點觸發警報。

[DepthSampling.swift · 38](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthSampling.swift#L38) · [DepthPlugin.swift · 443](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L443) · [DepthPlugin.swift · 470](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L470) · [胸前正放視野試算](#tech5)

</details>

<a name="techt4walk"></a>

<details>
<summary><b>19　T4 · 移動對深度取樣的限制</b>　·　程式推算</summary>

把名稱、距離及有沒有阻擋分開驗收。未知障礙試驗不以 YOLO 出框為先決條件。

**研究原型移動限制**　ARKit 試驗相隔至少 0.12 秒處理一次。影格超過 0.35 秒、追蹤異常、前後位移超過 2.5 厘米或轉角超過 0.04 弧度均可能中止當次分析。按直線等速 1 米／秒試算，0.12 秒已移動 12 厘米，超過位移限制。這是程式推算，待量實際跳過比例。不能只移除檢查就當步行可靠。

**胸前正放 · 兩條分析流程共用時間和視野**

| 環節 | 建議處理 | 失效時 |
| --- | --- | --- |
| 物件辨識 | 用正放原圖座標判左中右，保留補邊逆變換。先報有把握的名稱。 | 不可由 2D 框大小推算精確米數，亦不可由畫面中央推斷可以通行。 |
| 深度來源 | 首輪用獨立 ARKit 試驗取得 sceneDepth、信心及相機姿態。另測 AVFoundation LiDAR 同步深度與彩色影格，避免兩個相機工作階段爭用鏡頭。 | 兩套接口的信心及姿態資料來源不同。若同步、熱量或定位不合格，維持日常 2D。 |
| 路徑內的近物 | 按時間對齊相機、深度與姿態。由內參還原三維點，按重力、實測掛高及地面建立腳邊、身前、頭肩區域。比較沿行進方向的距離。 | 相機朝向未必等於行進方向。轉身或地面估算不穩時，暫停精細方位。 |
| 不明物件 | 不等分類器。剔除地面後保留同區相鄰近點，補償移動後再看跨幀支持。薄枝用細長點群對照單幀噪點。 | 深度不足、玻璃、極細枝或視野外都可能漏報。缺點不能推論落級或暢通。 |
| 語音與導航 | 時間及範圍相符才合併名稱。近頭部有可靠證據時可先說「前面近頭部可能有阻擋」。已過時的轉向不重播。 | 只有貨物框就報名稱及方位。只有幾何證據就報阻擋，不猜樹枝。長時間無有效深度，提示「障礙提示暫時受限」。 |

**後續條件**　首月不做深度試驗。待室內外導航、兩層接續及 2D 辨識穩定，再另行研究。

[DepthPlugin.swift · 231](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L231) · [Apple · ARDepthData](https://developer.apple.com/documentation/arkit/ardepthdata) · [Apple · AVFoundation LiDAR](https://developer.apple.com/documentation/avfoundation/capturing-depth-using-the-lidar-camera) · [研究背景 · 手機深度輔助步行](https://www.mdpi.com/2076-3417/12/6/2802) · [未知障礙情境](#tech4)

</details>

<a name="tech4"></a>

<details>
<summary><b>20　類別以外的樹枝和地面貨物</b>　·　待驗假設</summary>

將物件命名與空間阻擋分開判斷，沒有物件框也檢查前方深度。

現有測距試驗的物件模式逐個框取樣，另一模式只看準星。兩者都不能覆蓋全個步行範圍。建議平行計算兩類結果，YOLO 提供有把握的名稱和方位，深度分析提供實際量到的空間位置。兩者只有在時間、位置及深度吻合時才一併播報。

**不依賴物件類別的試驗方法**　用相機內參把深度點換成三維位置，以重力方向、實際鏡頭高度和傾角估計局部地面。按使用者身高及身體闊度界定前方需要留意的範圍。將高於地面的點按距離與高度分組。用相機位移補償比較連續觀察，保留近處少量但連續的細長結構，量度減少誤報所付出的預警延遲。

**建議語句只供受控試驗**

| 案例 | 要測的訊號 | 誤判與處理 |
| --- | --- | --- |
| 地上貨物 | 若地面可信，檢查高出地面且進入步行範圍的表面。可提示「前面近地有阻擋」。 | 以空地、坡道、旁邊貨架及印花地墊作對照。無法分辨地面時不判定已排除障礙。 |
| 懸掛樹枝 | 檢查頭肩高度是否有突入的點群。未能命名時說「前面近頭部可能有阻擋」。 | 細枝可能只佔少量深度點，或被背景蓋過。測試影像線條能否提供額外線索，不能單靠線條認定近物。 |
| 透明、反光或視野外 | 觀察深度缺口、低信心及遮擋。 | 持續資料不足就提示「障礙提示暫時受限」。不把無回波當成空位或落級。 |
| 走廊兩旁或轉身 | 用跨幀姿態及路線方向核對前方範圍。 | 身體與鏡頭偏離時只報畫面位置。禁止由空白區推斷可安全繞行。 |

**證據及界線** 　深度研究支持試驗地面估計與分高度警示。已有胸前手機研究記錄到漏報。小物件掃描研究採用另一代手機，不能直接套用尺寸或精度。EchoScape 商店介紹提及懸空障礙，但沒有證實演算法或本案兩個場景的成功率。PathGuide 目前不能據此作出防撞承諾。

[DepthPlugin.swift · 419](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L419) · [研究 · 地面估計](https://pmc.ncbi.nlm.nih.gov/articles/PMC7304791/) · [研究 · 胸前深度及漏報](https://www.mdpi.com/2076-3417/12/6/2802) · [研究 · 小物件掃描限制](https://www.nature.com/articles/s41598-021-01763-9) · [瞰見聆境 · 商店說明](https://apps.apple.com/hk/app/id6754217576?l=zh-Hant-TW) · [Apple · 偵測模式使用限制](https://support.apple.com/guide/iphone/detect-doors-people-and-furniture-around-you-iph35c335575/ios)

</details>

<a name="tech7"></a>

<details>
<summary><b>21　路網跨裝置使用的限制</b>　·　待驗假設</summary>

可以研究。先驗證另一部手機能重新定位，分享路線名稱或地圖不足以證明可帶路。

**程式依賴** 　MallStore 讀寫路網版本、修訂、視圖和媒體。錄路保存影像及特徵。現有入口對齊在靜止條件下解碼參考影像和目前影像再比較。只傳路網與特徵會缺少這項輸入。研究原型未見可供日常使用者完成跨機分享的正式流程。

**資料如何使用 · 後續專題**

| 資料 | 用途 | 分享界線 |
| --- | --- | --- |
| 商場公共路網 | 共用入口、樓層、走廊、接駁點、方向、店門、拍攝姿態、核實日期及版本。 | 先由錄路者明確選擇分享範圍，預覽後匯出。個人住址、近期行程與私人備註預設排除。 |
| 定位參考 | 比較經審核和遮蓋的地標影像，與另存最少入口結構資料兩種方案。 | 前者要用處理後影像重算特徵並重驗，後者要修改現有對齊流程。不能假設特徵已匿名。 |
| 沿路回報 | 可選擇提供路段失位、錯層、封路及出口變更，按版本匯總，找出最需要重錄的路段。 | 不預設上載錄影、完整軌跡或語音。回報列為待核實，避免單次回報直接改寫所有人路線。 |

**加分示範** 　甲錄兩層 → 檢視資料 → 匯出選定商場 → 乙匯入並驗證版本及缺件 → 離線重開 → 核對入口 → 行到另一層店門。再試過期、封路及刪除。先做受控兩機試驗，實際第二部手機未確認。記錄乙能否毋須重錄、定位成功次數及需協助次數。日後才決定公開分發、更新、撤回和審核機制。

[mall_store.dart · 32](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_store.dart#L32) · [mall_recording.dart · 184](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L184) · [mall_camera.dart · 127](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_camera.dart#L127) · [route_package.dart · 183](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_package.dart#L183) · [資料管理流程](#citem19)

</details>

[返回研究索引](#top)

<a name="proto"></a>

## PathGuide 原型核對 · 20 項

「有實作」指 1.12.3 研究候選有程式路徑。R5 未覆蓋商場重行或戶外實走。此處保留 A／B 改動前的證據，後續結果見技術實驗。

```mermaid
pie showData
    title 20 項原型功能的程式證據
    "有實作" : 9
    "部分實作" : 6
    "依賴雲端" : 2
    "未見完整路徑" : 1
    "試驗或模擬" : 1
    "待量度" : 1
```

<a name="item1"></a>

<details>
<summary><b>01　首頁及任務入口</b>　·　有實作</summary>

**原型流程**

1. 開啟領路通
2. 選即時物件辨識、路線導航或 AI 智能閱讀
3. 返回首頁

**程式證據與限制**　首頁另有「設定與使用教學」。首次進入辨識和導航會先檢查教學紀錄，閱讀則直接進入拍攝頁。

**R5 · 房內錄影**　00:00、00:26｜首頁見三個任務及設定入口。片中進過辨識、閱讀和路線頁，未見首次教學。

[task_home_page.dart · 35](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/task_home_page.dart#L35) · [app_shell.dart · 119](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L119) · [app_shell.dart · 191](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L191) · [app_shell.dart · 304](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L304)

</details>

<a name="item2"></a>

<details>
<summary><b>02　即時物件辨識</b>　·　有實作</summary>

**原型流程**

1. 首頁
2. 即時物件辨識
3. 相機與播報
4. 暫停或繼續
5. 返回

**程式證據與限制**　iOS 以 TFLite 載入預設十類試驗模型。類別為行人、單車、垃圾桶、護柱、交通錐、小心地滑、樓梯、扶手電梯、圍欄和門。同類同區域保留較高分結果。模型清單標示 validationGatePassed 為 false，沒有香港實地準確率證據。

**R5 · 房內錄影**　00:03–00:10｜開始後聽到「門」「小心地滑」。約 4 秒手提電腦附近出現「扶手電梯」的辨識框，約 9 秒枕頭位置見「門」框。畫面與標籤不符，值得逐幀複查。這一次影像不能用來估計整體準確率。

[demo_page.dart · 723](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L723) · [platform_vision.dart · 30](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/platform_vision.dart#L30) · [detector.json · 1](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/assets/models/detector.json#L1) · [VisionPlugin.swift · 472](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L472) · [result_summary.dart · 10](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/result_summary.dart#L10)

</details>

<a name="item3"></a>

<details>
<summary><b>03　畫面方向及物件距離</b>　·　部分實作</summary>

**原型流程**

1. 辨識頁聽取方位
2. 另由設定進入開發測試
3. 物件與測距（試驗）

**程式證據與限制**　辨識框要完全落在左、中、右其中一格才標示方位。跨界框可只報名稱。測距另用 ARKit sceneDepth，報告框內表面估算，未確認已接入日常辨識頁。

**R5 · 房內錄影**　00:14–00:19｜提示設定見距離選項，問答頁提醒畫面位置不等於行走方向。未見以米為單位的物件讀數。辨識框旁的數字不可當作距離。

[frame_region.dart · 13](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/frame_region.dart#L13) · [developer_testing_page.dart · 74](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/developer_testing_page.dart#L74) · [depth_page.dart · 256](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/depth/depth_page.dart#L256) · [DepthPlugin.swift · 165](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/DepthPlugin.swift#L165)

</details>

<a name="item4"></a>

<details>
<summary><b>04　場景描述</b>　·　依賴雲端</summary>

**原型流程**

1. 即時物件辨識
2. 場景模式
3. 確認開啟
4. 聽取描述或回復物件播報
5. 關閉

**程式證據與限制**　Build 36 有開啟場景試驗。相機取樣、帳戶和雲端授權會影響結果。等候約五秒有回退邏輯，五秒並非雲端請求的完成期限。

**R5 · 房內錄影**　00:07–00:11｜場景模式關閉，畫面顯示測試許可已到期、暫停新分析、未送出。累計 52／100 次，當前許可剩 48 次。程式分開檢查許可時限與用量，尚有次數仍可被阻止。稍後可見的歷史結果未能對應到本次新請求。

[live_scene_controller.dart#L113](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/scene/live_scene_controller.dart#L113) · [scene_backend.dart#L97](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/scene/scene_backend.dart#L97) · [demo_page.dart · 233](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L233) · [demo_page.dart · 1271](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L1271) · [live_scene_controller.dart · 141](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/scene/live_scene_controller.dart#L141) · [scene_backend.dart · 391](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/scene/scene_backend.dart#L391)

</details>

<a name="item5"></a>

<details>
<summary><b>05　「問一下」及語音查詢</b>　·　部分實作</summary>

**原型流程**

1. 辨識中
2. 問一下
3. 按鍵、打字或廣東話語音
4. 核對當前畫面
5. 回答或取消

**程式證據與限制**　先解析物件或畫面區域，例如「左邊有咩」。未能直接解析時另有同意傳送問題文字的流程。實際物件證據來自手機。未證明支援任意場景問答。

**R5 · 房內錄影**　00:18–00:20｜見粵語提問（離線）、左／中／右快捷提問、文字輸入 0／120、查詢及返回辨識。提示只查畫面內最多三項。約 19 秒出現「未能理解」和提問例子，隨後返回辨識。聽到部分方位語句，未能確定是哪種輸入觸發，亦未取得完整答案。

[demo_page.dart · 566](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L566) · [demo_page.dart · 1183](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L1183) · [recognition_question_dialog.dart · 77](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/recognition_question_dialog.dart#L77) · [recognition_question_dialog.dart · 247](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/recognition_question_dialog.dart#L247) · [question_intent.dart · 82](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/question_intent.dart#L82)

</details>

<a name="item6"></a>

<details>
<summary><b>06　障礙物及路面提示</b>　·　未見完整路徑</summary>

**原型流程**

1. 日常辨識顯示類別
2. 測距試驗可另查近距離表面

**程式證據與限制**　「小心地滑」屬模型標籤。單靠類別或表面距離，無法在此版本確認地面濕滑、頭部碰撞或安全通道判斷。未找到日常頁連續避障流程。

**R5 · 房內錄影**　00:03–00:16｜聽到「小心地滑」，但拍到的是床及電腦附近，未能看見相應警示牌。提示設定說明本畫面未能可靠量測碰撞和路面通行。這句有機會被聽成當前有危險，需分開測試辨識錯誤及措辭理解。

[labels.dart#L227](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/labels.dart#L227) · [prompt_settings.dart#L84](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/settings/prompt_settings.dart#L84) · [result_summary.dart · 39](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/vision/result_summary.dart#L39) · [navigation_page.dart · 800](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L800) · [depth_page.dart · 439](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/depth/depth_page.dart#L439) · [developer_testing_page.dart · 74](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/developer_testing_page.dart#L74)

</details>

<a name="item7"></a>

<details>
<summary><b>07　戶外步行導航</b>　·　有實作</summary>

**原型流程**

1. 路線導航
2. 戶外導航
3. 搜尋目的地
4. 預覽
5. 開始導航
6. 暫停、繼續或結束

**程式證據與限制**　iOS 以 MapKit 搜尋及計算步行路線，配合位置更新。「導航時辨識」預設關閉，開啟後另起辨識工作。離開進行中的導航有確認步驟。

**R5 · 房內錄影**　00:29–00:30｜室內取得路線預覽 941 米、14 分鐘，聽到核對地點的廣東話。繁中介面中可見英文步驟「Proceed to the route」和「Turn left」。未確認實際轉向時使用哪種語言。

[navigation_hub_page.dart · 79](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_hub_page.dart#L79) · [NavigationPlugin.swift · 158](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/NavigationPlugin.swift#L158) · [navigation_page.dart · 790](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L790) · [navigation_controller.dart · 250](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_controller.dart#L250) · [app_shell.dart · 81](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L81)

</details>

<a name="item8"></a>

<details>
<summary><b>08　戶外錄路及重行</b>　·　有實作</summary>

**原型流程**

1. 錄製戶外路線
2. GPS 確認
3. 可加備註
4. 結束並保存
5. 已錄戶外路線
6. 開始重行
7. 核對終點

**程式證據與限制**　路線儲存在手機。部分中斷或有缺口的軌跡只能存草稿。重行核對軌跡及移動方向，接近終點後提供人手確認。

**R5 · 房內錄影**　00:34–00:40｜等待新而準確的 GPS，錄路頁 0 米、0 點、0 路標，可見復原、暫停、結束並保存及路標鍵。其後清單有三份草稿，打開一份見 0 米、1 軌跡點、4 路標，顯示未能重行。不能確定該份就是剛開的錄路。

[outdoor_route_page_state.dart#L211](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_route_page_state.dart#L211) · [outdoor_recording_page.dart · 64](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_recording_page.dart#L64) · [outdoor_recording_page.dart · 317](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_recording_page.dart#L317) · [outdoor_route_store.dart · 12](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_route_store.dart#L12) · [outdoor_replay.dart · 204](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay.dart#L204) · [outdoor_replay_page.dart · 929](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_replay_page.dart#L929)

</details>

<a name="item9"></a>

<details>
<summary><b>09　室內錄路及同層定位</b>　·　有實作</summary>

商場搵舖及錄路共用路線相機，尚未接入首頁的即時物件模型。畫面特徵差異不代表實際米數。 [查看室內鏡頭核對](#entrypoints)

**原型流程**

1. 室內導航
2. 新增商場並錄路
3. 商場和樓層
4. 拍起點
5. 揀方向
6. 拍沿路相
7. 拍分叉或拍店門
8. 完成錄路
9. 儲存路網

**程式證據與限制**　同行者先建圖。日常使用者選商場、起點及店舖，再開始導航。Apple Vision 比較畫面特徵，配合店招 OCR 及步行訊號。程式限制影格年齡 2 秒、位置證據 5 秒、沿路證據 8 秒。店門獲確認後可再確認入口或結束導航。

**R5 · 房內錄影**　00:44–01:28｜商場清單 → 已錄起點但未見相符店舖 → 新增商場並錄路 → 填商場及樓層 → 開啟相機 → 拍起點並確認方向 → 拍沿路相 → 確認分叉，選單見新位置及原起點 → 提示核對位置 → 更多操作 → 揀下一段方向或完成錄路 → 停止相機 → 清單多一項。未見拍店門或重行，清單有名稱未足以證明路網可用。

[mall_record_page.dart · 384](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L384) · [mall_record_page.dart · 500](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L500) · [mall_record_page.dart · 519](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L519) · [mall_page.dart · 620](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L620) · [mall_navigation.dart · 88](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L88) · [mall_navigation.dart · 142](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_navigation.dart#L142) · [mall_guidance_page.dart · 453](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L453) · [RouteLandmarkAnalyzer.swift · 39](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteLandmarkAnalyzer.swift#L39) · [RouteCameraPlugin.swift · 247](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/RouteCameraPlugin.swift#L247)

</details>

<a name="item10"></a>

<details>
<summary><b>10　戶外轉室內</b>　·　有實作</summary>

**原型流程**

1. 可預選室內路線
2. 接近戶外目的地
3. 核對入口或結束
4. 確認接續
5. 核對商場、樓層及起點
6. 開始導航

**程式證據與限制**　戶外接近條件和使用者確認共同控制接續。系統先結束戶外工作，再把可選的室內計劃交給商場頁，仍須重新辨認。預選路網已更改時有重新選擇提示。

**房內證據待補**　本次片段未展示此流程。

[navigation_page.dart · 394](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L394) · [navigation_page.dart · 443](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L443) · [navigation_page.dart · 877](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L877) · [app_shell.dart · 169](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L169) · [mall_page.dart · 104](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L104) · [mall_page.dart · 556](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_page.dart#L556)

</details>

<a name="item11"></a>

<details>
<summary><b>11　跨樓層導航</b>　·　試驗或模擬</summary>

**原型流程**

1. 設定
2. 開發測試
3. 室內路線工具（試驗）
4. 合成路標及跨樓層演練

**程式證據與限制**　商場路網檢查會拒絕兩端樓層不同的路段。另一套測試頁有跨層狀態及合成資料，未見正式帶路至升降機、出𨋢核對樓層再繼續的完整入口。

**房內證據待補**　本次片段未展示此流程。

[mall_map.dart · 252](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_map.dart#L252) · [developer_testing_page.dart · 65](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/developer_testing_page.dart#L65) · [route_memory_mock_page.dart · 595](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/route_memory_mock_page.dart#L595) · [cross_floor_contract.dart · 156](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/route_memory/cross_floor_contract.dart#L156)

</details>

<a name="item12"></a>

<details>
<summary><b>12　AI 智能閱讀</b>　·　依賴雲端</summary>

**原型流程**

1. 首頁
2. 拍攝或選相
3. 相片準備完成
4. 留空按箭嘴讀相，或輸入問題送出
5. 聽結果或重試

**程式證據與限制**　啟用 VoiceOver 時優先使用語音取景。照片模式檢查登入狀態、檔案及功能開關。完整讀相用 schema 5，提問用 schema 4。已有朗讀結果時留空可重聽。只有取得本機文字才可離線讀原文。

**R5 · 房內錄影**　00:22–00:26｜AI 智能閱讀開啟相機，錄影過場局部呈黑，用戶確認手機顯示正常。之後見房間影像及快門。返回閱讀頁可見「拍攝文字」及「更多選項」。未見提交、朗讀或追問。[查看抽幀記錄](#read-open)

[app_shell.dart · 304](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L304) · [menu_page.dart · 92](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L92) · [menu_page.dart · 389](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L389) · [menu_page.dart · 664](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L664) · [menu_page.dart · 745](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L745) · [menu_question.dart · 165](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_question.dart#L165) · [menu_ai.dart · 97](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_ai.dart#L97)

</details>

<a name="item13"></a>

<details>
<summary><b>13　相機及感測器管理</b>　·　有實作</summary>

現有相機使用權由不同工作輪流取得。把戶外辨識原樣放入商場頁可能中斷定位。 [查看室內鏡頭核對](#entrypoints)

**原型流程**

1. 進入相機工作
2. 取得使用權
3. 切換或退到背景
4. 停止舊工作
5. 前景重新請求

**程式證據與限制**　原生 CameraCoordinator 處理 vision、depth、menu、route 四類相機請求，AppDelegate 連接生命週期。停止失敗有單獨處理。共用管理器本身不能證明沒有黑畫面或資源競爭。

**R5 · 房內錄影**　01:09–01:18、01:22、01:24｜商場頁預覽區變黑，其他按鈕仍可見，部分時刻有綠色相機指示。約 01:20 見 App 切換畫面，返回後仍有黑畫面，01:24 在「更多操作」後方重新見到影像。無法從錄影定位是取景、顯示、遮擋或生命週期問題。

[AppDelegate.swift · 17](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/AppDelegate.swift#L17) · [CameraCoordinator.swift · 135](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L135) · [CameraCoordinator.swift · 178](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L178) · [CameraCoordinator.swift · 231](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/CameraCoordinator.swift#L231) · [mall_camera.dart · 77](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_camera.dart#L77)

</details>

<a name="item14"></a>

<details>
<summary><b>14　語音播報次序</b>　·　有實作</summary>

**原型流程**

1. 開啟導航時辨識
2. 遇到導航提示
3. 處理環境播報
4. 回到正常播報

**程式證據與限制**　SpeechCoordinator 區分導航、場景、場景狀態及環境。導航有優先處理。辨識頁與戶外導航頁各建立協調器，室內帶路另用 RouteSpeech，沒有物件播報通道。

**R5 · 房內錄影**　00:03–00:10、00:29、00:34｜可聽到辨識開始、物件名、核對地點和等待 GPS。R5 由手機喇叭播放，VoiceOver 關閉。這些訊息分屬不同時段，未能量度同時觸發時的優先次序。

[speech_coordinator.dart · 19](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/tts/speech_coordinator.dart#L19) · [speech_coordinator.dart · 128](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/tts/speech_coordinator.dart#L128) · [navigation_page.dart · 95](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L95) · [demo_page.dart · 405](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L405)

</details>

<a name="item15"></a>

<details>
<summary><b>15　VoiceOver 無障礙操作</b>　·　部分實作</summary>

**原型流程**

1. 開啟 VoiceOver
2. 掃讀首頁
3. 選工作
4. 聽狀態變更
5. 退出後重找焦點

**程式證據與限制**　程式有標題語義、狀態宣告和部分替代朗讀。閱讀頁會檢查 VoiceOver 再選相機。按鈕有標籤仍不足以判斷焦點次序、手勢或讀音。

**R5 · 房內錄影**　00:00–01:29｜拍攝者確認 VoiceOver 關閉，使用手機喇叭。可聽到 App 的廣東話播報。旁白焦點、左右掃次數及彈窗返回表現均未測試。

[task_home_page.dart · 28](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/task_home_page.dart#L28) · [screen_reader.dart · 4](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/screen_reader.dart#L4) · [menu_page.dart · 92](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_page.dart#L92) · [demo_page.dart · 440](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L440)

</details>

<a name="item16"></a>

<details>
<summary><b>16　設定及個人化</b>　·　有實作</summary>

**原型流程**

1. 設定與使用教學
2. 語言或播報速度
3. 返回
4. 重新開啟

**程式證據與限制**　介面提供繁體中文（香港）及 English，啟動時載入設定。辨識頁另有提示設定。語言選項未能證明每個原生權限提示、錯誤訊息或語音均已翻譯。

**R5 · 房內錄影**　00:14–00:16｜提示設定列快速、簡潔、詳盡，簡潔已選。周圍物件提示已開。未證實設定在重啟後保留。00:29 的英文導航步驟需獨立核對。

[main.dart · 23](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/main.dart#L23) · [main.dart · 108](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/main.dart#L108) · [app_shell.dart · 410](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L410) · [app_shell.dart · 448](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L448) · [flutter_tts_speaker.dart · 54](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/tts/flutter_tts_speaker.dart#L54)

</details>

<a name="item17"></a>

<details>
<summary><b>17　異常處理及恢復</b>　·　部分實作</summary>

**原型流程**

1. 任務被打斷
2. 查看原因
3. 重新定位、重開相機或重試
4. 繼續或離開

**程式證據與限制**　戶外導航切到背景可暫停。商場相機中斷有重新核對位置流程，錄路中未完成的路段可能取消。各工作保留的狀態不同。

**R5 · 房內錄影**　01:04–01:28｜確認分叉後出現「請核對位置，對準有分別嘅畫面再拍」。程式可將不同的格式錯誤映射到同一提示，包括起終點相同或相片過於相似。片中不能分辨觸發條件，亦未能將黑畫面歸因於此。恢復影像後可結束錄路，未見重拍成功。

[mall_record_page.dart#L96](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L96) · [mall_recording.dart#L292](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_recording.dart#L292) · [navigation_page.dart · 254](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L254) · [mall_record_page.dart · 49](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_record_page.dart#L49) · [mall_guidance_page.dart · 276](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_guidance_page.dart#L276) · [demo_page.dart · 806](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/demo_page.dart#L806)

</details>

<a name="item18"></a>

<details>
<summary><b>18　效能、耗電及網絡</b>　·　待量度</summary>

**原型流程**

1. 比較純辨識、場景描述、讀相及導航
2. 記錄延遲和電量變化

**程式證據與限制**　辨識有本機模型。讀相與場景有網絡請求。照片提問的客戶端逾時為 85 秒，完整讀相為 40 秒。這些設定無法代表實際回應時間、耗電或流量。

**R5 · 房內錄影**　00:07–00:20｜見場景測試資料、伺服器最近結果及時間數字。缺少可對應本次操作的完整請求與首句時間，未作延遲或耗電統計。

[VisionPlugin.swift · 472](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/ios/Runner/VisionPlugin.swift#L472) · [menu_ai.dart · 98](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_ai.dart#L98) · [ai_callable.dart · 34](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/platform/ai_callable.dart#L34) · [scene_backend.dart · 391](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/scene/scene_backend.dart#L391)

</details>

<a name="item19"></a>

<details>
<summary><b>19　私隱與資料管理</b>　·　部分實作</summary>

**原型流程**

1. 按功能選擇
2. 核對所用資料
3. 本機儲存或經網絡提交
4. 檢查保留與刪除

**程式證據與限制**　室內路網及戶外錄路調用加密儲存。AI 讀相提交 JPEG，場景分析另有確認，問題理解有文字傳送選項。個人模型照片收集有獨立配置，未驗證雲端保存及刪除行為。

**R5 · 房內錄影**　00:07–00:20｜當刻顯示未送出及只保留數值、狀態的說明。這些畫面無法驗證後端實際留存，報告略去請求識別碼及地址。

[mall_store.dart · 20](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/mall/mall_store.dart#L20) · [outdoor_route_store.dart · 12](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/outdoor_routes/outdoor_route_store.dart#L12) · [menu_ai.dart · 99](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/menu/menu_ai.dart#L99) · [recognition_question_dialog.dart · 266](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/recognition_question_dialog.dart#L266) · [firebase_photos.dart · 81](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/photos/firebase_photos.dart#L81)

</details>

<a name="item20"></a>

<details>
<summary><b>20　導航求助及回饋</b>　·　部分實作</summary>

**原型流程**

1. 導航內暫停導航並求助
2. 核對聯絡人或缺少聯絡人的提示
3. 關閉
4. 自行繼續

**程式證據與限制**　求助對話框先請求暫停。設定亦有本機記錄回饋和待處理清單。儲存草稿與對外傳送是兩個動作。未驗證接收服務。

**R5 · 房內錄影**　00:03–00:11｜辨識頁見「記錄回饋」。未見打開、保存或傳送，亦未操作導航求助。

[navigation_help.dart · 23](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_help.dart#L23) · [navigation_help.dart · 93](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_help.dart#L93) · [navigation_page.dart · 682](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/navigation/navigation_page.dart#L682) · [app_shell.dart · 470](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/ui/app_shell.dart#L470) · [feedback_page.dart · 49](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/feedback/feedback_page.dart#L49) · [feedback_page.dart · 285](https://github.com/actiondarr/pathguide/blob/38527ae4a87f4747d32a8ab74e42799c340036e9/app/lib/feedback/feedback_page.dart#L285)

</details>

[返回研究索引](#top)

## Core63 C1–C4 核心定位試驗及 D5 決策（Build65）

使用者本人指定Codex以Build63 2f7edf5b407e6e5ec24686378ebb28ec6a5dd930獨立工程試驗，不採任意新版。其交付197項指定範圍Flutter通過（包括重現預期錯誤的測試），另原生合成Vision及模型探測；29檔SHA驗證完整，16檔patch全為app/tool/core63的research工具。這不是197項正式App全功能驗收，也不是實地人體測試。原報告與補丁分開保留，沒有整套套入產品。

| 範圍 | 觀察 | 行動 |
|---|---|---|
| C1 | 同樣JPEG首次對暖機模擬器同圖60/60超過8；兩種不同解碼像素的圖，在三組新程序按呼叫序號12/12原始特徵相同。Mac對照不同圖可分辨。 | 模擬器只驗流程；在真iPhone先驗同畫面／不同畫面、重開、不同照片角度、CPU／預設。保留原距離8與次佳差2、O4不啟用，不推測真機同樣失效。 |
| C2 | 2,001ms首相過期仍發出口轉向，原Codex真引擎重現。另整套歷史規則合成應拒絕誤放9/14→1/14，亦新增正確輸入誤拒2/6。 | 僅採正式2秒雙幀決定時間修正。Build64同一機制另重現入口、靜止定位及店門，實際頁面過期仍有方向。修正四項過期首票、保留所有其他閾值。歷史否決暫不正式，需真機測誤放/誤拒/恢復。 |
| C3 | 有蓋GPS出入口多延遲組存在過期；合成高樓共同偏移4米仍可能接續，9米偏移拒絕。兩讀數一致不代表絕對位置真實。 | 保留新GPS及視覺時限、出口與面向、版本與失位規則；不製造GPS直線、不PDR/相對高度推算。G2分開實測天橋上下、隧道、高樓、重疊出口。 |
| C4 | 候選在原生熱機組使主模型開工間隔中位1.557→2.303秒；加入路線相機外層等候，兩方案皆0/3組確認。 | 不替換原調度及雙模型／過熱回退；真機量度相機frame、模型排程、耗電、熱狀態、導航語音先行、每類過期、實際漏認。 |

D5 保守安全原則：原定雙幅2秒是以擷取時鐘計算，於最終決定時兩張都須新鮮；不能拿先前樓牌、位置票與過期影像構成確認。所有原同層／跨層、5秒/8秒規則、影像品質、全圖競爭、GPS證據及語音優先不改。工程紅→綠與頁面語音提交為合成試驗，仍須視健同行者監督真機驗證實際起播、延誤、錯轉/錯樓/錯出口/假到達、重定位。任何錯方向、過期方向可重聽都需停止該場景；未有真機資料不稱定位精度、安全走路或效能已實證。

原研究SHA及正式結果見DEVELOPMENT.md G1.14 D5。不要直接將獨立候選工具覆蓋正式程式。
