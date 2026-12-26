# PathGuide 開發與驗收

[產品定義](PRODUCT.md) · [技術架構](ARCHITECTURE.md) · [研究證據](RESEARCH.md)

**V2 是現有 PathGuide 的整理與重構工作。** 保留現有 Flutter／iOS App、已錄路線、模型和測試。開發者及 AI 共用這一份進度表，交接時直接更新相關階段。

**全 App 共用驗收原則**　依照[日常操作指南](PRODUCT.md#home)，每次改動都要檢查使用者由進入、取得結果到返回或恢復的完整流程。能沿用的資料不要求重填，能可靠自動完成的步驟不另加確認。新增必做操作須說明原因，保留授權、求助撥號、刪除及主動暫停後繼續等必要決定。

**只在整合完成後交付一個版本給使用者集中試用。** 0 至 F 由 Codex 在開發環境驗證，不逐階段要求接駁手機、裝機、錄影或實走。需要實體感測器的項目統一留到 [G2](#stage-g)。未經確認不安裝或覆蓋手機上的 App。

**目前工作**　[G1.17／Build68](#g117) 已批准改善戶外定位恢復與方向安全；Build67已完成集中工程自驗及兩未簽候選，另獲批准備份及原位安裝1.12.4(67)，94/94持久檔SHA不變。Build67固定位置測試揭示GPS恢復問題，獨立及G2仍待；原 Build65 兩份獨立驗收未通過，Build66 工程自驗已通過，獨立工程及產品重驗仍待。2026-12-27 已獲另外批准並備份由 Build62 原位安裝 Build66，1.12.4(66)，92/92 持久檔案 SHA-256 相同；成功裝機與使用者固定位置報告不等於 G2 實地通過。Build63～66 候選及資料保留。Build68 不獲授權裝機、部署、付費 AI 或新增未批准研究功能。真機 AI、G2 與組員分發條件分開追蹤。

**歷史基線 · 0 → A → B（已執行）** 在 [app/](app/) 重跑基線，保留現有 A／B、版本及隨附模型。先重現[導航辨識偏好](PRODUCT.md#camera)的差距再修正。其後按依賴繼續，毋須等使用者逐項試機。iOS 建置若受阻，記明原因，繼續可獨立驗證的工作。

**2026-12-20 匯入基線**　[a4e38a9](https://github.com/actiondarr/pathguide-v2/commit/a4e38a90bcc05dd3f8dc53cf342962b46ae84337) 取自本機 `local/ab-camera` 的 `f17d546` 加 A／B。22 個修改檔及 2 個新測試與補丁逐檔相符。保留同行者錄路改動。共 367 個來源檔，含 [後端](backend/)、標籤設定及驗證工具。未匯入私人設定、舊文件或使用者資料。

[工程版本](app/pubspec.yaml) 為 `1.12.2+32`。[手機紀錄](RESEARCH.md#version) 為 `1.12.3（36）`，研究候選為 `38527ae`。三者分開追蹤。裝機前確認版本、簽署、現存路線的備份及相容性，未獲確認不可覆蓋手機版本。


## G1.17 Build68：戶外導航安全起步與定位恢復（2026-12-27 已批准）

<a name="g117"></a>

唯一基準為 g1-dot 本機及遠端 007ee8bac632b81fd7b795ded5ed894ca5109300（Build67）；遠端 main ec50773f9ef8f8fe86b3b803751a1eb891f3a5cf 不變。三本機私人設定只核對SHA、不讀內容或提交。Build67已另獲批准備份及原位安裝；使用者在屋內固定位置普通戶外導航已按開始，畫面13米誤差仍暫停，黃掣反覆無效。真機原因未有足夠證據。兩個獨立GPS研究（Codex 6.3-Astra XHigh 01a2b485-09a2-7cf0-9c9c-ee1794e67219；High 01a2b48e-cc56-7a02-8060-011ffa53474d）同一源碼、隔離真控制器及Flutter畫面／替身語音重現，開發者原6+3合成診斷一致。第二獨立原型10/10專項，但原選定78項直接重跑只64/78，補測輸入後選定42/42不代表原全套完成；不能直接盲合。另一導航操作、UI及辨識研究待綜合，未批准本輪額外擴展。

| 階段 | 工程目標與驗收 | 狀態 |
|---|---|---|
| G68-1 | 首次起步、重試、恢復、背景返回及自動重算均先關方向；兩筆真正獨立新GPS、合法唯一位置配對及目前路段共同確認。同一方向閘控制畫面、TTS、VoiceOver、重聽、入口及待播撤銷；保留未知位置時任務、相機及即時辨識。 | 工程及Flutter集成通過；G2與獨立驗收待核 |
| G68-2 | 原生原始取樣時間而非接收時間減年齡。拒絕重複、亂序、過期、未來或跨舊核對階段樣本，不累積轉彎／偏航／到達／恢復證據，不延長有效期。靜止相同座標不同採樣時間可作獨立核對；10秒／10.001秒、實際採樣12秒卻報9.9秒反例。 | 程式與專項完成；兩套Flutter通過 |
| G68-3 | iOS前景普通導航核對／恢復期間受控取消2米距離過濾及自動暫停，核對完成恢復正常策略；等新樣本及有界刷新，停／取消／背景／權限變更釋放，不複製服務，不影響原錄路。真iPhone更新無保證。 | 程式、Dart與完整套內4原生定位反例通過；真機待核 |
| G68-4 | 13米精度合格仍離路線12.1–34.9米可以持續暫停；不放寬12米走廊或35米偏航限制，分類原因，獨立新可靠且無歧義的持續配對失敗應有界重算，保留30秒冷卻、不反覆同一路線無限重算，結果仍要核對；原核對預覽選線承諾保留。 | 程式與專項完成；兩套Flutter通過 |
| G68-5 | 弱GPS／有蓋天橋失位撤銷舊方向；不用時間假移動或推斷上下層，原30米首段跳躍、向前120米／向後20米限制保留，超範圍有界核對或重算。已跨轉角3／10／25／40米不可重播舊方向；短距離證據不足仍停，不降轉彎要求。 | 程式與專項完成；兩套Flutter通過 |
| G68-6 | 黃掣主動後備先撤舊、取真正新GPS、核對原路線，只有確可靠不能配對才有界重規劃；正常新配對可自動恢復。分清精度／等待新定位／配對／歧義／重算／核對原因，過期不顯舊13米，有效性或原因變更才刷新且警告去重。中英語義、原導航控制保留。 | 程式、專項與集中雙語UI／語音通過；真機待核 |
| G68-7 | 固定源碼完整兩套Flutter、分析、iOS原生、全部上述真合成危險反例、實際連續角色UI及正常/compact大字圖。保留雙室內接續、熟路/錄路補錄/AI離線/設定、4模型、語音及資料。1.12.4(68)兩未簽署集中候選，精確測試與GitHub證據，只推g1-dot。獨立工程/產品及真機G2另批，不裝機／部署／付費／真資料。 | 未正式驗收：兩套Flutter／分析／連續及專項UI過；原生98/100，兩舊模型反例不穩；兩未簽候選已建、本機暫定、不得推送或實走 |

**原版證據（不得當作修後通過）：** 開始／重試／自動重算完尚未真正核對已發方向；13m精度、離線13m重算三次相同暫停；11.9米通而12.1～34.9米停，35.1米才原3筆偏航10秒重算。靜止時合格新鮮樣本可恢復；同一原始採樣重送±1ms傳輸差異可誤增證據，較新差定位後較舊樣本可以恢復；已locationPoor時超10秒控制器失效但畫面未刷新仍顯13米。合成在100米轉角失位，恢復110米首次播舊向東但應北，135米雖在線仍卡120米窗口；第二研究確認125/145米長失訊及轉角3米錯提示。修正須保留各項紅證和原安全要求，不只看整套通過數。

**專項及首全量證據（尚未正式集中通過）：** Build67 路線5個及控制器6個安全反例已獨立重現失敗，實際UI首次方向1/1紅；原生Dart恢復通訊紅1/3。路線修正後33/33（舊5+新增28）及原幾何17/17；控制器合批56/56（15個安全/靜止等新反例與41個原測驗），15秒無新定位自動刷新一次，30秒仍不足清楚提示，拒權不自問、主動重試才重新開啟，3米未確認轉彎只可有界重新計劃。原生Dart初步3/3、新遲到回覆及四原生測例待集中。UI真頁/原目的地流程/TTS合批28/28、正常9及大字6張原圖；最後入口復核在整合重驗。原七舊檔41/49、擴充10檔60/61、修測具加入真兩個獨立來源時間但保留原斷言後61/61，目的地變更仍重新預覽及原兩方式接續。

首次完整Flutter預設配置1454通過／8預定跳過／12失敗，另dual中止不算完成。9個linked_walk舊首句目的地/方向假設、1個收藏maker測具缺原始採樣時間、2個回程舊啟用導航即有方向／該失敗後相機測具取消異常待核。保留原紅例。已選目的地身份在起步等位可安全播一次（無行進指令）；恢復方向只在真正兩筆核對後發，不能因新閘移除用戶要求的目的地確認。保持零額外點按的自動接續；測具應使用獨立新樣本與一致原始時間，不減弱舊語音、相機、入口、取消及資料保護驗收。最後兩套與原生集中仍待。

**第二輪全量及原生追蹤（2026-12-27 進行中）**：原目的地語音回歸修後真頁與TTS 31/31，正常11張及compact 6張原圖；並行回程／接續16/16，保留原兩方式自動接續及不增加點按。兩正式Flutter配置各1466通過／8原預設跳過／0失敗；場景旗標合成定向78/78，分析0。首輪iOS RunnerTests 100項94通過、6失敗（4新增CLLocationManager測試替身未反映SDK setter；兩原有真模型時限／輔模型結果測試間歇失敗），不刪舊斷言、不放寬現有時限。只修正原生測試替身如實記錄setter；第二輪原生6項5/6，4新定位全過，舊共用路線影格測試過。舊雙模型交替及fallback單獨再現一次失敗，另原斷言、等待、資料不變、僅加原生模型時序觀察的單項再跑1/1綠（主模型由取幀至結果660ms，輔模型正常、兩次mixed10 fallback正常）。不能將後一綠例抹去前兩紅，無法證明當時Mac負載或真機是失敗原因。再執行同一468檔凍結的完整原生；更新凍結僅RunnerTests.swift測試替身與觀察，Flutter與正式程式原資料完全無改。後載之完整原生、連續UI和兩候選結果見下。

**最後完整原生與UI（原生未正式驗收）**：一次完整原生重驗98/100、2失敗、0跳過，exit65、每項與xcresult一致；4個新增GPS全部通過。兩失敗仍為舊 testDualRouteFeedUsesExistingLeaseAndReportsActualCapabilities（原10秒共享影格未等到有效結果）及 testDualTrialAlternatesAndFallsBackUsingBundledModels。第二項本輪實測主模型取幀至返回815.518ms，152.053ms後請求輔模型；原調度超700ms會使用650ms冷卻而非120ms，早於冷卻可回nil，原過期850ms、斷言、固定測試等待、模型及正式Vision俱未改。上一單項660.048ms／152.054ms確曾綠，不能當此輪全過或將Mac巔峰負載當真機原因。共享影格超時根因仍未獨立確認；不可延長舊10秒證據、降低原700/850ms或以過期結果充數。停止反覆跑綠，保留所有紅綠／原生詳細證據、知會獨立即時辨識研究。原生未全驗，不能發布安全宣稱、裝機或步行G2，暫只建本機工程候選等核。

兩配置連續獨立語義實際Flutter頁面各25檢查點、34次語義點按、0替代觸碰、0雲端請求，合成相機/位置/暫存路網。原商場三層錄路、修補、歷史、有蓋、語音集中22/22；三層雙店原同一測具中/英錄製46步、原完全輸入16項、已核對預填6項、18次相機回覆、14儲存媒體、1版本、導航3步／20合成幀、0雲端，原能力不變。其他AI離線/示範6/6；原Build67與新Build68安全、設定、邊界實際頁面/控制器等79/79；場景旗標停復/同意/語音/四模式10/10。最後再捕捉202張原始畫面（正常430×932 146、大字320×568 56）。正常畫面等新定位→13米但未對路線→兩筆獨立位置核對後方向；辨識不被位置暫停而關閉，實際相機/手機VoiceOver/步行仍未驗。不得把合成當真機。

**只保留本機暫定工程候選**：1.12.4(68) Bundle hk.pathguide.pathguide、arm64、iOS15.0起、無簽署／Profile，兩候選各188個檔案。Release 124845184 bytes；Profile 135192268 bytes；四模型逐一SHA與Build67相同。Release dual=true、Firebase/AI off；私人Profile沿用已批准Firebase、AppCheck Debug、Question及Reading，其他AI旗標關閉；未增加或測試任何收費服務。無雲端AI供應商憑證define，不分享Private Profile及AppCheck內容。已通過資料與私人三檔SHA核對的本機暫定commit作保全，不推送；遠端g1-dot維持Build67 007ee8b、main不變。Build68不可當全驗或視障行走，日後需獨立重驗和處理兩原生舊反例，使用者另批固定位置裝機，不能依App過路。

**範圍：** 兩筆一致GPS都不能證明橋上/下、平行路或過路安全。保留原熟路實錄/商場FeaturePrint、兩方式室內外接續及入口原雙樣本與精度。不可將手動操作當作位置證據。未批准物件距離、未知障礙、行人燈色、PDR、LiDAR、空間音效等；不新增座標或目的地資料的收集／上傳。以後真機診斷只取相對時間/誤差/匹配距離及拒絕原因等。現階段只 iPhone 15 Pro Max，不研究一般效能、發熱、耗電或其他手機。下一輪G2另批。

## G1.16 Build67：實機操作問題與等效流程改善（2026-12-27 已批准）

<a name="g116"></a>

基準：原本機及 GitHub `g1-dot` 均 `35f37ac768b5a660f1bb06ff3f62f9bc2516e0f0`（1.12.4(66)），遠端 main `ec50773f9ef8f8fe86b3b803751a1eb891f3a5cf` 保持不變。三個本機私人設定只保全 SHA，不讀值、入版本或改開關。Build66 正常候選及原位安裝、使用者截圖、已交付正常尺寸設計樣板、17張 EchoScape 使用幫助、官方 [1.7.3 App Store](https://apps.apple.com/hk/app/id6754217576)、[使用者條款](https://stepsense.cn/terms/)、[私隱政策](https://stepsense.cn/privacy/)（兩文件2026年12月更新）為需求來源。競品明示的資料流及輔助限制只是比較，不作實地證明或複製其功能、私隱聲稱。先鎖定現有產品與安全功能，並保留原 Build65 兩份不通過報告與 Build66 待獨立重驗狀態；不改真機、資料、main、舊 repo、付費或部署。

| 階段 | 實施與完成條件 | 狀態 |
|---|---|---|
| 67-0 基準與資料流 | 核對已安裝實機提出問題與程式、自家設計樣板及原產品目標；實際已重現問題先紅再綠，偏好/UI提案分開，無真機證據不假設重現。查明本機模型與加密路線、Apple/Google地圖、主動雲端AI、照片同意、帳戶／使用量、現有本機回饋；不增加採集或上傳。 | 基準與規格／原資料流已核對 |
| 67-1 路線導航與搜尋 | 三等大日常入口靠上、無大空白；熟悉路線／Familiar Routes 副標明已錄；完整列表、去回、錄路/管理及原收藏快捷入口保留。搜尋四個以內等大64pt收藏最近圈、收藏優先及去重，長名／大字2×2，只有真資料。文字/語音搜尋保留，結果直接在欄後，數量／語義及焦點、空錯恢復，收藏快捷可返回但不刪。地點與已錄店清楚分類，選結果後核對原地址／路線，不自動開始、不猜位置或隱藏詳細私隱。 | 工程專項及全量回歸通過；真機／獨立重驗待 |
| 67-2 地圖及缺口 | 預覽雙向縮放、拖移、＋／－／全圖及可理解無障礙操作；錄路用戶已實測可拖，不把早前不可拖說成已重現，核對定位自跟隨不得搶手勢且GPS採樣不變。Apple底圖名稱受OS／供應商控制，自有圖例/標記雙語，不換服務／不假翻譯。GPS真補錄、同行者實際連通但缺實錄資料、未核對三態一致於預覽、摘要、導航提示；短、不足可重行、單合資格段及首／中／尾缺口例。不虛構定位或方向、不全廢可用段；下一合法實錄獨立核對方向，沒有則未確認到達，已確認連通不等於合法反向或橋層。 | 工程專項及全量回歸通過；真機／獨立重驗待 |
| 67-3 共用相機／即時辨識／導航 | 四模式原固定主操作、更多及仍有效重聽、共享相機與持久辨識開關保留；場景描述先停步，明確啟用及傳送，暫停普通物件播報、失網或取消亦有清晰狀態，導航語音安全和重新核對優先。每模式同等場景與問目前畫面，過期或取消結果不讀。鏡頭、GPS、網絡異常各別提示與恢復，不冒稱安全通行或啟用不存在服務。不開私人flag/不發付費請求。 | 工程專項及全量回歸通過；真機／獨立重驗待 |
| 67-4 同行者與保存 | 改「接近相片」為「拍攝到達前嘅畫面」等可理解操作，沿路候選、未到地標及已到地標相片不混同，原幅數、證據、朝向、核對、拓撲、跨層及資料安全不變。已錄路線手動連通改清楚文字，原真補錄與回退保留。普通地圖導航已實作「記住今次熟路」，提高入口可達，文字／錄音路標及覆核另存清楚，不自動替代舊路／不新增速度升級。 | 工程專項及全量回歸通過；真機／獨立重驗待 |
| 67-5 設定與教學 | 按功能分組、語言/語速/兩辨識開關/場景/帳戶與緊急聯絡/同行者/回饋次頁/教學/私隱/開發測試穩定可達，保留偏好與已實作管理。清楚全行程物件播報 vs 導航中辨識、各自範圍、關閉不表示導航停止。實際資料用途按本機／雲端／路線／本機回饋說明，韌性與可撤權，不抄競品90日或自動診斷上傳。六情境離線語音試聽及清楚「示範」；原詳細說明仍可讀。示範不持有相機/GPS、不開實際導航，不以App取代白手杖、導盲犬及同行者協助。 | 工程專項及全量回歸通過；真機／獨立重驗待 |
| 67-6 集中驗收 | 原兩套Flutter全量及analyzer/iOS原生，場景啟用旗標以替身測、四模式、偏好、已錄路線及普通地圖/選店/兩室內外接續、實際錄路與覆核保存、歷史、失位、雙幅逾時、活動路網與原兩P0/七P1、權限拒絕/離線/語音切換/私隱回歸；實際合成角色UI運行、正常430×932原圖、中英文 compact320×568 2x、VoiceOver語義不冒稱真人。保留4模型SHA與本機設定，1.12.4(67) 未簽署Release與私人Profile，github與版本比較、完整證據、向獨立Codex的重驗提示詞；只推g1-dot。不假稱真機通過。 | 集中工程自驗完成：雙全量／原生／連續UI及兩未簽署候選通過；獨立重驗及真機待 |

**資料流初始核對（67-0）**：正常 YOLO、本機固定問答、OCR、GPS/已錄路線及本機加密資料不重新配置；普通地圖搜尋/規劃會按既有地圖服務傳送所需搜尋字詞位置，不能保證無網路重算；已配置且用戶主動要求的雲端場景、問題意圖與AI助手另外有權限及服務限制，離線讀相片文字保留（無相片不當作離線AI聊天）；帳戶、聯絡人、照片訓練同意分開；回饋先依目前程式實際本機儲存及明確確認分享，不能照搬競品上傳時段及保留期。未新增遙測和個資收集。所有資料用途及錯誤提示需與實際服務分支一致。

**67-1 專項：** Build66 四個新中英／正常大字入口測例原4/4紅。第一輪23通過6失敗，第二輪33通過3失敗，第三輪42通過3失敗（舊U6 rich 2例及英文2×結果標題未建立）；保留舊回歸及真實測具紀錄。修正搜尋標頭/表單在非懶掛載Sliver、結果逐列懶載，實際結果標題完整可見及取得焦點；真字體與預設極寬測試字體各7/7，含舊查詢遲到/取消/離線/零結果/單次讀屏告知／不支援座標不猜，核對地址後只進預覽，不啟動導航。原g23真收藏/去回/重新讀舊資料3/3；U6 rich大字改為新實際捲頁及等待真加密資料完成，最終8/8。原「記住今次熟路」同意、原GPS定位、文字／錄音、實際保存及另存和放棄均保留。12張實際Flutter新圖，六正常/六compact；英文2×導覽標頭會換行但完整，真實VoiceOver尚待驗。三日常入口同尺寸正常圖、最多四真收藏/最近圓、已錄與地圖分開。

**67-2 專項：** Build66 六個新增合成反例全紅：手動連通跨前／尾短段、混合多註記、iOS平台地圖無gesture recognizer、一般及2×示意圖無明確縮放重設。保留兩次修正紅與實測新控件發現（地圖中央拖移，不再當頁面捲動；真手勢測試從地圖以外捲頁）。最終戶外與補錄、歷史／去回67/67通過，獨立12/12操作與4張中英正常/compact圖。兩個實際重行畫面/語音測例在合成前／尾短段與物理連通下不報全程到達。Apple底圖語言依OS/供應商，SDK未有逐MapView強制街名語言；自家標示跟中英文，錄製自由瀏覽不停止GPS資料更新。原生MKMapView測例已新增，集中階段實跑；Flutter合成座標圖非Apple真底圖，真機手勢及實地GPS仍待G2。

**67-3 專項：** 舊共用雲端同意沒有停步告知（原終端紅）；實際熟路測例曾出現原相機收到啟用後，取消沒有即時停止的紅，保留實際日誌；修正同租用立即停觀察，完整回調到原驗證。最終三真導航頁、舊scene及競態共73/73通過，SCENE=true配替身的獨立即時辨識另4/4。各頁停步、取消、5秒局部回退僅原設定物件播報、GPS/位置仍暫停、同鏡頭無第二持有者、慢TTS/失效新語音拒絕；退出需新位置證據且不重播舊方向，開始前不主動查雲端帳戶狀態。真正生產場景未擅啟或付費，3張正常實際Flutter圖；既有安全門檻不變，真機／真人聲音與實地待G2。

**67-4/67-5 首輪及專項：** Build66 原設定／教學入口中英及正常／大字四組新測全紅（現實 UI 未有分組及分情境試聽）；首輪新版17通過4組測具返回/語義釋放失敗保留。修正實際可達控件與測具後，專項40/40通過，含六項新設定／語音試聽（準備語音期間退出不再播、無本機聲音保留讀屏文字），舊語速／持久偏好及帳戶聯絡、候選相片與實際三層兩店三次隔離合成行程。三次同情境手填中文正常46點/16欄、預填中文正常及英文compact各46點/6欄、18相機取相回覆、14保存視角、1發佈版本、重行20合成幀、0雲端請求，不宣稱真人操作數或變快。兩語正常及compact原圖另存，真人TTS/VoiceOver及實地待G2。設定與教學照現有服務區分AI主動送出／AI讀相片、Apple另行同意的網上聽寫、本機模式及回饋覆核複製（非傳送）；場景未啟用不誤顯。

**67-6 完整測試（固定458個建置／測試輸入 SHA-256）：**

- 首次完整 default 1397通過／8預定跳過／13失敗；同期 dual 未完成即停止，不算通過。後續窄修正保留新舊驗證：真EditableText語義節點具有中英文搜尋名、文字輸入及焦點（原廣測找錯祖先節點），支持系統公告時只讀一次／不支持時即時語義互斥；導航中心有限入口保持掛載，舊目的地預覽退出後返回頂部（小屏紅例仍在998px），回歸導航139通過／8跳過及修後69/69。中心地圖手勢與頁面捲動分開，真按新版開發測試入口；補錄阻止過期來源寫入，重新核對只存一次、原歷史及缺口不動；最後精準D3案例1/1。保留原紅例、修後證據及一個不涉及行為的分析格式問題紅；不刪除失敗或降低安全門檻。
- 最終 Flutter analyze 無問題；預設及雙模型/assistant-only、停用Firebase的完整全量，各1411通過、8個原定跳過、0失敗。額外 SCENE_DESCRIPTION_ENABLED=true 且Firebase=false替身的完整即時辨識頁78/78。iOS獨立模擬器 RunnerTests 96/96通過、0跳過、真4模型及原有逾時門檻；新 MKMapView 真原生測試含縮小／放大／全圖、拖移後仍更新原位置與GPS實錄線、重新跟隨。測試不是實體觸屏演習。
- 隔離同一源碼連續角色流程兩配置各25畫面、34次無障礙語義點按、0直接觸摸替代、0雲端請求。其他最終錄製／補錄／跨層及歷史圖測22/22，頁面圖測6/6，新版導航／地圖／設定／教學25/25，四個運行模式的場景停步10/10。凍結後新捕捉187張真正Flutter原圖（137張430×932正常；50張320×568/2倍文字compact）；另有專項歷史原圖分開，合成場景、地址、軌跡與測試資料不是真機。未進行真人VoiceOver或實地測試。
- 兩份1.12.4(67) arm64／iOS15.0+候選皆未簽署、無embedded profile，保留原Bundle。Release 124823776 bytes；私人Profile 135137860 bytes；各188檔，4個隨App模型SHA-256與Build66逐一相同。Release僅雙模型試驗啟用；既有私人Profile的Firebase、App Check Debug、Question AI、Reading AI及雙模型啟用，場景、舊餐牌及餐牌問答、相片限定試驗不啟用。未改生產服務、未提交私人憑證或任何使用者真實資料、無部署、付費AI、裝機。舊Build66及原3個本機私人設定保留；只允許本提交在g1-dot推送。
- 以上為工程自驗，並非全原產品目標或獨立安全接受。原Build65兩份不通過報告及Build66未獨立重驗仍須向Codex交接：重現原P0/P1、弱GPS/錯樓錯出口/真影像、活動路網、普通商場接駁與已選店零按鍵完整路序。真機Apple底圖語言、VoiceOver讀焦點、GPS及FeaturePrint在現場的可用性、模型準確率與熱耗需要另批准G2、視健同行及原助行工具；不保證可單獨步行或過街。現裝機仍為Build66；Build67只為集中工程候選。

**不在本輪**：未批准的可靠物件距離、未知及懸空障礙、空間音效（PHASE）、OSM過街設施、紅綠燈及方向修正、獨立升降機讀層／亮燈、相對高度/PDR、外部地點分享、其他佩戴姿態、LiDAR。獨立研究只能作設計參考；不把競品指南、官方條款或展示當成實地驗收。G2與實際AI另獲使用者批准、真機安全及陪同條件保持。

## G1.15 Build66：產品操作、方向安全與錄路資料完整性（2026-12-27 已批准）

<a name="g115"></a>

唯一基準 Build65 `5bfc27d63997b1b9d562e1c7af058dc4b1ceaf7e`；同一 g1-dot 分支，不改 main、舊 repository、私人設定、不安裝或部署。兩份獨立驗收均不通過：工程 2 組 P0、7 組 P1、5 組一般問題；產品 63 項 A11/B30/C13/D3/E6、兩角色實際模擬器 68/111 操作（含探索及重試，非最短流程），105 個常規測例通過、37 專項共13個負例未符預期（與工程重現有重疊，非新增13項）。本輪依序完成，安全與操作不得互相替代。相機模擬器不足及真機 G2 未驗不得當成實地完成。既有候選、四模型、共享相機、辨識偏好及歷史資料保留。

| 階段 | 已批准範圍與驗收 | 狀態 |
|---|---|---|
| 66-0 基準及流程 | 固定 Build65 及兩份驗收；首頁三入口不加負擔，導航中心收藏/最近、熟路、搜尋及商場入口；預選已錄店自動接續，僅選商場到達後依可靠關聯及入口證據提示選店或完成，無可靠關聯不猜、保持方向安全；同行者管理與日常分離。產品/開發文件共維護，不另起計劃。 | 完成：基準及兩報告鎖定 |
| 66-1 方向與可靠性 | 重現普通手選起點、失位/停鏡頭重認在2001ms及5001ms接受舊影像；所有真正重建位置的雙幅判斷於決定時驗兩幅，不改一般5s/8s；活動路網版本/修訂/封路變更、讀庫失敗、延遲回呼、畫面/方向/語音/重聽及保持目的店，拒絕舊圖；追查雙模型共用相機三次10秒未交結果、有蓋延遲接續和停止回呼首輪不穩，不放寬門檻或改掉既有檢查。 | 完成工程自驗；真機及獨立複驗待做 |
| 66-2 導航操作 | 已錄店只選一次，入口查新圖及面向後零按鍵接續；普通地圖商場目的地，可靠且唯一商場入口關聯（固定識別及座標一致，不只名字/距離）後選「繼續商場導航」或「完成戶外導航」，選店不再選商場。無/多匹配不推斷，無已核可室內通路不可聲稱已到店。保留原手動接續、獨立商場導航、熟路/合法回程、共用辨識及設定，明確取消/返回、收藏最近去重與預覽。 | 完成工程自驗；一般商場到達及預選店接續已合成驗證 |
| 66-3 日常UI/UX | 明確空熟路/空路網/無搜尋結果區別及下一步；收藏成功顯示取消收藏，去重最近空狀態；辨識語義去重、今次/持久及語速、固定控制/保留導航適當重聽；定位不足原因、等候/可重試/求助，非位置精度當距離；本機OCR加入相片提示；雙語正常/compact、大字場景功能關聯溢出、VoiceOver標籤/焦點/語音。不擅自開付費或未批准新功能。 | 完成工程自驗；中英文、正常/大字及場景旗標已驗 |
| 66-4 同行者與資料 | 文字/錄音入口提示、摘要及逐段/缺口語義、智能/手動草稿狀態，未存/寫入中/已存/結果未知及精確重驗、舊版回退草稿衝突保留副本或可恢復路徑；定位前不發布。版本容量預檢、未確認層級文字不丟、舊門搬遷要明確核對仍有效或封閉而非申報自動封、封路清單逐條比較保留其他封閉、去/回/已錄但不可達區分、GPS已接替不報缺相、原圖/媒體/路網/回退保持。戶外同ID保存及回退後刷新，取消遲到歷史頁、所有去程再驗現版；商場來向/面向/舖號及原/新受影響目的店/去回列表。 | 完成工程自驗；真儲存隔離／合成錄路已驗 |
| 66-5 集中工程驗收 | 以兩份報告反例先紅再綠、正式完整兩Flutter配置與analyzer/iOS原生；原功能和版本資料／四模型SHA及旗標；相同合成情境端到端、語義/語音、正常430×932及compact320×568×2原始畫面，分開真機；候選1.12.4(66) Release及私人Profile、原三私人設定不讀值不提交，同g1-dot精確SHA及比較鏈接。修正結束後交付獨立工程及產品重驗，不假稱實地完成。 | 集中工程自驗完成：兩全量、原生、介面及兩候選全部通過；獨立複驗尚待 |
| 66-6 真機與實地 | 另獲明確批准、正確簽署與資料備份後先固定位置相機、FeaturePrint、VoiceOver、模型效能、GPS等測試，再在有視健同行者監督下步行；任何錯向/錯層/假到達/過期重聽停止該場景。 | 待批准，非本輪裝機 |

**66-0 核對完成。** 本機 HEAD、origin/g1-dot 及 GitHub 均 5bfc27d；遠端 main ec50773f。私人三檔原狀只核對 SHA。兩份原報告及其原始反例已對照，按上表任務分工，不以模擬器代替真機。原同名舊 repo 排除。

**66-1 首輪證據。** 固定 Build65 原16個P0對照8通過8紅，修正後相同16/16全過，加10個引擎/實際Flutter介面控制（合計26/26）：普通手選與失位重認2000／2001／5001ms、重新取證、已確認位置5秒有效期重聽、跨兩個儲存實例封閉與回退、刻意延遲舊讀取、背景及讀庫暫不可用、失敗CAS等。原普通5s/途中8s保留；新路網提交同步撤銷當前舊圖，出方向及重聽需核對已認證目錄。16張430×932真實Flutter合成頁面。G2要量度目錄核對延遲與實際TTS/VoiceOver出聲搶讀，未列真機通過。有蓋延遲GPS反例1紅（第二筆先完成，兩個核對同時進行），按收到順序並過時保守撤銷後 normal/delayed/version-change/AX 共4/4；原閾值不改。原審查Build65同binary同獨立模擬器第四次原生10秒逾時。分段真模型時序：8×6開始幀齡22.8ms，首幀前處理2526／推理796／整理84ms，完成3430ms逾期正確棄掉；1280×720第一主模型3065ms不播，後來輔模型579ms有新鮮80類結果，mixed10此前也逾期。修正共用object queue由utility改default（仍低於地標userInitiated）及整段逾時算作原有負荷，保留0.85s丟棄、原10s測試、交替/回退/模型/輸入/熱控。相同獨立iPhone15 Pro Max Simulator iOS27，3個獨立冷啟×2尺寸共6/6退出0，8×6新鮮幀齡801.4(mixed10)/666.1(主18)/393.5(主18)ms；1280×720 349.9(mixed10)/756.8(主18)/337.0(主18)ms；同相機JPEG→Vision地標抽取同時辨識235.9/164.1/88.3ms，無辨識1120.3/262.3/157.9ms，均在原2s內。只測合成幀與抽取能力，冷起差異不推論倍率、不代表真實地點辨別或所有類別同時辨識。最終兩Flutter、同一模擬器全RunnerTests及真機F9/G2仍須驗收。

**66-3 首輪共用UI。** 實跑4個原負例全紅（無障礙「自動播報」重複兩次、開場景2倍字體原底部92像素溢出、中英首次未提示離線讀字）；修後原4＋英文compact語義控制共5/5綠，正常430×932及compact320×568/2×原始畫面。今次標籤和狀態與單次tap清楚，不改原功能與安全門檻；再合併重複提示設定入口，保留原碰撞/路面測量限制及重聽，最終複驗待跑。

**66-4 首輪專項。** 真隔離加密路庫及實際UI 10/10通過：新舊門裁定、原走廊/相片保留，多重封閉及去回分類，真GPS接替後不假報缺影像，回退衝突不默刪，版本上限事前拒絕第9版，舊去程未開定位、歷史遲到不跳頁。正常中英文及compact英文3張原圖；其餘恢復/未知寫入及原完整回歸待執行。

**66-2 運行流程及整合專項完成。** 以同行者原已錄入口可選配對Apple Maps穩定地點識別（支援iOS18+的實際SDK，既有無欄位可讀），不因同名稱或近距離推定商場。到達後要唯一可配對且近指定入口、兩個獨立新鮮合格GPS、同一現行目錄代次與可達店；固定主要「揀店」，店舖列表已有收藏／最近優先。兩個競爭路網、過期或非現行入口、無路可行、未配對及API無ID均不猜，普通完成主流程、更多提供原手動後備。預選已錄店照原旗標及零按鍵接入，實際入口/面向影像核對與原相機保持；非室內已核對前目錄代次有歧義須撤下舊配對。已驗同圖與跨圖改動、重複GPS及改版本負例；只選商場的實地Apple地點ID和入口覆蓋仍待G2。首輪14/20、第二輪47通過5紅後中止（含真compact布局和舊測具等待）；修後最終固定合批8檔77/77 exit0：原linked_walk零按鍵同層/跨層完整完成、取消/封閉、原indoor_transfer/g57、26個P0及五種有蓋GPS含排隊過期、兩新arrival/clarity等全部通過。46張真實合成Flutter原圖另存，包含正常430×932、compact320×568/2×。不能當真人/實地VoiceOver證明。

**66-3 最後共用UI 6/6 exit0。** 含中英文首次本機OCR提示，無相時不顯示讀圖、不發送請求。更多只保留現時重聽與標明今次的兩個快捷控制，主辨識設定提供原有提示偏好、碰撞量測及路面通行未達可靠能力說明，移除更多重複巢狀提示設定；正常及2倍字控制單一名稱／狀態／tap，場景開啟原92px溢出消失，固定操作可達；非真實場景服務及真人讀屏。初始資料及店舖收藏/空路網/導航提示與66-2/4合批同驗。

**66-4 追加專項完成。** 第三輪29/30，末一項同ID預覽測具待轉場舊畫面真卸載才斷言，保留原紅，改真實路由觀察重跑1/1：先後退出補錄/舊預覽，重開同ID v3/實錄GPS/舊有蓋影像保存/不復活回程批准。第三輪涵蓋原D2/D3、同向共用、兩次回退及歷史清理保守拒絕、未確認有蓋下一層級保留、待存/未知寫入回執精確重試不增重複版本、商場搬遷舊門裁定、真隔離儲存與實際合成操作。舊店門退休及回退仍保留資料；歷史缺失不能證明可重開舊門就拒絕。原模板重複版本/封閉/媒體/回程/方向證據不可放寬。第一輪10/10與這些範圍重疊，不合計為總通過率。真相機／真GPS／VoiceOver及同行者實地效率仍待G2。

須保留未驗資料及原門檻。原產品文件低視力相機放大、語音試聽/完整教學/逐類偏好、帳戶與授權、服務可達及其他研究目標，按產品對照表另列缺口，不以本輪操作修正冒稱完成；未批准的相對高度/PDR、燈色、測距、未知障礙、跨裝置分享、橫向/倒掛及LiDAR均不加入。EchoScape 後續可作操作方式參考，不以競品取代產品目標，不延誤安全修復。

**66-5 首輪整合反例及修正紀錄（保留失敗，不取代最終驗收）。** 原全量預設 1365通過／8既定跳過／9失敗；第一輪 dual 在相同程式缺陷已知時停止，保留不完整輸出，不計通過。靜態原35項訊息已逐一處理，沒有引入相依版本改動。九個壓力／舊流程反例：熟路收藏一按（偏好開／關）、回程確認期間撤銷、戶外未確認寫入文字、空商場新提示、缺口逐項語義、商場相機舊流程、英文compact狀態及舊草稿明確選擇。熟路問題由普通唯讀返回不再無故整庫讀取、撤銷時只刷新一次處理；各起步驗證及拒絕舊回程保留。英文320×568/2倍預設字體49px溢出實際重現，改狀態列到下方並限制文字寬度後同測通過。新增相機測試明確等待一幅實際交付及完整串行處理再讀語音，而非固定假時間；低光、兩幅恢復及原語音次數門檻均保留。九檔合批106通過／8既定跳過／1商場舊測固定時鐘等待失敗；精準低光/恢復修正後該完整延伸流程於 default 與 dual 各1/1通過。原始測試與初輪報錯保留，不能以專項相加當全量通過。448份本輪 App 實際建置/測試輸入凍結，最終階段逐項驗證。

**兩份獨立審查追蹤（工程開發者自驗；仍須獨立重驗）。**

| 原 Build65 問題 | Build66 實施 | 測試證據與未驗 |
|---|---|---|
| P0-1 失位後過期方向／重聽 | 兩幅決策逐一驗時、世代及現行圖 | 66-1 26項合成引擎及實際Flutter；G2真時鐘、出聲/搶聲待驗 |
| P0-2 舊活動圖、回退／封路 | 真認證目錄異動撤舊方向，重新讀／重新定位，保留可用目的店 | 真隔離兩儲存、CAS、延遲和背景負例；G2待驗 |
| P1-1 雙模型10秒逾時 | 記錄時序、更正序列工作優先及整段負荷，原850ms/10s、熱控與四模型保留 | 3冷啟×2尺寸6/6；模擬器並非真機，最後原生全量；F9/G2待驗 |
| P1-2 搬遷舊門及新舊去／回 | 現場裁定舊門是否仍有效，保留原圖原相，顯示影響 | 真隔離路網修復與回退，真門及同行者流程實測待驗 |
| P1-3 多封路與回程矛盾 | 逐條比較、區分未錄／已錄封閉／待核對 | 66-4專項去回與替代，實際路網待G2 |
| P1-4 未存報已存、未知寫入 | 未儲存/寫入/結果未知/已確認，精確重讀 | 66-4真儲存錯誤注入、保留同一版；強制退出未手存仍不保證 |
| P1-5 草稿回退衝突 | 保存可讀副本、重核對，無靜默刪除及放寬版本 | 真草稿衝突選擇；原資料保留，G2同行者待驗 |
| P1-6 有蓋順序不穩 | 交付次序有界排隊、逾期保守撤向 | 串行GPS4例、合批加入逾期負例；實地GPS/視覺待驗 |
| P1-7 戶外舊預覽／歷史／啟動 | 同ID刷新取消過時預覽，路線起步前再驗revision/manifest，保留一次點按 | 實際同ID兩導航棧及舊回程拒絕；真機待驗 |
| G1/G2 | GPS接替不假報缺相；事前拒第9版 | 實際加密庫測試；保留8版 |
| G3/G4 | 來向／面向／舖號、未確認層級表單保留 | UI及資料證據，不作定位 |
| G5 | 開場景/英文字體同頁不越界，保留按鍵 | 定向大字專項；正式兩配置及外加場景UI最終複驗 |
| 產品P2 | 空狀態/收藏/定位原因/語義/香港錄路提示/逐段焦點/相片OCR入口 | 程式、正常/compact與合成流程；未宣稱實際VoiceOver、首次真人使用或節省時間 |

四項原審查維護建議（共用核對、型別整理與統一標籤）不是獨立安全反例。今輪只在上述實際問題所需處整理，不把額外大重構當完成功能。產品未實地或未實作目標依原63項對照另行重驗；本輪不重新評級全部產品目標為達成。


**66-5 正式集中工程自驗完成。** 凍結448份 App 建置/測試來源，兩套 Flutter full default／dual 每套1,374通過、8既定跳過、0失敗（各1,382個測例），analyzer沒有問題，額外場景旗標開啟的全份即時辨識介面77/77。第一次9個紅例、停止的初輪 dual、窄修與完整重跑皆保留。專用 iPhone 15 Pro Max Simulator iOS27.0 (24A434) 全部 RunnerTests 95/95、0跳過、Xcode exit 0，原獨立10秒逾時案例整項7.059秒通過，另1280×720完整合成影格案例整項1.801秒；不是實機推理延遲或識別準確率。真 FeaturePrint 合成分數、地標辨認和真機熱控待 G2。

兩次獨立隔離來源副本的連續角色流程，各25個正常430×932畫面、34次Flutter無障礙語義啟動、0替代位置點按、0雲端請求。另完整三層兩店、戶外有蓋、錄路恢復、補錄歷史、升降機22/22（96張原始圖）；打開場景、辨識設定及本機閱讀6/6（6圖）；新商場到達、選店、收藏空清單、權限/不匹配、雙幅過期及商場資料專項42/42（28圖）。舊同情境正常全部手填46次操作/16輸入，預填正常/英文大字均46次/6輸入，18相片回覆、14已保存視角，三次導航、20合成幀、單次相機租約、0雲端；沒有宣稱真人操作數或新功能節省額外步數。真正VoiceOver聆聽、相機/GPS現場等仍未驗。

兩個1.12.4(66)未簽署iPhone候選各188個檔，arm64、iOS15.0目標；Release 124,757,260 bytes（Firebase／各AI／AppCheck Debug關，雙模型試驗開）；私人Profile 135,054,848 bytes（Firebase、AppCheck Debug、問畫面、AI助手、雙模型試驗開，場景及舊餐牌關）。非敏感旗標核對，四個模型SHA與Build65完全一致、未內嵌供應商憑證的 Dart define，沒有重新配置私人AI、沒有服務請求。Profile只保留私人候選，不供組員分發。兩份均確認未簽署、無裝置provision，不是可直接安裝版本；未改用戶手機或資料，不部署。三個本機私人設定只核對SHA不提交；同g1-dot交付，原main與舊版保留。源碼凍結至候選及最後UI完成仍一致。

下一關：獨立Codex重驗同一Build66確切交付SHA的原兩份問題，先重現原P0、P1及正常流程，再以產品目標核對視障／同行者首次使用；工程自驗不是獨立驗收。任何P0/P1安全或資料實質風險先修再安排G2；未有真機前只供桌面/隔離合成測試及視健同行者受控準備。不能宣稱視障人士可獨行。


## 首月安排

```mermaid
flowchart TD
    S["0 核對基線與相機"] --> A["A 辨識與 GPS"]
    A --> B["B 室內共用鏡頭"]
    B --> C["C 錄路與同層定位"]
    C --> D["D 升降機跨層"]
    A --> E1["E1 戶外與熟路重行"]
    E1 --> E2["E2 入口自動接續"]
    C --> E2
    D --> G["G1 整合與自動回歸"]
    E2 --> G
    B --> F["G1.7-F 雙模型試驗"]
    F -. 候選通過後整合 .-> Prep
    G --> UX["G1.5 介面及 G1.6 導航修正"]
    UX --> Prep["G1.7 裝機前整合"]
    Prep -->|交付一個候選版| Phone["G2 集中真機驗收"]
    Phone --> Fix["G3 按實走結果修正"]
```

實線是整合前置。E1、E2 共用同一份 E 清單。戶外回歸在 A 後可開始，同層入口接續在 C 和 E1 後驗證，毋須等升降機完成。F 獨立記錄，G 必須驗證實際採用的模型。

**原四週估算（歷史）**　第一週執行建置、相機及偏好測試。第二週用測試路網和模擬定位驗證錄兩間店、重開及同層接續。第三週回放跨層、錯出口與失位案例。第四週先完成 G1，再將同一版本交給使用者做 G2。週次只供估算，未完成整合不提早交付。

**範圍**　首月用已核對起點、共用路段、兩層及一組升降機走通全程。開發階段 C 處理同層錄路及帶路。[產品方案 C](PRODUCT.md#indoor) 是最終的跨店及多樓層導航，詳見[後續範圍](#later)。

| 週 | 階段 | 前置 | 整合進度 |
| --- | --- | --- | --- |
| 1 | [0 · 基線](#stage-0) | — | 重測基線及未簽署建置通過 |
| 1 | [A · 辨識](#stage-a) | 0 | 偏好、GPS 及播報回歸通過，逐類實拍待驗 |
| 1 | [B · 共用](#stage-b) | A | 共用影格、切換及干擾測試通過 |
| 2 | [C · 錄路](#stage-c) | B | 同層及加密重開回放通過 |
| 1–2 | [E · 戶外與接續](#stage-e) | E1 需 A，E2 需 E1、C | 熟路及零按鍵整合回放通過 |
| 2–3 | [D · 跨層](#stage-d) | C | 兩層、一組升降機回放通過 |
| 3 | [F · 雙模型](#stage-f) | B | 方案 B 已定，26s 及類別表已入庫，接入與驗收待做 |
| 4 | [G · 驗收](#stage-g) | 0、A、B、C、D、E | G1 工程整合通過，[G1.7 裝機前工作](#g17) 待接手，G2 待驗 |

<a name="g17"></a>

<a id="g19"></a>
## G1.9　錄路可用性及路網覆核

基準：G1.8 `5395c34` / Build 46。2026-12-25 使用者確認：短暫 GPS 弱訊號不能使所有已錄路段失效；有缺口的錄路仍可選用已確認部分，補錄自選，缺口不提供未核對方向或虛構連線。按原定順序整合；只修改 `g1-dot`，保留手機 Build 46、資料、相機、AI 設定，不安裝、不部署、不發付費 AI 請求。用戶影片展示室內導航已錄商場列表長按無預覽，優先補上實際拓撲。

| 工作 | 實作／階段及證據 |
| --- | --- |
| 1 短時弱 GPS | 單次或短暫差定位保留最後可信樣本作內部證據，界面不冒充即時位置；最多 8 秒／8 米保守恢復，實際未知段分開，無造點。 |
| 2 即時告警與部分重行 | 確定缺口即時提示；有效軌跡段可重行，缺口撤銷已錄提示，重新核對下一段位置與行進方向；獨立普通地圖須明確選擇及預覽，終點偏差門檻 12 米。部分段完成不宣稱全程到達。 |
| 3 完成錄路覆核 | 全軌跡地圖與起終點、路標、缺口邊界，獨立地圖檢查，不補畫連線；同行者可確認及儲存。 |
| 4 自選局部補錄 | 只在不改寫舊證據、兩端實際核對成功且保留原版本時加入；未驗或不可靠情況維持原部分可用路線。兩端須兩個新鮮靜止定位樣本（精度不超過 8 米，接合位置不超過 5 米），實際新錄連續橋段另存副本；原始 UTC、路標保留。7/7 測試通過。 |
| 5 已錄列表預覽 | 普通選路線不變，長按和無障礙等效操作；完整與部分可用記錄分級，儲存格式向後可讀。 |
| 6 室內多層拓撲 | 長按已錄商場，實際單向邊、封閉通道、樓層及配對／未配對升降機，非幾何比例。2/2 Flutter fixture 及靜態分析通過。 |
| 7 無障礙與整合 | 地圖文字等效資訊與明確 preview 控制；日常選路不加必做覆核。全套 Flutter 和原生模擬器回歸均通過，候選已建置。 |

初輪核心離線案例（包括原戶外測試、新弱訊號、分段重行、缺口拒絕錯位、獨立步行預覽）34 通過、0 失敗。真機 GPS／行走可靠性、地圖提供者實際路線、VoiceOver 及 G2 實走待驗；不以 fixture 冒充真機。

最終驗證（2026-12-25）：Flutter 靜態分析 0 問題；預設及雙模型／四項 AI（Firebase=false 離線）完整回歸均 975 通過、8 預設跳過、0 失敗；核心 34/34、戶外預覽及教學 27/27、局部補錄 7/7、室內拓撲 2/2、標籤 24/24。iOS 原生 Simulator 87/87、0 失敗（02:47 完成），包括 `testG19RecordedOverviewHasNoInferredGapAndNoLiveLocation`，確認概覽不補畫未知缺口、不使用 live location。四張實際 Flutter fixture 畫面：商場地下、L7、戶外長按預覽、錄後覆核；戶外是合成地理示意，非實地 Apple 地圖畫面。

**Build 47 候選**　iOS arm64 1.12.4（47）原 Bundle ID `hk.pathguide.pathguide`；未簽署 Release 123.6 MB（74.9 秒），Firebase／AI 全關、雙模型試驗開；本機獨立私人 Profile 133.7 MB（54.6 秒），雙模型、Firebase 及原獲批四項 AI 開，scene／photo-only／full／detail 關，原 OCR 優先和既有 App Check 私人測試配置。兩個候選四個模型 SHA-256 與 Build 46 相同，保留 mixed10 fallback。Profile 只在本機，沒有私人 token 入 GitHub；手機仍 Build 46。沒有簽署、安裝、部署或付費 AI 請求。保留 G1.8 R4/O4 真機驗收限制、G2 及實際 VoiceOver 待驗。

### G1.9 補充：已錄列表直接改名及刪除

2026-12-25 使用者以室內導航已錄商場列表截圖指定右側管理入口。基準 `03010ec`／Build 47；不修改 G1.9 已交付候選、其他分支或獨立待驗收問題。

- 戶外已錄列表及室內商場列表每行右側獨立管理選單；普通點按、長按實際路線／拓撲圖、等效預覽控制不變。中英文操作與對象名稱提供 VoiceOver 語義。
- 改名使用加密 catalog 顯示名稱交易：原版本 envelope、manifest SHA、ID、媒體及路網幾何不變，定位／接續 revision 不因顯示名稱改動失效；保留補錄及歷史版本能力，名稱比較及 revision 防止過時操作。舊無名稱欄位的資料直接可讀；舊版 App 不識別新顯示名稱欄位，原錄製名稱保留。
- 確認前列出整條戶外路線的記錄／標註／錄音及保存版本，整個商場的當前起點、店舖、定向路段、其中共用路段（已錄起點到店舖可算出的路線，含閉路）及全部已保存版本。不是單一路段移除；其他獨立路線及商場不受影響。核對資料失敗時不提供商場破壞性操作，取消不刪除，變更後刷新列表。
- 新兩個真實臨時加密儲存及 Flutter UI 整合測試通過：從一般選路列表改名、重開加密庫、核對 ID／version／revision／幾何／媒體及原 manifest SHA、拒絕過時名稱、取消刪除、確認只刪指定項目。五張 Flutter fixture 截圖，不是實際用戶資料或真機。真機 VoiceOver 留待 G2；未使用真實資料、未部署或發付費 AI 請求。

- 最終驗證：Flutter 預設及雙模型／四項 AI 離線回歸各 977 通過、8 個預設跳過、0 失敗；靜態分析零問題；iOS Simulator 原生 87/87 通過。Build 48（1.12.4）arm64 未簽署 Release 123.6 MB／75.9 秒及私人 Profile 133.7 MB／266.0 秒均成功；Profile 斷線期間建置完成後於重連核對，兩份獨立候選均保留 188 個檔案及原 Bundle ID，四個模型 SHA-256 與 Build 47 完全一致。私人 Profile 原四項 AI、Firebase、雙模型開啟，場景及 photo-only/full/detail 試驗關閉，OCR 優先與 mixed10 回退保留；不公開 debug token 或私人配置。Build 46/47 保留，沒有簽署或裝機。

### G1.9 後續：COCO 全類別及常用目的地優先（Build 49）

基準 `62efb39`／已安裝 Build 48。按使用者確認 A6 / B23 / C51 COCO 清單及截圖排序；不修改先前獨立待驗收問題、其他分支及私人資料。

- 保留全部原有 0–56 項目 ID、自訂 18 類映射、四模型權重；COCO 0/1 沿用行人 6／單車 11，其餘 78 類追加 57–134，直接核對官方 YOLO COCO 80 索引次序，整合後合約 98 類。語義與模型清單嚴格綁定，惟模型 SHA／shape／NMS 與原始權重不改。COCO 全 80 類索引來源：https://docs.ultralytics.com/datasets/detect/coco/#dataset-yaml 。
- A（行人、單車、汽車、電單車、巴士、貨車）維持自動播報；B23 中央同一視角兩次實際 auxiliary 新鮮觀察才可提示，沿用原 0.85 秒有效性及 0.45 IoU 重疊關聯而非實際距離，較弱分數配合用戶目前播報門檻；C51 只主動問答。兩次同一合併結果不算兩次觀察；變景、過期、回退重設。原 ramp 只查詢限制保留。NMS 分層排序保留 custom/A 在 B/C 前，維持同類 NMS/100 框；語義可能重疊的標誌／固定桿／貨物與特定 COCO B 盒只抑制較弱重疊 B 自動語音，保留查詢及視覺框，不把行人及單車等不同物件刪掉。原導航優先、重複冷卻、中英文本地語言及共用相機／熱回退維持。
- 本機所有 98 類可按中英文名稱提出查詢；既有雲端服務仍只接受原 12 類固定意圖，未部署未擴充授權／額度，無 live AI 請求。辨識模型不具距離／安全／交通燈色的驗證能力。
- 戶外搜尋畫面收藏及最近目的地移到文字／語音搜尋前，保留搜尋、路線管理、收藏資料及重新算路後的確認；widget 視覺及模擬無障礙次序專項測試。全 App UI 審查提議而未擅自修改：導航 hub 照熟路行直入、室內收藏及最近優先、熟路列表收藏／最近完成記錄、過時缺口草稿提示、重行結束確認、「問一下」fresh readiness 一致化、導航 VoiceOver 主焦點及閱讀控制。必要導航確認及錄路同行者定位證據保留。

- 最終驗證：兩套全 Flutter 離線回歸各 981 通過／8 預設跳過／0 失敗、analyze 零問題，新增 COCO policy 3 及目的地次序 1 測試；iOS Simulator 原生 89/89（零失敗），包括真實固定四模型之雙模型合約：自訂 s 184800、COCO n 705600 輸出值，合成梯度各 0 框，只證明模型可載入及 invoke，不宣告手機實測效能／準確率。Build49 1.12.4（49）arm64 原 Bundle ID 未簽署 Release 123.7 MB／75.5 秒，私人 Profile 133.8 MB／57.4 秒，兩套 188 檔，四模型 SHA 與 Build48 一致，COCO manifest 新映射核對；Profile 原 Firebase／四 AI／雙模型開啟，scene 及全部 photo 試驗關閉，原私人 token 未公開。Build48 仍為手機現行版本，保留全部前版，未簽署、裝機、部署或付費 AI。G2 實路、VoiceOver、COCO 物件例及真機熱/效能待驗。

### G1.9 後續：操作流程可靠性修正 R1–R7（Build 50）

基準 `8b383e5`／Build49 候選，手機保留 Build48。按用戶批准次序 R1 缺口／概覽、R2 結束確認、R3 問答證據、R4 無障礙焦點、R5 閱讀保留、R6 全回歸、R7 候選及獨立審查。保留現有安全門檻、錄路證據、模型、私人設定及其他新 UI 建議，不部署、付費 AI 或裝機。

- R1：內部路段尾採用兩個已匹配同一段的有效新鮮高精度定位及現有邊界距離，進入無實錄方向提示的缺口核對，不以原舊端點精度≤10m作最終抵達門檻；真正最後抵達仍保留原≤10m、兩個新鮮定位與確認。下一段需獨立位置／面向證據，重疊拒絕及無推測直線保留。10／12／15 米端點、插入弱定位重設、下一段恢復、最後12米端點不確認、重疊及短段概覽全部專項20/20。修正過時草稿提示，概覽列明未可重行灰虛線及文字／語義，保留實錄。原生 map renderer 留R6驗證。

- R2：實錄重行的系統返回、結束按鈕共用確認，預設繼續。開對話先停定位／音訊、撤回證據及相機停止請求；取消保留同一重行引擎與區段，重新取得 GPS，背景中斷後仍手動繼續；真確認才離開。發現相機不可用時停止 Future 可阻塞定位恢復，故相機仍由原 RecognitionSession 串行管理並即時撤回證據，不能阻塞獨立 GPS 恢復／結束。合成 UI 實際操作、過期 buffered GPS 拒絕、系統返回、原路線保留，連既有重行回歸16/16。

- R3: Four modes require the active owner, healthy fresh timestamped inference (oldest merged evidence <3 seconds), task validity, and camera/source evidence epoch before answering. A healthy zero-detection frame is valid for local queries; partial dual groups only answer verified classes, unsupported/fallback reports capability and cannot invent absence. Interruption/expiry invalidates answers and stale speech; existing cloud 12-label consent contract and local 98 class mapping unchanged. Shared readiness tests 3/3, real independent recognition widgets 54 pass / 8 existing skips. Navigation mode integration remains R6.

- R4: Common camera screen adds explicit accessibility/tab order for destination and guidance, repeat/pause, Ask, scene, more, help and end. Large text retains fixed top help/end and bottom controls, with guidance before scroll-body controls. Stable recovery FocusNode and default keep-trip action on indoor end, return focus after outdoor/replay cancellation without activating controls. Widget traversal + large text + actual GPS/recognition independence + replay confirmation 11/11; actual VoiceOver device focus pending G2.

- R5: Retake is transactional: previous local OCR, photo-scoped answers and context are retained on picker cancellation, native error and no readable replacement; a successful new document alone advances revision and resets prior query/answers. Old response generation rejected; explicit retained-previous labels in Cantonese and English, no cloud changes, photo-only flag remains separate. Controller, actual menu UI, reading/menu question tests 65/65 plus actual retake widget 1/1.

- R6: Full default Flutter and dual + four AI (Firebase=false) each 990 passed / 8 existing skipped / 0 failed; final analyzer zero issues. Real iOS Simulator RunnerTests 89/89 zero fail, includes native map gaps/dash renderer and existing real fixed model contract. Actual Flutter fixture screenshots (short section, replay exit, indoor ready, retake); no production phone performance, VoiceOver or street safety claim.

- R7: Build50 1.12.4 (50), hk.pathguide.pathguide, arm64 unsigned Release 123.7 MB / 77.7 s and private Profile 133.8 MB / 58.6 s prepared as one candidate revision, each 188 files and no embedded provisioning or code signature. All four TFLite SHA-256 equal Build49; Profile Firebase, four approved AI flags, dual model and original App Check debug configuration retained, scene and photo-only/full/detail trials disabled. Release dual enabled, AI/Firebase default off. Prior builds untouched. No new installation, deployment, paid AI, or user data deletion. Main independent review and concentrated supervised G2 device verification remain required.

### G1.9 後續：AI智能助手（AI Assistant）Chat harness（Build 51）

用戶明確改名 AI智能助手（AI Assistant）並改為 AI-first 無障礙對話（非強制相片），以原錄影片的相片＋固定輸入＋連續問答作參考，不照搬其他工具。按四階段：直接對話入口／操作及語音、同圖多輪／取消／本機暫存、獨立 readingChat callable＋原 reading ledger／安全 guard／可擴展 provider、全面離線及原生回歸和集中候選。其他導航及 AI 保持原狀。

- Phase 1: 首頁及安全暫停導航後直入 Chat，不開相機或自動 AI。可選拍攝/相簿、固定文字/粵語輸入、已拍相預覽、新對話確認、AI讀圖/本機原文、回答朗讀停止及大字中英VoiceOver語義；13/13實際 Flutter widget及導航入口。
- Phase 2: 有界成功問答上下文（最多 11 條交替訊息、單條 1200 字、4000 UTF-8 bytes），保留舊回答；更換相片重設 provider 上下文，取消／失敗不替換。實際捕獲分開 provider JPEG 及高解像本機 JPEG，只有後備／明確本機讀原文才運行同相 OCR，不預先耗用 AI。8/8 controller/gateway mock + 4/4 Flutter native bridge contract；iOS Simulator 已驗實際合成相片 capture-only 再同一JPEG OCR，完整原生 90/90。
- Phase 3: 新獨立 readingChat，現有 Qwen、固定 server endpoint/model/secret、Firebase Auth Google UID、App Check、原 reading allowance 及既有帳本 fingerprint／expiry／requestId／atomic reserve/settlement，不建立或重設帳本。12/12 新 mock、73/73 全 backend（現用 Node24，正式 Node22 預部署另驗）。READING_CHAT_ENABLED 需 server opt-in；本輪不部署、不改真實帳戶/費用/配額或呼叫 AI。未部署 endpoint 使用者會見到服務未就緒及可用本機後備。官方 DeepSeek Flash 現支援 text+image（https://api-docs.deepseek.com/guides/vision/），未切換，僅 server registry/capabilities 預留；任何新供應商、有差異費率及服務條款需另驗及批准。

- Phase 4: Final named AI智能助手 all offline full Flutter default and dual+four AI (Firebase=false) each 1006 passed / 8 existing skipped / 0 failed, analyzer 0; iOS Simulator 90/90, four actual Flutter synthetic fixture screens re-rendered using new title and inspected. No device, live service or safety/performance acceptance claimed. Build51 1.12.4 (51), original hk.pathguide.pathguide arm64 unsigned Release 123.7MB / 74.0s and existing private Profile 133.7MB / 57.1s, both 188 files, no embedded provisioning/signature; all four TFLite hashes equal Build50. Release dual only; Profile original Firebase/four AI/dual+private App Check debug unchanged, scene and old photo-only/full/detail flags off. Prior builds preserved; phone still last verified Build48. Only g1-dot. New readingChat endpoint not deployed; real authenticated chat, separate server Node22 exact prior ledger/config verification and controlled paid test require further approval. No user data deletion, installation, cloud deployment, provider change or paid AI calls.

### G1.9 後續：熟路優先三項操作改善（Build 52）

Build51 2840c15 已保全，用戶批准剩餘三項，依序1 導航hub直入熟路、2 室內收藏最近、3 實錄熟路收藏及完成重行排序。保留現有資料、安全證據、首頁三入口及 AI智能助手，無部署、付費、裝機或真實資料刪除。

- Phase 1: iPhone 導航 hub 在新搜尋前加入「照熟路行」直達同一已有戶外實錄列表；直達只選路線，不開相機或自動開始，原搜尋地點及已錄店舖入口分清重新算路，室內及錄路管理保留。中英文語義/實際首頁入口與原設計大字回歸 7/7。
- Phase 2: 一般室內導航在全局及已選商場均前置收藏／最近有效店舖，再搜尋；按穩定商場／店舖 ID 去重，舊資料、已失效／封閉路網不冒充可用捷徑，重新確認 active revision，仍需核對起點及明確開始，保留戶外自動接續與同行者規劃。11/11 focused，含實際語義次序及中英 2×。
- Phase 3: 戶外實錄列表按穩定 route ID 本機保存收藏及最近確認完成重行；收藏、最近、其餘名稱/ID 穩定排序且去重。部分有效路段可收藏，草稿/封閉或不可用路線不作快捷重行。開始、暫停、提前結束、未核對終點不寫入最近；改名不影響 metadata，確認刪除只清除該 ID，舊資料無新欄位兼容。合成加密路線、實際確認控件、預覽、恢復、持久化回歸通過。
- 整合：靜態分析零問題，預設及雙模型+四AI（Firebase=false）各 1014 通過／8 原預設跳過／0 失敗；iOS Simulator RunnerTests 90/90；5 張實際 Flutter 合成 fixture（hub、室內全局、單一商場、確認、戶外收藏最近），不等於真機 VoiceOver。1.12.4 (52) 原 Bundle ID arm64 未簽署 Release 123.7 MB / 77.6 s；舊私人 Profile 133.8 MB / 60.8 s，兩者 188 檔，4 個 TFLite 比對 Build51 完全一致。Release 只啟用雙模型，Profile 原 Firebase/四AI/雙模型/App Check debug 設定保留，scene/舊 photo trial 關閉；新 readingChat 仍未部署。保留 Build48–51，無安裝、真實路線刪除、雲端部署或付費 AI。待主控獨立審查、陪同真機及實地導航驗收。

### G1.9 後續：收藏熟路單步開始（Build 53）

按用戶批准，在「照熟路行」內單次明確點選已收藏及可重行路線，直接以原本共用導航相機/GPS 流程核對起點；保留持久化辨識選擇、長按/按鈕預覽、管理、非收藏詳情頁、結束確認、所有定位和方向安全門檻。語音使用原導航協調器先讀實錄路線名稱及當前狀態，未有地址不假編。戶外地圖、室內及戶外接續室內的開始語音唯讀核對：地圖首步無固定名稱；室內先讀起點樓層，詳細模式個別定位成功才讀店名；自動接續先讀入口及起點，不固定最終店名/樓層。本輪不改其餘三導航模式。合成 iOS Flutter 核心測試涵蓋持久化辨識開關、長按、普通路線、草稿、雙點、錯起點及返回確認。

驗證：focused 29/29；完整 Flutter 預設及雙模型+四AI/Firebase=false 各 1016 通過／8 預設跳過／0 失敗，靜態0，iOS Simulator 90/90。合成路線點按後直接進入實際 Flutter 運行畫面截圖，GPS 等待時無實錄方向。1.12.4 (53) 原 Bundle ID arm64 未簽署 Release 123.7 MB/83.4s 及舊私人 Profile 133.8 MB/69.4s，各188 檔，4 模型比對 Build52 逐 byte 相同；Profile Firebase/四AI/雙模型/原 debug 保留，scene 舊 photo trial off，readingChat 未部署。保留 Build52 及以前版本，無裝機、付費 AI、部署或真實資料刪除。實際 VoiceOver/GPS/步行驗收仍待 G2。

### G1.10　導航接續及雙向熟路（Build 54 方案）

基準 Build53 2d43ebd，使用者批准 A1→A7，逐階段實作及驗證；保留共用相機、既有路線、偏好及聲音優先。未經批准不部署、付費AI、裝機或真實資料刪除。

- A1 開始／接續語音：普通戶外地點、已錄店舖至入口／室內接續、室內自行開始及普通/收藏實錄重行均用真實已選目的地／適用樓層或原路線名，經同一導航語音協調器一次性與第一個有效提示結合。實際語音提交先記一次；定位恢復／暫停繼續不重播，失效 cue 撤銷。專項27/27（中英、VoiceOver、跨樓層、恢復、延遲語音）、重行18/18。
- A2 手動室內接續：有效 linked 戶外行程新「我已到達入口」與自動 GPS 觸發共用同一交接；手動只跳過 GPS 觸發，入室內前保留原任務暫停，要求現行 map revision、原入口/店舖、共用相機、兩新影格及停步/面向。失敗或返回保留目的地及重新定位；同行者協助核對不跳過鏡頭驗證。16/16 linked_walk + indoor_transfer，含 GPS poor、錯/未核對入口、雙點、返回及入口-only 不顯示掣。
- A3 本機複合搜尋：確定性 matcher 支援已錄商場名、店名/別名、樓層與舖號詳情任意次序及中文連寫，正規化全半形及明確樓層等價記號；完整匹配所有條件，不猜樓層、不混跨商場、不使用 AI。保留單一欄位及室內商場名既有匹配；通行/入口真實分類不變。8/8 focused，含實際室內/戶外畫面、錯商場/樓層、13樓唔誤配 3樓，無自動導航。最新靜態0，existing mall/linked regression 29/29。
- A4 戶外熟路回程：原始 GPS、時間、路標、錄音和 manifest 不變；方向獨立視圖，同行者預覽逐段確認已實際逆向通行及限制，許可按精確 route/version/manifest/segment 以加密 catalog 保存，撤銷、改名、重開、競爭修訂及新版本核對。已核對雙向才出明確去/回選擇，未核對收藏仍一按去程；回程重新計算轉向、核對起/終點及面向、不播原去程文字/錄音/路標；部分回程/缺口/原補錄橋獨立驗證，不能扮完整到達。核心及既有 regression 99/99、實際 UI 30/30（其中新4/4）、靜態0、合成畫面3張。
- A5 室內反方向合法路網與出口：保留 MallMap 定向實錄/已核對轉向與配對升降機，不倒轉原相片。同行者可在店舖同一物理節點實拍新離開面向起點，再錄 return segment/turn/lift；獨立 MallExit 綁真正已錄向外到達段與原核對 inward gate，舊 map 缺 exits 安全兼容。出口目標不是店舖，出口 fresh 相片/停步/面向與版本、相機停止成功先自動 callback，不代表全程到達，失敗保留可重試。新 core+widget 8/8、錄路真人操作替身 2/2，既有錄路 UI 9/9 通過；最新 core/既有 route/linked/widget 回歸62/62、analyzer0；出口 observation 失效撤銷，stop 後重驗 map revision 才 callback。
- A6 室內接續戶外回程：在已錄有合法出口的商場或已到店介面選擇實際離店位置、一次最終戶外目的地（本機已保存 Apple 地點或實錄起點地圖重新算路、已核實完整反向熟路）。只列由該店存在已錄合法出口且回程首端與真實 gate 相容的選擇；部分回程維持獨立熟路使用，聯程若未能完整到達可選明確地圖後備，不冒充全程。確認原 map/version/出口、停止相機及語音後自動開原地圖預覽或明確 reverse engine；固定最終地點，重新取得 GPS/起步方向，未核對終點不當完成；取消戶外保留室內待重新核對。3/3 實際加密合成 MallReturnPage→MallGuidancePage→NavigationPage/OutdoorReplayPage，錯 gate/veto/revocation、重新核對同一目的地、最終一次確認；既有相關 39/39、analyzer0。
- A7 完整工程回歸及 G2 候選：靜態分析0、Flutter 預設及雙模型/四AI/Firebase=false 兩套各1049通過／8預設跳過／0失敗，iOS Simulator 90/90，Node24.24 現有依賴的離線 backend mock 73/73（正式Node22未驗）。Build54 1.12.4 (54) 原 Bundle ID arm64 未簽署 Release 123.9 MB/75.3s 及舊私人 Profile 134.0 MB/56.9s，各188檔、無 provisioning/signature，四個 TFLite 比對 Build53 byte 相同。原設定 Profile Firebase/四AI/雙模型/App Check debug 保留，scene 舊 photo flags off/default，Release dual only；readingChat 未部署。原資料/Build53及舊版保留，無裝機、付費AI/部署或真實資料刪除。主控需獨立唯讀驗證 A1–A7，再 G2 同行者陪同實測室內外雙向、錯入口/面向/跨樓層、Feature Print、VoiceOver、相機熱及GPS可靠性。合成 Flutter fixture 與工程通過不代表真機導航已正式驗收。

### G1.10 後續：常用行程簡化及 AI智能助手接通（Build 55）

基準 Build54 `2012d31`；依使用者確認，先執行 S1–S3 操作簡化，S4 獨立核對 AI Chat 服務，最後 S5 完整驗證。2026-12-25 再明確要求新 AI智能助手改用 DeepSeek：撤銷未部署的 Qwen Chat 接通計劃，僅新增獨立 server-side DeepSeek provider 工程，保留舊 Qwen 服務與所有額度；不建立 secret、不部署或發付費 AI 請求，另等部署所需批准。保留首頁三入口、已有路網/位置核對、私密設定及舊候選，只在 `g1-dot`；不安裝、不提高或重設用量。

- S1 路線導航首頁：直接顯示真正可用的已收藏熟路；沿用原選擇及雙向流程，不將普通地圖重算當作實錄；不擅自開始行程。 **已完成**：最多3個可用已錄收藏以原選路及起點核對開始；雙向明確選擇，另最多2個真正普通地圖收藏（同 provider，重新 resolve 及預覽，仍須開始確認），無最近地點或原始起點推測。保持完整列表／管理／長按預覽及 VO，同一入口返回及 app resume 刷新。實際 hub、單／雙向及已改/刪收藏 stale、地圖只 preview、空清單、原入口回歸 9/9，analyzer0，合成 Flutter 430×932。
- S2 返回戶外：已有店舖及唯一有效回程選擇才預選；歧義必須明確選擇，保留出口/定位/面向核對及開始操作。 **已完成**：完整讀取后僅有一個相容目標才預選；雖已預選仍需明確開始，保留更改出發店舖或目標。唯一合法實錄離店/出口可預選，兩個不猜。原 A6 地圖／熟路／取消恢復及新唯一、歧義、讀取不足、封閉 stale gate 核對共 6/6，analyzer 0，2 張實際合成 Flutter 畫面。
- S3 直接室內導航：只預選唯一有效實錄起點/行近面向或保留有效的使用者已選起點；不得猜位置/樓層或自動開始。 **已完成**：收藏及最近店舖與直接店舖使用唯一實錄非空步行路線才預選，保留店門零長度實際位置核對明確入口及可更改起點；多條步行候選不猜。保留有效已明確選擇的起點，revision 改變撤銷，先讀實際樓層／面向及明確開始再開相機。17/17 focused（中英文、2×、小屏、VoiceOver 語義）及 analyzer0，合成實際 Flutter 畫面。
- S4 `readingChat`：先核對現有 Qwen/Firebase 身份、App Check、Secret、共用 reading ledger、UID/有效期/費用與 Node22，再獨立接通此新 callable；不改原三服務或額度、不發真 AI 請求。若配置或權限不足，保留 OCR 並明確記錄阻點。 **預部署核對完成**：原既有服務 Node22、相同區域及服務身份、原 Secret 引用/版本有權、原 reading ledger fingerprint/授權期及限額相容，不重設。官方 Node22.24.0 arm64 離線新 chat 12/12 通過；完整套件直接執行 64 通過/9 因既有 5ms unref timeout 提早結束取消，隔離測試 preload 1秒有界 event-loop handle 後 73/73 通過，未改源碼/測例/門檻。獨立新 callable 的 service-only invoker 及 Cloud Build/Registry 可能費用需獲批准，未部署、未調用 AI。 **最新 DeepSeek 工程已完成（取代先前 Qwen 接通方案）**：固定 `deepseek-flash` multimodal、官方 Chat Completions JSON、thinking disabled、同圖歷史；獨立 server-only `DEEPSEEK_API_KEY` 引用（未建立 secret）。[Vision](https://api-docs.deepseek.com/guides/vision/)／[Pricing](https://api-docs.deepseek.com/quick_start/pricing/)／[API](https://api-docs.deepseek.com/api/create-chat-completion/) 已核。原 ledger 不改 fingerprint/count/IDs/expiry/上限；保留 8192 input/4096 output 上限和 $0.008192 預留，DeepSeek 峰值 cache miss 估價 input $0.30/M、output $1.20/M，完整界限保守最高 $0.007373，不作 cache 或 off-peak 折扣，非實際供應商帳單保證。獨立新 chat atomic settlement，異常 token/超界原 reserve + halt，舊 Qwen 原 reading_trial.js 逐 byte 相同，混用交易互斥／拒重／未知用量驗證。Node22 新專項 19/19 直接通過，完整80/80（既有 timeout 測例有界 preload）。仍需要由使用者安全設定新 Secret、核實 DeepSeek 帳戶/餘額、授權新 service-only invoker 與建置/儲存費並獨立部署 `readingChat`；沒改舊 endpoints、舊 IAM 或額度，無真 AI 請求。
- S4 補充（使用者再確認只保留辨識問答、場景描述及 AI智能助手）：新正式入口只使用 Chat，`app/config/assistant-only.flags.json` 設 `MENU_AI_ENABLED=false`、`MENU_QUESTION_AI_ENABLED=false`，保留 `QUESTION_AI_ENABLED=true`、`READING_AI_ENABLED=true`（新 Chat 實際旗標），本機 OCR 獨立後備。原 scene 尚未獲新的有效 entitlement，保留功能源碼、旗標 false；未擅自續額。直接唯讀核對 `MenuPage` 在 lib 無任何正式 caller，首頁/導航均 ChatPage，native 歷史 readMenu 名稱僅本機相片橋接非 cloud endpoint。新增正式首頁實際 Widget 測例：wifi 可用但 Firebase/Auth 未配置，拍相不發付費請求，要求 AI 讀圖後同一相片本機 OCR 並標示非 AI，mock cloud 零調用（包括 analyzeMenu），17/17 focused、analyzer0。舊 `analyzeMenu` cloud endpoint、原 Qwen secret/ledger 及 legacy 測試/源碼作舊手機相容保留；新 Chat 連通、裝機和獨立審查後才另行批准服務停用，不影響手機 Build48。
- S5 完整 Flutter/原生/後端回歸、實際合成 Flutter 畫面、未簽署 Build55 候選與主控獨立驗收。G2 真機驗收待另行安排。 **工程完成**：analyzer0；正式預設及雙模型+assistant-only flags（QUESTION/READING true，MENU/MENU_QUESTION false，Firebase=false）各1056通過／8既有預設跳過／0失敗。原預期首頁無 OutdoorRouteList 之舊測例只調整為核對 shortcut 和完整管理隔離，21/21 focused，保留原意。iOS Simulator RunnerTests 90/90；Node22.24.0 DeepSeek 19/19 direct，完整80/80（既有 unref timeout 1秒有界測試 preload）。5張實際合成 Flutter 畫面。Build55 1.12.4 (55), hk.pathguide.pathguide, arm64 iOS15.0 target 未簽署 Release 123.9MB/80.4秒（dual only）及原本私人設定衍生 Profile 134.0MB/86.0秒（Firebase/QUESTION/READING/dual/AppCheck debug true，MENU/MENU_QUESTION/scene/旧photo flags false），各188檔無 signature 或 provisioning，四模型與 Build54 byte相同。無 DeepSeek key 埋 App、未安裝／部署／真 AI／真實資料刪除，舊私人設定與 Build54 等保留；手機最後核實 Build48。

### G1.11　半自動智能錄路及完整商場導航（集中 G2 前）

2026-12-26 Darr 明確批准「現在繼續G1.11, 完整錄製路線，實測我等智能錄路及完整商場導航成功開發先至做」。M0 基線重新核對：本機及遠端 `g1-dot` 均為 Build57 `280bd9db2f4c15cb51267ea367f7cb9537873d7d`；`main` 保留 `ec50773f9ef8f8fe86b3b803751a1eb891f3a5cf`；原三本機私密設定未暫存／不提交、Build56/57候選與已裝 Build56 保留。M0 完成，原 M1→M2→M3→M4 次序恢復；集中工程候選 Build58（未簽署），G2留所有真機實地、R4/O4、VoiceOver、配戴、光線、GPS和實際AI。不得以合成測例聲稱實地安全；不另建分支／部署／簽署安裝／付費AI／刪真實資料。


2026-12-25 Darr 要求兩項先完成工程整合再集中驗收，並要求先裝已完成 Build55，再研究、規劃及實作。基線 `12e7b27`；手機已原地更新 1.12.4(55)，安裝前154檔本機備份、安裝後116/116持久檔案SHA相同；原Team/Bundle/有效個人profile保留。其餘候選及私密設定原樣。只在 `g1-dot`；不增加測距/LiDAR/未知障礙功能，不部署、不代付費AI試驗、不裝下一候選。

**M0 現況及依賴（已核對）**：MallRecording仍由人選起點及方向，逐段手動接近及終點各一相，已有原相機mailbox、影格時間/session/generation/route version、品質閘、手動店門/OCR輔助及升降機雙端配對。MallSegment兩個參考ID；MallMap有向arrival BFS及最多一次升降機；MallNavigation/MallGuidancePage假定最終樓層等於當次出𨋢樓層，普通室內仍需選起點。M1/M2資料須先完整再進M3/M4。R4真機FeaturePrint可重複性尚未通過（模擬器CPU同圖/異圖分數重疊，revision2不可辨異圖）；O4 cache未啟用，保留原證據門檻，不宣稱自動定位準確。任意覆蓋位置及高容量延遲必須放入G2。

| 階段 | 工程規格 | 驗收（待執行） |
| --- | --- | --- |
| M1 同行者智能候選 | 只沿用MallCamera、RouteObservationSource及原生最新影格mailbox；新增錄路可選camera health monitor，不強制額外motion permission，不新增相機。曝光/細節及低解析相似度只供選相，非定位信心；session/route/generation/clockEpoch/sequence/host time、最新clear health/view epoch及原始方向綁定，分析後重新檢查；單一sequential loop無堆積或重覆。每段最多6–8張transient，記錄次序，停止及覆核、選相及手動補拍，取消/離頁/背景/相機中斷/變向撤回過期候選，不自動提交資料或造分叉。人確認真正起點、終點、來向/去向、店門、候梯、樓層、逆行才建路網。 | 有界buffer、低質/空景/近重覆、跨session、stale/轉向/中斷/手動優先、單一鏡頭、候選取消不寫圖、實際companion UI中英/大字/VO、原手動/儲存/回程；選相工程不宣稱判址。 |
| M2 有序參考及容量 | MallSegment optional ordered intermediate views，舊資料缺欄空list，原approach/end不變，每段最多兩張額外，實際方向先後、owner/media SHA/observations、fresh monotonic provenance與同capture session，錯段/錯序/重覆拒絕。正式endpoint才可觸發終點/分叉/店門；沿途中途候選不能作到達、轉向、跳段或新的站位；只能保守確認本段/進度，無效候選沿用原手動路段。商場專用總參考最多128、每層最多64、同批比較64、非商場cap64不變；既有加密索引、媒體擁有權、64MiB per route實體/歷史版本、256MiB library、舊格式、原圖原feature與資料保留。容量不足拒絕額外候選，不破壞原路段。較大路網同一live frame feature global batches<=64完整比較才判best/runner-up，不截首64、不刪負對照；任何batch錯誤/過期/health/lease/epoch變化停止方向。若安全容量擴展受阻，記錄具體原因而保留原門檻。 | 舊schema roundtrip；順序/唯一/owner/media/原始不改；候選撤回/取消；容量/單層/總量/舊格式/其他route store；batch complete/global ambiguity/其他樓層負對照、過期/中途error拒絕；加密重開；非終點不得觸發分叉/到達。 |
| M3 完整有向路網引擎 | itinerary擴成typed ordered walk/lift legs（兼容現有single-lift consumers/API）；arrival-state graph只遍歷已核對turn+unblocked segment及明確配對lift wait→exit；finite/cycle safe、prefer fewer lifts/steps，保留單向/封閉/未配對/缺出口拒絕，不推定連接。同次可多程升降機，每程目標樓層非final floor，暫停步行方向，兩幅不同新鮮靜止且面向吻合畫面及實際目的層牌核對才續走；錯樓/反向/舊證據不放行，不越lift預告舊方向。普通室內可自動嘗試已覆蓋位置（只實際已錄stationary start或有向到達view，非中途/店招推定位置）；跨層完整負對照、兩幅新鮮靜止+layout一致、無樓層衝突、唯一候選才確認站位/來向；歧義/未覆蓋/無路保留任務、可選已知起點重試。途中改店/臨時封路先停舊提示及保留原目標，重新核對anchor+最新map revision+blocked overlay後規劃，無法核對不開始、可取消保留舊行程；乘梯期間未核實出𨋢不得改向。保留Build54戶外linked gate、回程及獨立出口證據，不以任意定位代替linked gate。 | 多程G→1→3、合法來向/loop/blocked/one-way/unpaired、exit/中間層語音/錯final floor停、無路/歧義、已錄點/錯面向/stale/停步、明確fallback、改目標/封路/取新map不重播舊cue、普通/熟路/戶外↔室內回程完整回歸。 |
| M4 正式UI及整合 | 首頁仍三入口；直接室內選已錄店，先自動核對位置、失敗才提示已知起點，保留目的地、單一相機、語音優先及持久辨識偏好。同行者選方向、候選集中覆核、命名終點/分叉/店門/樓層/回程，未確認資料待覆核，保留手動及草稿恢復。途中改目的地安全暫停、核對anchor，更新VO語義/焦點、大字、恢復/結束及錯誤。 | 實際Flutter entry fixture，中英/VO/大字、正常/手動fallback/取消/歧義、全Flutter預設及dual+assistant-only Firebase=false、iOS native tests、必要backend offline、UI及操作流程簡化後下一未用版號（預計Build58）未簽署候選，保留55和原Profile/模型/AI，非強制只g1-dot及證據。 |
| G2 獨立真機 | 同行者陪同，實際FeaturePrint R4/O4（CPU/default、新舊參考打分、同異位置/光線/方向/相似走廊）、M1自動選相及多地標與人工對照、同層/跨多層/失位/反向/封路/改點/雙向行程、iPhone熱/耗電/時序/VoiceOver/人工介入。只有真實驗證通過才宣稱正式導航，現在不代發付費AI或額外裝機。 | 每次受控用例不得錯轉/錯層/假到達；另記漏報/恢復、P50/P95、掉幀、操作數；模擬器不當作真機性能或安全保證。 |

**M1 階段證據（續做）**：既有 RouteObservationSource 和 native mailbox 新增可選 health-only 錄路狀態，不另開相機或 Motion & Fitness 權限；Dart 16/16、原生 3/3 通過。方向明確的每段最多8個暫存候選、近似灰階去重、原相機 session/route/generation/context 及有序時間；其間正常 view epoch 可向前，單張分析中變向或失效拒絕；真正分叉／店門／升降機仍需同行者核實。初回正常中文伴行者錄路 UI 之收集→覆核→取消→再收集→採用及手動終點通過，compact 2× review 原 AlertDialog 空間不足已改成全屏覆核、固定 footer；最終錄路候選 focused 8/8（含 normal / compact、遲變向、手動優先、pending取消、背景中斷、低質拒絕）通過。M1 候選工程完成，選入額外參考的正式持久化仍須 M2。M2 已準備分批工具與測例，待候選介面凍結後整合持久保存，不把未選候選寫盤。

**M2 階段證據（續做）**：可選 `intermediateViews` 最多2、沿途有序 reference 不作 anchor/endpoint；舊空欄形狀保留。新組要求 exact route/capture session/generation/clock/observation/image/feature SHA、序號時間前進、各暫存候選原clear health及有效年齡、正常 epoch 不逆退；獨立重拍多圖段拒絕以免破壞順序，須完整重錄或原本手動路段。商場128總／64每層，非商場64，保留原加密歷史64MiB/256MiB庫；容量失敗不覆舊版，明確可只排除本次尚未提交額外相片、原手動端點保留。純資料／實際容量確認及 middle不作到達10/10，原生64傳輸兩批/直接65拒絕2/2，Flutter bridge+真 MallCamera 34/34、analyzer0；每批同一live query，完整全部樓層負對照，view/health/lease/time變更／錯/過期任一批作廢；最新影格平台回報年齡加本機RPC等待超過原1000ms拒絕，不放寬門檻。正式中英文正常／compact actual UI 選一張較早參考及接近相→手動獨立店門／側向→保存→新加密庫重開，驗8/8；8張合成畫面顯示已解碼圖與所選摘要。舊16檔 regression 首輪162通過、1個新容量對話 fixture pumpAndSettle timeout（忙碌時 modal），改為 bounded hit-test 等待，focused10/10後完整舊16檔163/163通過；M2資料來源已凍結，M3開始，R4實地定位尚未驗。

**M3 階段證據（續做）**：MallMap 使用有向實錄到達狀態及 typed ordered walk/lift legs，按較少升降機再較少步行搜尋；只走已核對方向、轉向、配對及開放段，有限循環，原單次 API 保留。G→L7→L9 的當次樓層目標獨立於最終店舖；每次出𨋢須兩幀新鮮停步、面向、實際該層文字確認；錯 final floor 不可跳過中間層、不可跨 lift 預告。普通位置定位以完整所有樓層負對照、同一確定已錄起點／有向到達 view、兩幀時間及停步、面向及樓層不衝突作證據；中途相、歧義和封路不能假作站位。改目的地／本次封路先撤銷舊提示、原目標保留、fresh anchor 復核及最新原 map revision；不能於乘梯時改向。引擎及既有導航41/41、獨立初始定位及樓層證據6/6、scoped analyzer0。沒有實地 FeaturePrint 或導航性能宣稱。

**M4 階段證據（續做）**：日常室內已錄店舖／收藏直接進入既有共用相機自動核對，底層不以預選起點作證據；兩幀實際已錄有向站位、未覆蓋、無路、移動、錯樓層及歧義 hold。超時可選已知起點（實際 compact2× 原彈窗不能點已錄起點，改全屏可捲選擇及固定取消，不重開鏡頭），手動規劃選擇後定位及聚焦必填欄位。普通室內改店／暫時封路先撤銷聲音，原目標保留，核對 anchor 後才換目的地；原戶外 linked gate/回程仍保留固定原任務及核對，不開普通改店捷徑繞過它們。同行者智能選相完成（包括只有接近相時）先停相機、展示全商場未儲存拓撲、樓層、定向段、升降機、沿途參考及未完成連接，返回明確保存；預覽不寫盤、不把待覆核店招變成確認。原手動／回程／容量後備保留。室內入口9/9、同行者29個不同 focused cases pass（原合成方向相過相似被既有閘拒絕，測試 fixture 改正，最終候選9/9）、實際定位／改店／舊版本／compact fallback／兩程升降機／linked 4/4。正常與 compact 實際 Flutter 合成相片已解碼；未聲稱真實鏡頭、VoiceOver 或實地通行。整體回歸、連續操作、候選尚待最後整合。

**M4 整合操作及回歸修正**：同一 AppShell 由首頁連續辨識、問一下、暫停恢復、智能助手同圖 OCR／取消重拍保留、戶外搜尋與熟路、室內目的地及 auto→known→auto、明確開始／結束→同行者錄路→設定持久→首頁，24/24 checkpoint（原21+新3），1/1實際 fixture、24張畫面、0雲端。首兩回 external fixture 平台 view allowlist及 end locator 已更正；第三次被提早中止，第四次完整66秒通過，未移除驗收。首輪全套發現原 linked 旅程臨時封路舊語音未即時撤銷及 compact 2× timeout 固定 dock 溢出39px：修正 trip-only overlay 同步撤銷舊方向／暫停；後續在每一 pending anchor 影格仍檢查實際 persisted revision 與 fresh stationary proof；未寫路網。小屏 recovery 只縮短顯示標籤（Known start／已知起點），保留完整無障礙標籤及系統字級，明確測三個固定 dock tap target。原失敗精確用例 closure1/1、compact1/1通過；新舊 test fixture 型別修正後 analyzer 0，最終預設及 Dual + Assistant-only / Firebase=false 各 1164 通過、8個既有預設跳過、0失敗，analyzer 0。

**最終自動驗收已通過**：靜態 analyzer 0；完整 Flutter 預設及 dual + assistant-only、Firebase=false 兩套各 1164 pass／8既有預設 skip／0 fail；iOS Simulator 原生 RunnerTests 隔離 93/93、0 fail（14.875秒），同一相機雙模型 feed fixture 0.678秒，新 native 64參考批次／65拒絕及 health-only mailbox 通過。上述效能只屬隔離模擬器；R4 再現 revision1 同圖冷19.738–23.579、暖16.119–17.582 vs 異圖16.755，revision2 同圖0–0.001781 vs 異圖0，仍不能判別，原門檻及 O4 未放寬／啟用，G2 真機實地驗證未完成。原 Flutter 24 checkpoint 零 cloud、各階段工程證據保存。Build58 候選已建置及核對：1.12.4 (58)、hk.pathguide.pathguide、arm64／最低 iOS15.0 target，未簽署 Release 124,094,292 bytes（77.6秒）及私人 Profile 134,210,384 bytes（58.7秒），各188個規則檔，無簽名或 provisioning。四個 TFLite 與 Build57 逐 byte 相同；Release dual true、Firebase 與AI false；原私人 Profile Firebase、APP_CHECK_DEBUG、dual、QUESTION、READING true，MENU、MENU_QUESTION、SCENE、PHOTO_ONLY false；無 DeepSeek client API key define。保留已裝實體 Build56、未裝 Build57及所有舊候選、原3私人設定未提交；無安裝、簽署、部署、真付費AI或真實資料刪除。完整工程已完成，交主控獨立唯讀審查，再集中 G2 人員陪同真機及 FeaturePrint 校準，由使用者另行確認安裝。

### G1.11 後續：名稱及導航資訊架構整理（Build59）

2026-12-26，Darr 明確要求先交名稱修改計劃，再實作。基準 d689285 Build58；真機已原地裝 Build58，131檔本機備份，92/92持久檔案SHA一致。獨立實際 Flutter 操作：空白商場三層兩組升降機、兩店，77按掣／16輸入／14合成拍攝；沿同一UI錄製圖導航，14按掣／26影格／1相機；另一個有合法反向及替代路段的合成三層圖 compact2×，19按掣／33影格／2相機，成功改店、暫封、重定位、開始回程後明確停止，未完成室內至戶外實地接續。原生獨立未簽 simulator keyUnavailable/securityd -34018 因缺測試entitlements，原簽署真機未代啟動。實際發現管理頁標題錯mode、搜尋範圍不一致、返回原任務與規劃返程混淆、compact到店返程掣需捲動。證據獨立保存。

| 次序 | 原計劃及驗收 |
| --- | --- |
| N0 | 鎖定Build58、既有配置及分支；核對正式label、page mode、雙語、語音/VO。只名稱、排列及現有入口可達，不改路由或gate。 |
| N1 | 首頁三入口不變；收藏/最近熟路先，主要「照熟路行」「去目的地」；次級「我已在商場內」直達原auto locator；「錄路及管理（同行者）」後置。保持固定控制及原callback。 |
| N2 | 「去目的地」，欄「輸入地點或已錄店舖」，已錄/可接續/只到入口/未有入口與普通地圖分清；地圖風險提示及原開始修改保留。手動入口只開始核對，未確認不指路；更新教學。 |
| N3 | 普通「商場內搵地方」、常去商場地點；原auto locator及已知起點後備。管理頁按mode；「返回原本戶外路線」和新「離開商場，去下一個地方」/「開始離開商場」分清；合法返程及完成兩控件固定，無新路線、自動開始或額外行為。 |
| N4 | 同行者實際名稱：開始沿路自動取景、停止取景揀沿路相片、選作接近相片、加入途中參考相片、使用所選相片、拍攝固定位置／分叉、拍攝接近相片、到達已錄位置後繼續；候梯及出口確認分開、現場樓層牌文字；完成本次錄製、覆核完整路網（未儲存）、返回覆核及儲存分清。原候選、相機、圖和資料門檻不變，原步驟保留。 |
| N5 | 原callback、normal 430×932/compact 320×568 2×、雙語/VO/固定核心控件，完整Flutter雙套、原生及實際連續UI；唯一unsigned Build59，只g1-dot、保留手機58及舊版本/配置、無安裝/部署/付費AI/真實資料刪除。 |

較大錄路（同一multi-floor session、安全暫存跨層、管理合併、一般目的地搜尋真正雙向室內外自動路由）不屬名稱整理，另確認後獨立計劃，不暗中重寫底層。


**N1–N4 專項完成**：N1 normal/compact中英實際固定搜尋及次級商場控件、收藏熟路先及七個管理callback，最終 capture＋戶外回歸23/23（其餘相關回歸通過），English compact短顯示 In mall、完整語義 Already inside a mall，最終重渲8/8。N2 78通過／8既有跳過，四個中英/viewport真實地圖搜尋/未開始前原地圖計算、欄位語義、連接入口及教學。N3 32/32加原商場7/7，compact actual19 taps/33合成影格，新到店固定完成及合法返程按掣毋須捲動，返程仍明確開始、核對出發後手動結束，無戶外服務。N4 30/30（正常及compact中英文完整語義），原三層商場77 taps/16輸入/14合成拍攝/16圖重新完整通過；兩組升降機、五段、兩店、1途中參考及三次保存重開不變。未暗中加入同行者多樓層單一wizard。連續 AppShell 24/24（原Build58全部保留），24圖、0雲端。

**N5 回歸**：scoped及全程 analyzer0；首輪完整1177/8/1僅原熟路測例仍尋找舊「重新算路」字眼，改核對新標籤「戶外路線重新規劃」，不移除保存、位置及原流程斷言，精確重跑1/1；最終預設及 dual + assistant-only/Firebase=false 兩套各1178通過／8既有預設skip／0失敗。N2首回新增測例SemanticsHandle未即時dispose及舊GPS失位字眼預期已修fixture，focused最終全通過。原生 iOS RunnerTests 三次完整均92/93（兩次正常、一次只用預建二進制隔離重跑），同一舊測例 `testDualTrialAlternatesAndFallsBackUsingBundledModels` 行2030第二次推理為nil；相同預建二進制獨立專項1/1，非完整通過。Build58同原生及模型此前93/93；本輪未修改iOS原生、模型、原生測試、時序及安全門檻。共用相機雙模型feed及錄路影格等通過；測例固定等待0.15s與動態推理間隔可能存在負載相關，但未證實根因。完整回歸未全綠，交主控獨立審查；R4/O4 FeaturePrint真機可靠性仍待G2。兩個未簽署工程候選 1.12.4(59) 獨立建置及檔案驗證通過：Release 124,094,292 bytes（離線dual），私人 Profile 134,226,896 bytes（沿用Firebase/AppCheck私人測試及Question/Reading開關；餐牌、場景、photo trial關閉）。兩者原Bundle、arm64/iOS15、四模型SHA同Build58、無簽署或embedded provisioning。保留Build58實裝及所有原資料；未安裝、部署或呼叫付費AI。

### G1.14 智能補錄與路網重用（D0–D4，Build64 工程候選計劃）

使用者批准 D0–D4。精確基準 Build63 `2f7edf5b407e6e5ec24686378ebb28ec6a5dd930`。2026-12-26 限額暫停後重核：正確 Mac g1-dot 工作樹、origin tracking、遠端 g1-dot 一致；遠端 main `ec50773f9ef8f8fe86b3b803751a1eb891f3a5cf` 不變。三個原私人配置只核對雜湊、不讀值、不加入Git。舊同名 repository 不使用。既有交付及實際 Info.plist 是1.12.4(63)，pubspec 預設1.12.2+32 不代表舊程式；本輪以提交及明確編譯版本驗收。D5核心整合原不納入本輪；使用者其後批准接續 Codex C1–C4 完成結果。先保全 D0–D4 Build64，D5 另驗 Build65（同 branch），不縮減原本驗收；不改定位演算法、推理調度、原生相機/語音擁有權、安全門檻、模型或服務設定。不裝手機、部署、付費AI或碰真資料。保留舊版，只推送 g1-dot。

| 階段 | 工作及驗收 | 狀態 |
|---|---|---|
| D0 基準及差距 | 核對原手動接駁（實地連通註記不是 GPS 路線）、獨立缺段補錄、戶外和有蓋版本留存、商場定向共用路網、智能／手動補錄、草稿及舊版回讀；兩角色證據及版本分開 | D0 基準與差距核對完成 |
| D1 錄路失敗及恢復 | 真正本機儲存能力預檢，失敗可重試及保留未確認輸入；重現有蓋入口名稱、位置類型、行進方向離開重入消失；相機失敗、智能／手動模式、退出及草稿恢復；未保存、草稿、已錄、部分可重行界線清晰，未確認從不發布 | D1 完成，9/9專項及兩套全回歸通過 |
| D2 只讀補錄清單 | 使用原實錄軌跡、定向圖及合法路徑，找缺口、未確認/封閉/未配對、共用段和起點來向、去回方向及店舖影響。只讀分析不寫原資料或導航規則。同入口A/B、店舖搬遷、共用分叉封閉、單向、過期版本、欠證據負例 | D2 完成，9/9專項及兩套全回歸通過 |
| D3 既有管理及預覽接入 | 在原戶外預覽／商場管理加入清晰補錄清單、選定任務接回既有安全補錄流程；核對原/新版本及受影響目的地，明確覆核才保存；原圖源媒體歷史留存、格式兼容、部分可用、人工接駁、合法回程、方向／實地地標／樓層核對保持。格式不支援安全片段替換則沿用整組補錄，不虛構修復或自動轉向 | D3 完成，合成專項及正式兩套全回歸通過 |
| D4 工程驗收 | 戶外錄路/中斷/缺口/補錄/去回/冷重開；商場多樓層多店/共用段/覆核保存；舊資料/失敗/回退及不中斷正常導航。正常430×932/1×原圖與compact320×568/2×分開，中英、語義焦點與語音。兩套完整Flutter、analyzer、iOS原生隔離模擬器及連續實際Flutter UI、四模型SHA、1.12.4(64)兩unsigned候選、GitHub g1-dot比較。G2真機及D5另行驗收 | D4 工程驗收通過；兩候選完成 |

**D0 既有證據及差距**：Build63兩套Flutter各1259通過/8既有skip/0失敗（預設及dual+assistant-only/Firebase=false），analyzer0，iOS原生94/94，合成三層兩店及同一有蓋路線。同行者獨立首次使用220次工具介面操作（219有計時，包含工具延遲）；正常Simulator簽署後實際保存及冷重開99米合成路線（42/57兩段，一個未核對缺口），智能商場草稿重開保留。首個unsigned候選 Keychain -34018 缺Simulator entitlement是環境故障，並非已重現的正式App儲存程式故障。正常簽署另實際保存冷重開57米合成熟路（準備者結果，非視障角色）。有蓋未拍未核對欄位離開重入消失、手動模式相機失敗重填商場、草稿狀態不清，D1先重現。未核對回程、商場未實錄、相機硬件及真VoiceOver/實地GPS限制分開。視障首次使用正式報告仍未完成，不當驗收。手機最後核實Build62。功能數據研究16組資產、24比較表、11組G2測項；D2/D3對應T1少重錄。不加入其他未批准功能。

**D1 實際修復及證據**：原 Build63 E161–167 中英文兩次界面重現未確認距離「63」清空，修後同一次錄製重開保留文字／選擇、未拍攝未核對絕不當定位。正式路庫及 Keychain／容量／加密暫存檔寫、讀、刪預檢，失敗唔開錄製，可重試。真加密合成草稿按返回、檢查命名儲存後冷開新store，兩個新GPS核對最後位置才可以續錄。未確認欄位只可保存到有可核對原端點、不可發布的草稿；已錄部分可用路線不帶入未確認資料。商場已核對位置、同來向同方向同樓層重拍才預填未確認文字，唔借用過期相。9/9專項含 ack-late 同草稿ID、原輸入 exact retry，未有發布；5張430×932原圖。無可信原GPS無可續錄草稿；未按儲存突然被殺程式不保證復原；預檢非將來容量保證，車橋／鎖屏需G2驗收。

**D2 只讀分析證據**：RouteRepairAnalysis 根據實錄軌跡、現有合法去回行程及明確同行者申報，列出缺口、未錄段、店舖變動、封閉路段、未配對升降機、共用及替代行程；沒有實地申報不能推斷店舖搬遷。9/9專項：同入口兩店、單店申報、共用走廊封閉、可替代實錄路、舊版本申報不套新版、兩次升降機未配對、戶外短段及無GPS另一端、既有人工連通及有蓋證據。原路網及地標 SHA 不變，無資料寫入、無自動開通或導航門檻變動。

**D3 新發現 P1**：合成實際操作選封閉段→同一店新入口→新舊路線核對→保存新版本，原地標及媒體留存；再測底層回退時發現舊版會重新放開現已封閉段。不得交付該狀態。已修復：回退同時保留舊版及目前封閉，目標版無法表達目前封閉段則拒絕回退、保留當前版本。原本樣例歷史畫面不是正式商場庫；原管理頁加歷史查閱及明確回退。戶外歷史保留部分路線性質及原圖，回退不自動復活回程核對。D3 實際4/4（同一店新入口、原先封閉保持、原媒體hash保留、版本回退、錯版本拒絕；英文字體compact及戶外指定GPS補錄）；Mall history 4/4及Outdoor history 2/2 附合成真加密讀回、語義/操作、部分路線歷史及v3/v4後繼版精確確認，關閉新段但舊版不能表示時不回退。原H2儲存重試3/3保留。第一次完整兩套各1287/8既有skip/0失敗，靜態6項提示修明確mounted、括號及未用import後再跑同一最終源碼，analyzer0。正式D4已完成：analyzer 0；最終兩套Flutter均1287通過／8既有skip／0失敗，退出碼0；隔離iOS原生 RunnerTests 94/94、0失敗／跳過，xcresult與逐項紀錄一致；獨立兩套連續UI各25檢查點、34個無障礙tap、0替代觸控、0雲端請求，另20項含正常及compact的截圖實際測試通過。147張原始PNG，116張430×932正常，31張320×568/2× compact。Release/Profile 1.12.4(64) unsigned、arm64、iOS15.0 minimum deployment，124,623,968及134,872,160 bytes；四模型SHA與Build63完全一樣，兩份候選旗標依原批准配置；未裝機、部署或付費AI。原三私人配置核對完全相同。未有真機或實地驗收。

### G1.14 D5 核心定位實證整合（Build65）

使用者最後批准由 Dot 正式整合 D5，另一個 Codex C1–C4 原生研發已完成並保持閒置。D0–D4 獨立正式交付 Build64 基準 f3c44b3433bf99eaf67424e8101428add29f5baf（analyzer0，兩套1287/8/0，原生94/94、兩套25實際操作檢查點各34無障礙tap，20專項UI、兩unsigned候選）。原 Core63 研究基準2f7edf5，原研究197隔離Flutter測試、29檔 SHA逐一核對；16檔補丁全為獨立工具，不是正式功能。本輪只採實證支持的安全修正，不整套套用。批准後無裝機、部署、付費AI、真資料或新功能。

| Codex研究 | D5決定及依據 |
|---|---|
| C1 FeaturePrint | 保留原Vision版本、比對門檻8及次佳差2、原全圖比較。不採快取或版本切換；模擬器A/B像素不同但12/12同序特徵完全一樣，未證真機辨別能力。 |
| C2 核心位置確認 | 採最小正式修正：真正決定時距首幅擷取不超過既有2,000ms。Build64基準實跑14例9通過、5安全斷言紅：升降機出口、入口、靜止重新定位、店門、實際頁面逾時仍發轉向。前Codex只重現升降機，其餘三路徑本次真引擎獨立重現。同一門檻在observe核對有效本幅後、任何方向/位置決定前，清除四類逾時首票。保留有效本幅作新首票、既有匹配/方向/樓牌/步數/靜止/版本/相機規則，原普通5秒/8秒不變。14/14原對照綠；另加錯樓層、錯出口不借舊票後15/15精確專項通過。整套歷史否決候選不啟用（合成誤放9/14→1/14但原正確新增誤拒2/6）；待G2。 |
| C3 GPS／有蓋接續 | 原時限及安全等待保留。延遲重播觀察，兩次共同GPS偏移4米仍可能一致，不代表絕對位置可靠。無實證支持延長門檻、推算位置，PDR/相對高度未加入。 |
| C4 雙模型 | 保留原雙模型、共用相機、過熱及fallback與語音優先。候選熱機換序使主模型開工間隔中位1.557→2.303秒，外層相機等待兩方案0/3組確認。無真機效能收益，不正式啟用。 |

D5 實際頁面受控合成單相機時鐘及真實Flutter語音提交：首幅2000ms原合法轉向；2001ms實際畫面「未確認L7嘅出口同面向／方向提示已停」，保持Top Shop目的地；更多操作「重聽下一步」只提交等待／方向停止語音、不播舊左轉；兩幅新鮮證據及新樓牌確認後恢復 West exit 左轉。單一相機 lease 不變。15/15針對測試、含原跨層/實際UI相關合計25/25，最終analyzer 0。正式兩套Flutter各1302通過／8既有skip／0失敗（exit0）；iOS專用模擬器RunnerTests94/94、0失敗／跳過，xcresult逐項一致；兩套獨立連續UI各25檢查點／34語義tap／0替代／0雲端，另22/22正常及compact實際截圖。146張原PNG：115正常430×932、31compact320×568/2×。1.12.4(65) Release/Profile unsigned arm64、iOS15最低部署候選已成功編譯及獨立清單核對（124623968／134872160 bytes）；四模型SHA及原批准服務旗標保持，三份本機私人設定SHA與Build63/64基準一致。只一處正式定位檔14行新增、3新測試、原主文件。無部署、裝機或付費AI。未驗真iPhone、實際起播時間或現場可靠性。

原 Codex 文件 SHA: report 593a4ae98479eee3846d8f9b5d2aad771c11ca8b97f321ec00b14bd8cb774ec1；patch 3363a325da240b7232f41f4d9fded267430dd0b9d245beb3341ab66409f66def；研究ZIP 8e2b3b6a9f984385aa8a103d7c9b36233bd0b73f52186f01624477d39c786497。研究工具及證據保留原獨立成果；沒有把整套未證候選置入正式導航。

### G1.13 視障及同行者操作優化（Build63 計劃）

使用者批准。基準已裝機 Build62 `5d57ad19061d9fe3d3775b9e24a3a4782e55182f`，正式兩套 Flutter 各1252 pass/8既有skip/0 fail、原生94/94；App 1.12.4(62)，裝機前後92/92個持久檔案 SHA相同。本次只在 g1-dot 原分支，以唯一 Build63 unsigned Release/Profile 候選交付；無批准裝新版本、部署、付費AI及刪改真實資料。不改舊repo、main、舊候選、私人設定或四模型。

獨立 Build62 雙身份審查：25個首頁連續操作檢查點，34個無障礙 tap、0替代觸控、0雲端；145個其他實際UI測試通過、8 既有預設 skip；同一實錄有蓋路段及三層兩店正常/compact測試。錯誤有蓋出口停低及出口GPS等待未播報的P1已於Build62修復，本輪不可退步。正常三層兩店操作基準46 taps / 16 inputs / 18次相片回覆 / 14已保存畫面 / 1版；英文compact預填fixture為46 taps / 8 inputs，有不同語言及預填條件，不能宣稱中文步數已減半。

| 批次（依序整合驗收） | 工作及驗收邊界 |
|---|---|
| V1 指示及名稱 | 中文/英文/VoiceOver名稱、狀態或教學一致：問目前畫面（保留問答範圍）、場景描述按真實可用狀態而非「場景關閉」、今次與長期物件播報、重試物件辨識/重新確認位置、離線讀相片文字、選擇我身處嘅位置、已錄N個可用起點、照熟路行。重要提示「發生事→應做乜→核對後才繼續」，有蓋錯出口/過期停止、出口等GPS及已核對下一段方向；保留Build62證據閘、freshness、dedupe、相機及語音優先。雙語，正常/compact、實際語義及語音回歸；不能為改名稱擅開服務。 |
| V2 日常共用介面 | 統一共用辨識設定解釋本次與持久設定、導航時物件辨識/所有行程物件播報/語速；兩開關影響有效播報要明確，導航必要定位相機及提示不因物件設定關閉。沿用已實作收藏及最近熟路前置、快捷起點核對、合法去回方向、單一搜尋、商場內入口、自動接續；不重做或加第三入口。四模式保留固定主掣與更多操作內有效重聽，AI答案重聽不變。正常/compact UI、語義/焦點、設定持久和舊行為回歸。 |
| V3 同行者 | 預填可重用商場、樓層、升降機組、固定地標及店舖；提示/建議與實地證據分開，實際位置/面向/方向/分叉/樓層/升降機/店門及資料修改後仍要明確核實，不自動確認。統一「錄製路線→檢查路線（未儲存）→儲存路線」，保留手動、補錄、部分缺口、人工接駁、不套寫GPS及不覆蓋舊資料。有蓋段「入口→沿路地標→出口」，橋上／地面／其他為手動清楚選擇、不可推斷樓層，方向和GPS核對不變。實際同一三層兩店＋同一有蓋合成錄製重行，量度操作/輸入數同Build62同條件比較，保留原錄路/相片/拓撲/版本/語音及回程；正常和compact分列。 |
| V4 整合交付 | 每批專項+集成真實UI流程（包括首頁、熟路、地圖、商場、AI離線及權限/求助），430×932/1×正常原圖優先、320×568/2×小屏幕壓測分開，VoiceOver語義不當真機。完整兩套Flutter、iOS原生、analyzer、unsigned Release/Profile 1.12.4+63、四模型SHA及既有批准配置，資料／私人配置核對；GitHub只g1-dot提交及推送比較連結。重大失敗查因，不降低測試閘。 |

不新增本計劃外的功能或改變證據門檻。行人燈狀態辨識、距離及未知障礙、相對高度與連續 PDR、裝置／佩戴拓展，以及 G2 真 GPS／FeaturePrint／真 VoiceOver／實地跨樓層等，仍是後續研究或真機驗收（未批准在Build63實作）。使用者只需整合測試版本，未獲另行裝機批准。

**進度：** V1 已接入四個共用運行頁、AI助手及商場入口，雙語字眼及使用教學更新；場景服務依已知啟用、權限、相機、用量、許可、連線／未確定原因顯示真實狀態，未發出費用請求。重新定位與辨識重試分開，有蓋出口指示說明企定、等手機核對戶外位置及下一步方向、聽到方向先再行。第一輪專項120 pass/8 skip/8 fail：較長英文2×壓縮熟路起步方向按鈕；其他為V2測試語義資源收尾、V3新覆核及字眼的跨批接續。V1 修正短可見標籤保留完整讀屏名及原點擊驗收，專項45/45，實際中英正常/compact、商場入口、有蓋同圖錄製→重行及語音14/14，38張真實Flutter合成畫面。小屏 Scene 最後可見短字修正待V2同原hit-test重跑及V4全回歸。

**V2 專項已通過：** 共用辨識設定以相同詞彙明示「今次自動播報」與「所有行程：播報物件名稱」，只按真實開關顯示關閉原因（不聲稱兩項開便一定辨識得出），導航物件辨識關閉亦不停止導航提示／定位必要相機；語速只改App而非iPhone讀屏語速、場景資訊量仍沿用舊值。獨立頁、導航設定及通用設定同一語義，原偏好key、語音及相機路徑不改。實際中英正常／compact切換、無障礙、原因、持久偏好及更多操作5/5；熟路收藏≤3、最近完成≤2、去重及搜尋前順序、單合法方向核對起點、合法回程選向、普通地圖／商場入口與V1最後compact安全按鈕回歸36/36。15張原畫面（9正常、6compact），英文雙關提示簡短仍保留兩原因、完成固定可達。初輪舊開發試驗入口測試點在高600畫面下y=614；修正只令原按鈕捲至可點後執行，保留「錄路相機試驗」與原說明驗收；早期新增語義handle收尾也修正為測試結束前正常釋放，產品入口未改。

**V3 專項已驗：** 新增沿用已錄升降機組及樓層可選（不預設現場為同組）、出口地標名與樓層牌分開，只有當次影格文字可明確分辨才預填；只見正確樓層牌而無地標名仍不可確認，錯樓層或歧義不配對；供選標籤仍須人手確認，不當定位證據。統一「完成錄製，檢查路線」、未儲存圖及「儲存路線」，簡單路線亦先檢查、明確儲存一次；有蓋錄製明示入口→沿路地標→出口三步、橋上/地面/自訂層級及鏡頭面向vs行進方向，手改必撤銷確認。相機、GPS/視覺證據、資料保全、補錄/人工接駁/缺口與原安全閘不改。初輪15檔專項72 pass/5 fail：其一錯樓層及歧義測試誤期望預填出口名，其二三簡單中/英實際相機停時清臨時門口欄位導致覆核儲存掣消失（真正新UI缺陷），其四前序提早失敗造成測試相機channel清理，其五戶外出口新未儲存字眼舊英文期望；修正只傳停止錄製當刻的實際完成路段覆核意圖，不取代原相機停確認、店招覆核、發布與草稿保護。涉及測試重跑12/12，最終正常/compact同一錄路→重行5/5、78張原圖（48正常、30compact）。P4 中文手打46 taps/16 inputs保持；本版同中文相同fixture接受當次可辨文本建議、逐項確認46/6（8名稱及2樓層牌預填，不將此差異全歸為本版新增）。同條件舊英文compact已預填46/8→本版46/6，2個省重打係相同OCR ['L1','A出口']、['L3','B出口'] 改為分開地標名與樓層牌，非減相片/確認。每組原18相片回覆、14已保存參考、3相機時段、1正式版，同一重開地圖導航3 taps/20合成影格、兩次轉層、0雲端。實際有蓋同一錄製證據重開、錯出口／過期拒絕、正確出口等GPS播報與相機停/原GPS方向綜合驗證。不把重疊測試計數相加、非實地或真VoiceOver。

**V4 Flutter 結果：** 最終相同162個 lib 檔 SHA-256 核對後，用獨立隔離App首頁連續操作正常配置1/1與雙模型配置5/5（含4幅中英正常／compact實際介面）；每次25個檢查點、34次無障礙tap、0觸控替代、0雲端。首輪全量因analyzer 3項格式lint及兩項實際GPS相機重試測試同時找到主頁/模態相同新字眼而主動停止；修正純格式、確認模態只暴露一個可操作語義及原方向/重啟/持久斷言後專項4/4。下一個完整標準與雙模型兩套各1258 pass/8 skip/1 fail，唯一失敗為既有compact英文測試仍期待舊可見短字 Known start，實際新版 My location 及完整 Choose my known location。只修測試期望，真掣仍hit-test、完整Tooltip、原定位/相機/方向斷言不改；精確兩配置各1/1重跑通過。最終同碼標準及 dual + assistant-only Firebase=false 各1259 pass／8既有預設skip／0 fail，analyzer 0。iOS Simulator 原生94/94、0 fail、0 skip、shell exit 0，xcresult逐項記錄相符。未接觸真手機。兩未簽候選已成功編譯、核對為 1.12.4(63)、arm64、原Bundle ID、最低iOS15、無簽署/Provision、四模型SHA與Build62完全一致。Release 124,458,848 bytes：dual=true、Firebase與所有AI=false；Profile 134,674,016 bytes：Firebase、App Check debug、dual、QUESTION_AI、READING_AI=true；MENU、MENU_QUESTION、SCENE_DESCRIPTION、PHOTO_ONLY_READING_TRIAL=false，與Build62原批准模式相同，無AI provider key define。私人本機三檔雜湊3/3保持、舊候選未覆蓋。Profile含私人測試配置，不公開或上傳；本輪未簽或安裝手機，裝置保持Build62。原生測試產物的CFBundleVersion仍為62，不能當Build63首次使用Simulator候選，須交付後另由獨立準備者從最終SHA編新版模擬App；盲測角色不得先讀源碼或規格。

### G1.12 香港戶外錄路及已錄有蓋路段混合定位（Build62 計劃）

使用者批准，基準 Build61 `c67cd76`，原版本、私人設定、真實資料及原路網不變。按 H1–H4 依賴順序及 H5 共用頁辨識設定做完全部工程，唯一 Build62 unsigned；只 g1-dot。紅／綠行人燈狀態辨識為獨立研究提案，**未批准實作**，本輪只記錄固定過路設施地標，不提供通行許可。

| 階段 | 工程與嚴格驗收 |
| --- | --- |
| H1 | 戶外錄路固定常用左／右轉、路口、台階、行人過路燈、斑馬線，固定其他路標入口與停／續、撤銷、完成。原16類全保留，新增具香港語義的有聲行人訊號、過路安全島、斜道、升降機、扶手電梯、港鐵站出口；只固定已錄地標，紅綠燈不判燈色或可以過馬路。人為標記仍需實際GPS／明確有蓋證據，回程不回放去程標記；中英、VO及小屏可達、舊enum name與資料兼容。 |
| H2 | 有蓋段錄製及儲存：在同一戶外錄路任務由同行者明確確認有蓋入口、層級（橋上／地面／其他實際已錄層）、面向、真實固定地標、分叉或轉向、出口及方向。以現有共享RouteCamera、MallCapture/FeaturePrint與既有影格品質/加密媒體/原圖範圍為基礎；新增有向covered passage metadata/schema11（舊GPS schema9兼容），照片/feature、owner、原routeID/版本與序列證據、同一加密資料庫；不造GPS點/直線/距離、不改人工連通註記語義。實際進入時弱GPS可以錄視覺段，但入口/出口與原GPS段兩端證據不足則僅保留未核對段，不能發布假接續。新鮮磁向與物理確認，攝影取消/遮擋/低品質/容量/中斷時不發布部分假方向，保留原資料、原真GPS補錄、保存副本/同ID版本策略須保留原實錄證據及真實provenance；反向沒有獨立錄製證據不反轉視覺、路標或語音，支持明確另錄合法回程／分叉。 |
| H3 | 混合重行：只在當前已錄GPS段尾與精確相鄰已核對covered候選、獨立兩幅新鮮清楚相同唯一視覺入口及面向時，停GPS方向並切換單一共享route lease（不可同時持有原vision與route camera）；以現有全局FeaturePrint+alignment/rival負對照及可用步數/靜止證據，在有向路段依序核對視覺anchor。相對步數、IMU姿態及可用相對高度僅有限輔助，不能代替真實位置/面向/層級，無新鮮可靠證據停止精確指示。相近橋上/橋下及相似柱分叉不靠2D GPS選擇；入口與出口/原路箭嘴及弱GPS恢復要全新驗證，不用同一證據跨過兩個模式，出橋真實圖像+GPS獨立重核及方向後才恢復正常GPS；取消、失位、方向不明、掉頭、舊帧、背景、模型fallback時fail closed。普通地圖路線仍為獨立顯式選擇，不生成假錄路。 |
| H4 | 真正錄路及重行實際合成UI：同一路地面→有蓋/天橋→地面、多重出口/分叉、兩橋上下同GPS、無GPS/錯出口/方向/回程、失位/遮鏡/停走/步數跳變/相對高度無效、GPS回復等。原路無新媒體仍可讀、加密CAS/取消/容量、G1.11原室內/熟路/戶外/AI整合保持；完整雙套Flutter及iOS native、normal 430×932/1×優先和compact另列；R4/O4、真實有蓋橋與橋下、GPS/VoiceOver/熱/安全待受監督G2，不虛構真機。 |
| H5 | 四個共用GuideCameraStage主要重聽位置統一辨識設定（Recognition settings），用既有持久objectSpeech、語速、可用sceneDetail與現正運行的偏好，必要模式-specific disable/說明；信心技術參數保持進階；無新頻率/付費服務。原普通辨識讀目前新鮮結果及三個導航正式重聽有效指示搬到更多操作清楚可達，不刪功能/不播過期；導航SOS、暫停、相機、語音優先及AI Assistant/閱讀答覆重聽不改。四模式共用UI、雙語/VO焦點及偏好回歸。 |

工程依賴先H1固定UI與型別；H2先數據/媒體schema及錄路；H3先bounded局部定位engine及資料連結後相機/UI交接；H5可在無檔案衝突下並行；H4最後全量整合。工程期間無部署、付費AI、真機簽裝或刪資料。Darr 隨後已批准完整候選全驗並提交成功後，原地安裝至原測試 iPhone；裝前備份及持久資料 SHA 核對、獨立簽署副本、確認原 Bundle/Team/Profile、裝後版本/持久 SHA 核對。若重大測試未通過不強行裝。毋須啟動 App 或進行付費 AI/實地驗收。

**H1 初步工程證據：** 固定常用路標及完成/撤銷/停錄操作，保留原16類，新增8類實地路標；常用左/右轉、路口、行人過路燈、斑馬線、台階及其他清楚分類（原地標不是燈色/通行許可）。專項+舊戶外錄路/預覽回歸28/28、雙語compact 2×實際畫面3/3，8個新路標已經合成真實錄路操作、有效GPS閘、撤銷、加密存取/重行，無次世代燈色模型。H2獨立有蓋錄路入口整合後須重新跑，正常430×932的實際畫面留H4。

**H2/H3 工程安全核對（進行中）：** 同一路相機及舊GPS軌跡、前後獨立靜止GPS樣本、兩幅新鮮視覺/方向、加密真實影像及不造GPS線、舊版資料保留均為硬閘。獨立程式審查已識別應先解決無效畫面仍顯舊指示、延遲送達GPS、出口證據/方向交接、未確認相機釋放、同行者改欄後須再確認；這些需完整修妥及負對照才可交候選。

**H2/H3 初步專項證據：** H2 正常430×932/1×及compact320×568/2×真實Flutter操作各成功（2/2）：原可用GPS段→有蓋錄路→3個同行者明確確認地標/層級/面向、健康相機替身→有蓋時收集見證但不新增GPS點→獨立兩端各2個真GPS樣本替身→保存schema11、加密重開、3 refs/6媒體、單一錄路相機租用；G1.9手動連通註記另存為同ID新不可變版本，舊v1及媒體/地標不變。原資料若無有蓋媒體仍為schema9。真北方向須在同影格候選兩側重新校準並一致，改資料需重新確認。H3正常專項15/15（舊缺口及回程8、localizer/負對照、實際加密重行）：全局候選比較含已錄其他層/朝向、兩幀新鮮停步/面向/步數、3步/秒+12批次容許僅為工程拒絕異常步數保護、不作距離估算；舊/歧義/錯朝向撤銷方向，獨立新鮮有效GPS出口樣本(非延遲前證據)兩個、時間及距離限制後再次核對下一錄路段起步，舊vision釋放後單一RouteCamera，完成出口釋放後才可恢復。無可靠地標/GPS則停止精確提示，回程需實際獨立錄製方向，原地標不反轉；相對高度沒有新感測實作，不可宣稱能辨絕對橋層。均為合成實際Flutter，不是真GPS/相機定位校準。H4 initial same-document tests verified visual entry, middle and exit, but failed final GPS handoff. Independent review found first-vote-based 2-second timing and repeated refresh could starve the stationary witness pair. Repair: two independently fresh visual frames, exact immutable 2-second window measured from second frame; real GPS sampled after both frames, same proof/lease/view/health, independent stationary pair ≥1s, prior accuracy/position/direction gates retained. No mixed witnesses or old timestamps. Focused tests 7/7 passed, including stale first vote, delayed GPS, non-refreshing proof, expiry and competing coordinates; actual screenshot flow 1/1 also passed after deliberate 2.1s expiry and reacquisition. Same-document final regression pending; no field or phone claim.

**H4 進一步實際整合發現及修正：** 同一實錄加密路線兩幅出口影格已成功核對，舊全庫歷史/media解密及再次讀所選路線，在合成工程測試證實耗時1.173224秒；首個GPS26秒通過、第二個27秒因原2秒證據窗已於26.796532秒過期被正確拒絕。修正為初次載入時在既有鎖內完整驗證所選不可變版本與全部媒體，保存已認證不可改寫記憶體byte buffers，後續只在同一鎖核對已認證目錄所選指標/修訂、版本資訊雜湊（含media index及回程批准）、實際版本envelope AAD與SHA/manifest，唔再解密其他路線及舊歷史媒體，GPS採樣及視覺證據同一即時有效gate不放寬。針對新綁定及既有H3專項10/10通過：所選版本改變、回程批准撤銷、加密version/catalog被篡改拒絕、初次媒體被篡改拒絕、另一不相關路線不影響、byte buffer不可改寫、實際相機/定位回歸。合成1.17秒係診斷例，唔係真機效能統計。臨時trace已從正式source移除，同圖最終回歸進行中。

**H4 相機與大字版面實際整合負對照：** 認證綁定後同一路正常模式GPS接續成功且舊路線相機已停；compact先恢復錄路方向，卻在物件辨識初始化中卡住舊路線租用釋放。定位相機不應等待可選物件模型初始化；修正為立即撤銷舊借用辨識generation並停止，必須確認舊RouteCamera實際停止（未確認禁止重開、AI讀圖亦拒絕），待舊serial模型工作解除才可開新direct camera，不會同時持有兩個相機。新增實際Flutter刻意延遲模型載入測試，仍能確認原租用停止、延遲工作未結束前不開新相機、解除後才恢復普通辨識；H3最新11/11及analyzer0。其後用實際manifest/明確模型不可用邊界的compact測試見真實50px vertical overflow，正常通過、compact定位成功但版面未全驗。compact UI 已按同一設計修正：只在狹小視窗用 End/Settings/Retry 等短可見字眼，保留完整雙語VoiceOver/tooltip/實際操作、至少44點操作面積，唔關掉系統大字；導航信息獨立可捲、所有固定主要控制及核對起步方向仍可操作。共用控制區及認知狀態專項17/17、更新正常/compact設定持久及實際截圖6/6，兩種畫面目視清晰。

**H4 最終同一份路線連續測試（未截圖版）6/6通過：** 四項schema/真實缺失證據負對照＋正常430×932/1×及compact320×568/2×實際Flutter操作；由原真實錄路UI合成GPS記錄→弱GPS不造點、有蓋同行者3相機地標（真正指明中途左轉、層級、面向、出口）→兩端真GPS樣本替身核對→加密v1重開、G註記保存同ID v2、舊manifest/媒體完全不變→同一v2實際重行，錯誤提前出口拒絕、入口/中途已錄左轉/出口獨立核對→相機與同一認證版本核對兩個新鮮GPS及下一段實錄方向→普通GPS恢復、原route camera與borrowed object feed停止，沒有同時兩個相機、沒有提早到達、0雲端，所有立即畫面檢查無exceptions。合成測試修復後出口證據齡正常176ms/compact160ms（原失敗診斷1226ms），並非iPhone實地性能。最終實際截圖流程正常/compact兩組2/2通過，共20 PNG；視覺地標、出口GPS等待、實錄方向恢復、原相機停止與0雲端斷言同樣通過。截圖是合成相機替身，輸入欄過場畫面僅作流程記錄非穩定版面，唔係實鏡。正常與小屏幕壓測分開。完整兩套Flutter、原生、未簽署候選及裝機仍待。

**H4 完整回歸初輪**：靜態分析0；兩套Flutter各1244通過／8既有skip／3失敗，完全同樣三項。兩項compact測試以整個可捲動SwitchListTile中心為點擊目標，Ahem壓測可能造成行中心裁切，須實際捲動至Switch、確認可觸碰及真設定值，不能skip。第三舊GPS lost acknowledgement重試同ID同內容但改名原本返回保存v1，現document全等比較過嚴；須只在首次v1重試忽略候選名稱、原資料及全部不可變GPS/影相/feature/metadata一致才回原版本，後續修訂保持全等。兩套原始失敗紀錄保留。此外獨立唯讀審查發現非出口有蓋方向播報同樣應核對當前已認證版本，沿用選定版本綁定、當前影格及取消，不接受已撤銷版本。修正及新負對照後重新完整兩套，不裝未全綠版本。

修正結果：兩項compact測例改實際捲動至Switch控制項並檢查hit-test，原設定切換/persistence/焦點/固定完成及M4同相機驗收不變，正常及compact設定和M4無截圖字型focused3/3通過，未動正式程式。戶外初次v1失回覆保留已存原名的相容性復原，只有初次v1且全部其他不可變document欄位及已驗證media相同才可取回原snapshot；異軌、異視覺ref、同sha錯bytes、異ID及後續revision名/內容衝突仍拒絕。原GPS測例不改，新增真加密schema11正反及v2嚴格重試，既有G註記等合共39/39、analyzer0。仍須全回歸。

H3 獨立審查發現中途非出口轉向之前亦應核對已認證選定版本。本次每個已核實地標提示前均驗證同一selected manifest/revision/授權及同一相機、view及兩影格鮮度；版本改變或撤銷立即停止舊方向、暫停並明示返回列表，禁止再起舊snapshot、確認原route camera停止；普通過期/遮擋仍按安全後備，非同步後已過期的影格不會悄悄跳過未發出提示的地標。新增真實合成Flutter三個已錄地標：核對入口後實際保存同ID加密v2、再呈現兩個新鮮中途左轉影格，證實舊左轉無播、暫停、停camera、不重開direct及不能恢復舊版本；H3最新12/12、analyzer0，不讀全庫或放低門檻。最終同圖重拍2/2（正常156ms/compact176ms合成證據齡），兩套完整Flutter各1251通過／8既有skip／0失敗，analyzer0，原始綠測試獨立保留。但用戶隨後要求盲人及同行者雙身份獨立實際審查，發現新增必要安全P1：有蓋錯出口/失位停步、已核對出口等候GPS等狀態舊程式只改GuideStatus文字並撤舊語音，gap狀態不變不會自動announce；獨立隔離正常實際H4操作已重現，AX顯示停低、稍後等候GPS，而RecordingSpeaker無新增語音（最後仍向前／左轉）。另active stage缺少既有fallback live-region渲染。已限範圍修必要可聽狀態：舊導航語音ticket/epoch即時撤銷，以原priority navigation say及既有screen-reader output發一次實際警告，同一錯/過期狀態持續不重複取消或洗版，新真地標及新的失效狀態才更新；出口視覺證據有效時清楚播「請企定等候精確 GPS 及下一段起步方向」，原實錄GPS恢復語音照舊。active stage只有當前已提交fallback同目前狀態相符才liveRegion讀出，不將畫面字冒充已聽語音或重複TTS。最新H3 focused13/13、analyzer0：實際RecordingSpeaker新入口cue後≥3錯誤影格只一次停低；刻意過期2.1秒後連續錯誤另一次停低、不重複，重新核對等候GPS語音真正新增，GPS恢復新播報；同ID v2撤銷中途左轉會讀路線變更與暫停，原相機真停，延遲物件模型租用回歸在內；accessibleNavigation=true/supportsAnnounce=false實際當前AX liveRegion入口/停/出口/恢復有、RecordingSpeaker空（不重複）。初輪fixture歷史字串與SemanticsHandle時機失敗有證據，修測試後保留實際行為斷言。實際硬件VoiceOver仍待。H4同圖最終語音版9/9（7schema/加密重試負對照＋正常/compact實際同圖）及實際語音截圖2/2、24張完畢：舊route/真媒體、未核實錯出口反覆只播一次真正停低、重新取得兩幅證據後新出口等候、刻意過期時新一次停低、重新出口語音count真正增加、GPS新匹配語音及原相機停止、0雲端。立即layout checks無exception。合成測試證據齡178/182ms與截圖版176/183ms，非真機效能。獨立兩身份審查隔離source tree 70703b6ff154606d4f79689cabb6f8689a97f3e9，520追蹤Git blobs核對一致，不含未提交私密設定，不寫共享repo。獨立同圖語音正常/compact2/2再確認錯出口停低、出口等候GPS主動語音；23個實際UI文件批次145既有測試通過、8既有skip、自製首頁fixture收尾SemanticsHandle修正後單獨完整1/1，首次並最終25畫面／34個真實AX semantics tap／0觸控fallback／0雲端；P4同行者實錄三層兩店正常/compact2/2，46按、14實錄參照、單次發布，使用者3次操作及20合成影格到店。未發現其餘已重現P0/P1安全阻點，普通操作字眼及流程清晰度建議另報用戶、今輪不擅改。未接觸真手機資料、真GPS/FeaturePrint/VoiceOver硬件/付費AI未驗。獨立審查後正式最新source完整雙套Flutter預設及DUAL模型+Assistant-only/Firebase=false，兩套各1252通過／8既有skip／0失敗，analyzer0，所有退出碼0。實際source同獨立審查tree逐檔一致，僅本文件後加紀錄。獨立原生iOS Simulator RunnerTests 94/94通過、0失敗/skip、XCResult Passed、shell exit0、per-test一致；R4/O4 FeaturePrint真機校準仍待，不能用合成模擬同異圖重疊探針冒充定位精度。Build62兩個獨立未簽署候選1.12.4(62)均建置/核對成功（arm64、原hk.pathguide.pathguide、min iOS15、各188檔）：Release 124,425,824 bytes、tree SHA256 b2735d78b2ef024b407d9b4655857efc4b8254971c8c81446a1260b686e57f72；Profile 134,657,504 bytes、tree SHA256 bdccfdc59ad52ef894220f523a1e62722ab7df9640d076049094a5324f14c2b5。兩候選4模型SHA與61一致，Release只dual與離線、Profile沿用已批准Firebase/AppCheckDebug/dual/Question/Reading，MENU/MENU_QUESTION/SCENE/PHOTO_ONLY關閉，無供應商key define/簽署/provision，舊版候選不改。工程正式驗收通過，裝機依用戶批准另在Mac保護原資料及獨立簽署副本後實際核對，無部署或付費AI，實地G2尚待；前輪綠及失敗結果僅歷史證據。初輪受測試fixture虛擬時計、lazy scroll、語義handle及等待條件影響，已保留失敗紀錄及修正後測試；原證據閘不降。

**H5 初步專項證據：** 普通即時辨識、戶外地圖、照熟路行、商場導航四個共用運行介面主要操作「辨識設定／Recognition settings」，可調原有導航辨識持久偏好、物件播報、語速及場景描述資訊量，辨識頁保留其原session播報/標籤選項，原有效重聽移更多操作；固定完成、VoiceOver完整名稱及返回焦點，無新增模型/服務/自動付費，原導航語音/SOS不變。106/106 unique active focused通過、8既有skip；初輪101/8/5失敗係語義釋放、compact需實際捲至選項、read-only status查詢記錄斷言過嚴，修測試後原操作斷言全通過。已擷取正常及compact各獨立10張實際辨識、戶外導航、設定modal及保留偏好畫面。完整兩套回歸尚待H4。

### G1.11 後續：同行者錄路操作等效簡化（Build61 計劃）

基準 Build60 `9b4f3d1`（保留）；Darr 已批准以下六項，不削功能、底層證據、定位門檻、手動／恢復後備、雙向、多樓層、接續及既有偏好。只改 g1-dot，候選不簽署／裝機／部署，不呼叫付費 AI。

| 階段 | 實作與驗收 |
| --- | --- |
| Q1 | 設定商場及樓層後同一明確開始操作開啟錄路相機；權限、共享租用、防重複啟動、拒絕後可重試；舊手動及草稿恢復仍由使用者確認。 |
| Q2 | 在合法已錄候梯點直接顯示記錄升降機，原組別、位置、轉層及停相機核對不變。 |
| Q3 | 出口同頁確認名稱、面向、當前實際樓層及本次新相固定樓層牌；原衝突、過期、人工核對及取消重拍閘不變。 |
| Q4 | 引導式店門方向直接選擇，全合法選項、必選及語義；舊手動不退化。 |
| Q5 | 未儲存完整拓撲在店招已覆核且安全可發布時直接明確儲存；沿原 CAS／確認結果、失敗及未確認結果核對回覆核。 |
| Q6 | 自動建議本段最新清晰候選為接近、最多兩張較早不同影像為途中參照；仍可修改／取消／手動，原鮮度、品質、方向及終點手動證據不變。 |
| N | 使用者明確更正「搜尋目的地」「商場導航」的主要顯示名稱、教學及雙語 VoiceOver；保留現有完整功能及路由。已錄商場為目前室內定位的主要目標，學校或其他少標識環境未經驗收，不擴大承諾。 |
| G | 戶外錄製完成及已錄路線預覽可選指定缺口，由同行者明確確認實際親身走過的物理連通，可撤銷；原 GPS 不補造，保留缺口、端點與定位狀態及原真補錄。加密儲存／舊資料兼容，已錄版本保留；未定位的人工連通不提供虛構實錄方向，下一段獨立重新核對才恢復。實際預覽UI、取消／撤銷、多缺口／錯ID、保存重讀、局部重行回歸。 |
| Q7 | 同 Build60 三層兩店兩升降機五段、16 欄及14 有效參照的實際UI錄製、保存、重開導航案例；報告實際操作量對照56次，兩套Flutter／原生及實拍模擬截圖，normal 430×932／1×優先。G2 真機定位、跨層、VoiceOver 等未驗收。 |

**Q1–Q6 初步工程證據**：正常繁中和compact英文連續錄製均實測46按掣（56→46，少10／17.9%），同一正常16欄、compact 8欄、14有效參照、18合成拍攝、3個相機租用、單次v1發布、兩次跨層零返回列表／存檔重開。重開同一圖普通導航各3按掣／20合成影格／1相機租用／0雲端。原P3補錄23按掣／3欄／6相，真實舊v1及11 refs／22媒體SHA保留，失敗／失ack後只v2一次。初回實際13/13、無舊導航底層變動。新增相機首次permission拒絕後明確重試、店門左／右／正前選擇必填、未處理店招（包括名稱已確認但尚未掛入圖）仍走原覆核、預留終點容量自動推薦等四個測例4/4。早期測試替身延遲造成虛擬時計timeout、覆核頁退場未完造成兩個返回掣；測試修正保留原斷言。獨立唯讀審查建議推薦數量受剩餘容量限制，已加入；任何尚未掛入拓撲嘅店招保留原覆核（不硬推直接儲存）。Q7整合待最終全回歸及G。

**N 命名修正**：「搜尋目的地」「商場導航」及英文 Search for a destination／Mall navigation；小屏英文短顯示 Search／Mall，完整語義不縮。教學、提示、搜尋頁及商場頁同步；原導航 callback、首頁和同行者模式不變。合併名稱與G初回127通過8既有skip，最終雙語正常／compact入口及搜尋頁擷取13/13。

**G 戶外手動連通註記**：錄路完成圖與已錄路線預覽均可逐個缺口選「手動接駁缺口 N」，明確確認原行走方向親身走過兩端之間；可取消、撤銷，紫色端點及語義標為物理連通但無GPS路段。可用原已錄段及獨立真補錄保留，未造坐標、直線、距離、路標、轉向或回程核對；原缺口、定位與通行門檻不變。實錄重行只為真正相鄰的正向註記播報歷史連通，未確認當前位置／實錄方向暫停，下一段仍按原定位重新核實。舊序列無欄位保持可讀，欄位不可套錯ID／已真補錄段／重複；新錄路首次保存直接帶註記，已錄預覽編輯另存有註記獨立加密副本，原版/回程批准不覆蓋，原資料完整校驗、新副本ID及CAS防重。實際合成GPS錄製三段兩缺口、路標、完成預覽取消再確認→首次落盤→舊路線列表長按預覽撤銷→另存一版副本，核對原manifest、原GPS/路標、註記不變，副本只改註記；紫色端點native map channel及VoiceOver、沒有虛構行進方向。新5/5及原缺口/預覽22/22，合27/27，原12m/15m短內部端點安全銜接及重行下一段核對通過。完整原生/雙套回歸待Q7。

**Q7 最終Flutter整合**：最新source完全正常及compact（英文2×）實際完整2/2；每組15錄路+3導航真實widget截圖（36張，正常1×與小屏壓測分開）。新英文手動接駁確認／取消／撤銷、固定另存及完整語義1/1（早期新測例 SemanticsHandle 在 teardown 太遲釋放，改為 finally 後全部原斷言通過，不動程式）。最終兩套完整 Flutter 預設及 dual+assistant-only/Firebase=false 各1217通過／8既有預設skip／0失敗，靜態分析0，退出碼均0。原本所有獨立定位、共享相機及AI開關、不確定時暫停等機制不降低；後續道路紅綠燈專類／新有蓋路GPS融合僅新提案，尚未寫入本輪。原生 iOS Simulator RunnerTests 獨立完整94/94通過、0 failed/skip、XCResult Passed、shell exit0。原四模型及共用相機測試保持。兩個獨立未簽署工程候選 1.12.4(61) 均建置及驗證通過：Release 124,292,872 bytes、Profile 134,458,504 bytes，各188檔案、arm64/iOS15、原Bundle、四模型SHA同Build60；Release離線dual，Profile原Firebase／AppCheckDebug／dual／Question／Reading，四個舊功能關閉；無provider key定義或簽署/provision。保留原候選及手機58，未簽署、安裝、部署或付費AI。

### G1.11 後續：同行者引導式完整錄路（Build60）

2026-12-26，Darr 確認「可以就咁樣做」及「直接做到build60再俾我睇」。獨立基準 Build59 `adc5556c4b9daa508d90ce380e55d619984b3a45`；其 N0–N5 名稱整理及兩候選保留，原生未全綠 (92/93 ×3，獨立1/1)。原 Build58 實裝不改。以同一錄製工作階段完成商場多層多目標，而非每層正式存檔再開；原手動流程、合法有向路網、共享相機、語音及所有定位證據保留。禁止新部署、付費AI、簽署/裝機、真資料刪除或其他分支。

| 階段 | 實作及驗收 |
| --- | --- |
| P0 | 單一 guided session id、工作層及 baseVersion/revision；獨立有界裝置加密日誌、安全原子更新/復原/衝突，不發布成正式圖。容量不得破壞原128/64圖限制、64MiB路線/256MiB庫/八版本；恢復不沿用舊相機、方向或未核實位置。 |
| P1 | 逐步引導起點→正常行/自動候選→關鍵點真人分類、確認方向及獨立端點。自動候選只建議，保留原清晰度/新鮮/重複/順序門檻及手動後備；不自動生成轉向。 |
| P2 | 同一草稿兩次轉層：實際候梯→暫存→停止原相機租用→真實新層牌/出口相/面向→同組升降機確認配對→續錄；不返回列表/正式存檔/猜樓層或舊幀。取消/錯樓/中斷/未配對不能假連線。 |
| P3 | 同一圖多店、分叉、到實際已錄位置再次核實方向補分支；整圖拓撲一次覆核，明確只發布一次，保護舊版本、部分缺口及未配對不能導航，容量/未知結果/衝突可恢復。 |
| P4 | 同情境3層2組升降機5段2店（Build59基準77按掣16輸入14拍攝3次正式存檔），真實UI合成連續錄製→重開同一加密圖導航；量度實際操作及2次跨層無列表/存檔重開；中斷恢復、容量/衝突、雙語/compact、Flutter兩套/原生全回歸及實際截圖。Build60獨立未簽署候選，只g1-dot。R4/O4、實際相機/物理定位/VoiceOver/GPS/跨層仍需G2監督真機驗收。 |

**P0 Dart 工程核對**：新增獨立 `mall_drafts_v1` 原生受保護scope、裝置本機AES-GCM金鑰及有界加密journal（每圖一草稿、最多8、每草稿64MiB；與正式圖共用256MiB計數、保留原正式歷史版本限制）。使用獨立加密索引/原子commit/精確journal revision+內容digest；重試、截斷及未知確認不盲目重寫；正式圖不因暫存更新。工作圖、已確認參照、待覆核店招及實際未配對候梯留草稿，未完成路段只有hint，恢復不保留incoming、方向、舊幀或camera lease。原rename只改displayName不改revision，首次2/3發現後在guided base核對加入名稱；更新3/3。四個session及八個journal＋十個舊錄路回歸最後22/22，合成真JPEG及隔離加密庫。scoped analyzer0；新獨立原生scope、backup exclusion、原catalog不變及既有路徑穿越/符號連結/不可覆蓋3/3專項通過。P0完成工程核對，P1開始；完整原生及G2仍待後續。

**P1 實際引導流程**：管理頁主要「開始智能錄路」，舊手動入口及既有圖補錄保留。已確認起點及方向後，用同一相機開始原有有界候選收集，真人選相/獨立終點及手動後備保留；草稿續錄不沿用舊位置，相機中斷及保存失敗阻止額外變更，明確重試/保留或放棄。實際新圖→選兩候選/途中參照→真人終點→日誌→離開重開→重新確認位置→手動第二段，以及原子commit前故障→原進度/停止相機→重試，2/2、4張實際Flutter合成畫面、0雲端。另發現尚未完成通道嘅途中店招不能在journal恢復後假錨定原起點，guided暫存/中斷或取消明確排除未定位該段店招，已錄完整通道及手動流程保持；P0新增安全回歸。最終P1及P0五項、舊30項錄路同跑37/37、scoped analyzer0。跨樓層尚待P2。

**P2 同一工作階段跨層**：實際候梯pending先加密checkpoint、確認相機停止、同行者實到另一樓層（同義樓層拒絕），明確新樓層後同一相機新租用、獨立實際出口相、名稱/面向/固定牌文字；OCR吻合或親眼核對新相內標牌，矛盾樓層拒絕。中斷、stop未確認或舊capture不配對；取消保留未配對候梯，guided禁止任意舊起點直接pair，只從實到原候梯點面向再走同一流程，原手動不變。每層容量及店招按node原樓層。模型兩次lift、重開中間草稿、單一v1與舊回歸17/17；同義樓層及existing locator/cross-floor27/27。實際P1+P2 UI 5/5，其中P2三項包括錯樓/無核實拒絕、新出口、中斷重開、取消及候梯限定續錄，0雲端、無正式發布；初回3/4為fixture非法lifecycle切換，修正合法狀態序列而保留所有安全斷言；scoped analyzer0。P2工程完成，P3開始。

**P3 多店／一次覆核及保全**：guided同一圖在店門後固定「由目前位置繼續」及「到達已錄位置後繼續」；已錄位置選擇即同行者實際面向確認，有明確取消及generation/樓層/incoming/direction核對，非自動定位。固定候選數、實際當前樓層/相機/下一步狀態；長樓層視覺最多兩行且完整語義。店招覆核原拍攝樓層，已選錯樓可確認停止後改實到樓層，新未發布圖只移除未曾有節點的臨時空樓層，舊圖不刪。唯一無矛盾OCR樓層牌預填仍明確核對，衝突草稿可精確確認只捨棄journal；兩種320×568/2×中英文長樓層固定控制及更正錯樓/預填3/3，model2/2。實際已有v1圖補錄新店/未配對候梯→完整拓撲→首次prewrite故障→明確查核原v1→第二次真實點按Save已啟用後lost acknowledgement：前commit hook2、完成hook1，正式只v2/r2，11/11舊參照、22/22媒體SHA不變，journal清空，原同層及另一層獨立路仍用且無虛構跨層；27按掣3輸入6合成拍攝。獨立真加密core重試1/1，衝突草稿取消及明確放棄1/1，實際UI重試初回FakeAsync懸住active callback（保留診斷），改real execution zone的真實啟用按掣與IO等待後43秒實際通過，未改發布邏輯或放寬安全。最終P0–P3與既有錄路回歸54/54、另上述實際extension及conflict兩個獨立通過。P3完成，P4整合開始。

**P4 同情境實際Flutter端到端**：兩個獨立真實操作合成案例正常中文430×932及英文320×568/2×，同Build59三樓兩店五段兩lift一張此前參照。兩者實際56按掣（原77，少21／27.3%）、中途零返回列表或正式保存重開、單次完整未儲存拓撲覆核→實際發布v1（原3個正式版本）；14有效參照及實錄方向全部保留，18次合成捕獲包括4個未選自動候選，不寫盤，3次相機租用（跨層安全停止、明確新地點重開），每語言11錄路截圖、0雲端。正常中文沿原刻意輸入策略仍16次；compact English核實現有OCR預填6名稱及新增唯一樓層牌預填2文字後只手動8次，不將原已有名稱預填歸功於本輪。正式存後新讀取同一加密圖v1及所有reference，普通視障從該圖收藏目標→開始→完成，各3 taps、20 synthetic frame/20 compare/1相機/3截圖、0雲端，兩次跨層錯樓hold→各2幀新鮮正確停步核對；移動/歧義起點不發布方向，未錄回程未虛構。舊導航14/26含其他replan步驟，不可直接聲稱導航減少按掣比例。2/2完整連續通過（正常37s、compact36s，合成fixture非真機或實地效能），28實際Flutter PNG。初輪完整offline default/dual各1205通過／8預設skip／1相同compact testcase（極端無截圖字型下長已錄位置選項在scroll viewport中心被clip）；改測試核對同一實際啟用控件可見hit-point後揭露真正候梯modal168px及固定dock112px溢出。只guided短顯示保留完整語義、scrollable候梯/恢復彈窗、bounded dock（主要狀態/操作優先、次要可捲），不改定位、證據、路網、舊手動或正常主要動作。無截圖字型2× EN完整1/1、修後實際正常及compact 2/2重測67秒，仍56/16與56/8、14參照v1、同圖導航3/20/1，刷新28PNG。rare guided2×取消、保留、實際候梯重新核對與放棄草稿1/1，30次點按、無正式發布；P1/P2/compact及舊錄路38/38。完整最終Flutter預設及dual+assistant-only/Firebase=false各1207通過／8既有預設skip／0失敗，全analyzer0及三項退出碼0；包含P4無額外截圖字體正常及compact各自實際同圖完整錄製與導航，上述P3實際失ack重試v2一次。iOS RunnerTests獨立完整94/94、0失敗/skip，實際xcresult Passed及xcodebuild TEST SUCCEEDED；Build59三輪舊dual timing失敗同一未修改測例今輪1.439s通過，新draft native scope0.011s及共用dual0.762s通過。外部驗收包裝script於測試已完成後因zsh保留變數status未能記exit，已由實際xcresult和原始結果核對，未再跑／改任何模型及門檻。R4/O4模擬器同異圖仍不能證明實際位置分辨與iPhone時序，G2保留。兩未簽署候選均實際建置及校驗：1.12.4(60)、原hk.pathguide.pathguide/arm64/iOS15、Release 124,259,688 bytes／私人Profile 134,425,316 bytes，各188files，四模型SHA同Build59，沒有Runner簽署及embedded provisioning，也沒有供應商credential define。Release dual與離線；Profile沿用既有Firebase/AppCheckDebug/dual/Question/Reading true，Menu/MenuQuestion/Scene/Photo trial false，未調用live AI。獨立保留Build59/58及手機原版，未安裝、部署或刪真資料。工程完成交主控獨立審查，G2需實地受監督驗證。

### G1.11 前置 UI hotfix（Build56）

2026-12-25：Darr 實裝 Build55 戶外重行錄影見共用 UI 捲動遮擋；全頁唯讀審查後明確要求先處理 UI。M1–M4 暫停，M0 保留；下一輪智能錄路整合候選改用 Build57 或下一未使用號碼。只 g1-dot，保存 Build55 手機及候選，唔改安全門檻、導航引擎、相機租用、服務旗標、原資料、私密設定；不部署、簽署、裝機或付費 AI。

| 次序 | 工程與驗收 | 狀態 |
| --- | --- | --- |
| U1 | 共用四模式運行佈局固定結束、求助、暫停、重聽、更多、問一下、場景描述；feedback 不強制捲動；預覽自適應、長內容獨立可讀；430×932、320×568、2×、中英、feedback on/off，核心按鈕直接可按不遮擋。 | 工程完成，最終 21/21 focused 通過、靜態分析0；共用固定 dock、獨立長資訊、原 VoiceOver 次序、中英及正常/2×、feedback on/off 獨立測試。 |
| U2 | 共用真實相機狀態及合適重試，區分準備、關閉、暫停、權限、錯誤、恢復、可用；沿用原 owner/lease 及 fresh frame，不新增相機或假裝準備好；離線 mock 回歸。 | 工程完成：focused 7/7（四個實際頁面/緊湊重試），scoped analyzer0；六 affected test files 93通過／8預設跳過／0失敗。 |
| U3 | 問一下與場景同意彈窗大字/鍵盤/取消/焦點恢復，AI智能助手等待、停止朗讀、取消及輸入掣固定可達；不啟用 scene，不改帳戶/配額/AI。 | 工程完成：最終82通過／8預設跳過／0失敗，analyzer0；Chat12/12、Ask2/2；實際 compact keyboard、取消晚回覆、場景狀態。 |
| U4 | 戶外搜尋、室內選起點、返程及熟路詳情已選有效路線後顯示固定開始區；保留原核對、方向及同意，未具備條件不啟動。 | 工程完成：16/16 實際四頁 430×932/320×568 2× 中英，固定可按、單一動作、無自動開始；另51/51既有九檔回歸，scoped analyzer0。 |
| U5 | 同行者室內外錄路固定當前關鍵操作及暫停/完成/覆核儲存；地圖及相片區適配，其他細節可捲；原錄路資料不變。 | 工程完成：32/32真實錄路頁fixture，scoped analyzer0；正常65%預覽保留，320×568 2×中英 dock/部分路線保存及警告。 |
| U6 | 首頁、導航中心、設定及 VoiceOver：保留三入口及熟路優先；常用入口不被列表推走，必要彈窗關閉清晰，原數據/行為不變。 | 工程完成：最終18/18（8新增+10既有），正常PDF保留、compact真實3+2收藏，固定搜尋/室內、三首頁直接可按、語速關閉及中英文語義。 |
| U7 | 靜態分析、focused tests、Flutter 預設及 dual+assistant-only Firebase=false 全回歸、iOS simulator、實際合成 Flutter 畫面、中英/正常/小屏/大字/長文/feedback/keyboard/相機恢復驗收，未簽署 Build56 保留原模型設定及比較證據；G2 真機及主控驗收待安排。 | 工程完成：全 analyzer0；最終預設及 dual+assistant-only Firebase=false 各1095通過／8預設跳過／0失敗，最終實渲137通過／8跳過／0失敗、70張合成 Flutter 畫面，iOS simulator90/90；Build56雙候選已驗證。 |

**Build56 UI hotfix 最終驗收（2026-12-25）**：初回全套唯一失敗為新增英文語速測例未先掛載 lazy list 元件；只改測試以有界捲動載入，保留語義、選擇、關閉及持久化核對，最終專項8/8與兩套全套重跑均通過。iOS RunnerTests 90/90；FeaturePrint 同/異圖在 simulator 的原 R4 問題仍然重現，唔等於實地定位可靠。未簽署 Release 123,918,730 bytes（75.8秒）及原私人 Profile 134,035,586 bytes（57.9秒），各188檔，1.12.4(56)、原 hk.pathguide.pathguide、arm64/iOS15.0 target，Runner 未簽署及無 provisioning；四個 tflite 檔案各與 Build55 SHA-256 完全相同。Profile FIREBASE、APP_CHECK_DEBUG、DUAL、QUESTION、READING true；舊 MENU、MENU_QUESTION、SCENE、PHOTO_ONLY false，不含 DeepSeek client key，原私人配置留本機。未簽署／裝機／部署／代發付費 AI 請求／刪除資料。手機最後核實仍 Build55；Build55及更舊候選保留。G1.11 M1–M4 暫停，需獨立重新安排；G2 真機 VoiceOver、相機、實際導航及 AI 仍未驗收。測試畫面屬合成 fixture，黑色預覽及模擬鍵盤區域不代表實際真機結果。

### G1.11 前置：日常操作流程簡化（Build57，2026-12-26）

基準 `4c6f28d14737fabfa2ea606933247a5e5b50bdce`。Build56 已原地裝機並完成兩套離線連續流程；獨立 iPhone 15 Pro Max simulator 原生 App 已操作相機拒絕／重試、真本機 OCR、合成 GPS 走路錄製與有缺口保存、重行重定位與部分路段結束、設定持久化；Flutter 單一 App 連續 20 處 checkpoint 通過。證據不代表真實走路／相機辨識／跨樓層／VoiceOver／DeepSeek 驗收。M1–M4 繼續暫停；只做現有底層足夠的日常操作簡化，不增加首頁入口或重做已完成功能。

| 次序 | 實作及驗收條件 | 狀態 |
| --- | --- | --- |
| S1 | 現有收藏／最近熟路優先放導航中心可達的快捷區；真正已錄、可用、明確選擇的行程才開啟核對；共享原有單向／回程／草稿／預覽／管理／重複點按保護，唔重建資料或入口。 | 專項完成：保留最多3收藏，加最多2最近完成、去重，普通單向由中心一按核對，雙向仍選方向。S1–S3 新實際入口6/6（430×932及320×568 2×），舊目的地8/8及商場7/7。 |
| S2 | 核對已存在戶外文字／語音搜尋、收藏／最近地點、室內已錄店及 linked journey；減少重複選擇，不移除同名、入口、樓層、路網有效性及方向核對。不得虛構未錄路線或擅自開始。 | 專項完成：共用既有複合本機搜尋；已錄與地圖結果分組、無入口不開啟，已選預覽只留修改及開始，修改保留原查詢文字、需主動再搜尋，不保留過期結果或自動算路；focused 舊目的地8/8。 |
| S3 | 現有室內起點只有一個合法可達者，可預選；仍須使用者開始及實際相機／樓層／面向核對，多起點不能自動猜。任意位置及多次跨層由 M1–M4 另做。 | 專項完成：修正非日常規劃入口曾猜第一個起點，所有入口共用唯一合法步行起點／明確多選，店門另核對；未改資料和定位判斷，商場7/7及既有接續回歸。 |
| S4 | AI智能助手以現有文字／語音、可選相片、原本 AI-first、同圖多輪、朗讀與取消、本機 OCR 為本；核對是否有多餘操作，保持原有會話及 R5 證據，無自動付費請求。 | 專項完成：同一固定相機掣在有相時為重拍，移除相片卡重複重拍；AI-first、文字、語音、相簿、同相追問、離線OCR、取消舊相保留與讀出／停止全部保留。Chat/controller 18/18。 |
| S5 | 即時辨識首次相機權限拒絕直接顯示準確原因及設定入口，返回後可安全復核權限與恢復原有任務；其他定位／失網／暫停恢復沿用原驗證。不可自動啟用未授權相機、過期影格或 AI。 | 專項完成：typed denied及前台唯讀授權查詢、直接開啟設定、已明確開始且返回已授權才恢復一次；未授權不重啟，其他錯誤不冒認權限，fresh frame及原導航復位保留。首版 Flutter7/7、原生3/3但實際 iPhone15PM simulator 首次拒絕仍重現泛錯：授權彈窗前 runtime interruption 提前取消 lease，隨後拒絕 callback 過期。修原生 pending permission generation 與 Dart 成功初始化才訂閱影格、前台唯讀復核；修後 Flutter9/9；實際重設隔離 iOS27 simulator 相機權限再由首頁操作並拒絕，彈窗期間保持準備中，首次拒絕立即明確顯示無權限及開啟設定／重試。按設定確實開啟 iOS 系統設定（模擬器落主頁，未驗真機相機子頁），未改授權直接返回保持同一權限狀態，不自啟、不開 Ask/Scene；實際截圖保存，真機相機與 VoiceOver 未驗。完整 native 隔離重跑91/91。 |
| S6 | 同行者錄製維持集中開始→記錄→完成→覆核→保存；安全證據、合法分叉／跨層／缺口及方向保留，不開發半自動選相或智能錄路 M1–M4。 | 專項完成：戶外覆核必填名稱先顯示，空名Save回欄不寫盤；室內未覆核店招前置、剩餘數與保存固定，原證據及review不減。實際錄路/保存/重開/規劃截圖測試4/4、scoped analyzer0。 |
| S7 | 設定語音、辨識及現有偏好持久化，不於新導航隨意重設。完整連續流程、430×932正常及320×568 2×字畫面、語義、Flutter雙套、native回歸、未簽署 Build57。 | 偏好專項8/8，實際切入口及重讀設定保留0.8x／兩辨識開關關閉，未改儲存格式；連續21 checkpoint 1 pass、0雲端調用。完整 analyzer0；最終 Flutter 預設及 dual+assistant-only Firebase=false 各1110通過、8個既有預設跳過、0失敗；連續21步在相機競態修復後再完整通過（0雲端調用）；iOS RunnerTests 91/91零失敗。兩個未簽署候選已建置核對。 |

保留 Build56、現有資料及私人 AI 設定，不安裝、部署、付費 AI 或其他分支。

**驗收過程保留**：首回全 Flutter 因已移除的舊預覽搜尋欄測例及新增 compact 語音捲動 fixture 異常未過，先以實際「修改目的地」入口保留舊安全斷言、再由真正 ListView 反向捲至按鈕可按，focused 兩遍6/6；未降低產品驗收。模擬器實際初次拒絕競態修復後重跑最終兩套1110/8/0，真實連續流程21處，沒有發出雲端 AI 請求。原生同時跑 Flutter 曾使舊雙模型共用feed等待10秒逾時（90/91）；停止其他測試後同源全套隔離91/91、該測例3.834秒，未放寬影格有效期或更改該測例。R4 FeaturePrint 模擬器同／異圖重疊問題仍保留；G2須真機校準。

**Build57 最終候選（2026-12-26）**：1.12.4(57)、原 hk.pathguide.pathguide、arm64／最低 iOS15.0，未簽署 Release 123,944,748 bytes（96.3秒）及未簽署私人 Profile 134,061,768 bytes（81.9秒），各188規則檔，Runner未簽署且無 provisioning；4個 tflite 與各 Build56 SHA-256完全相同。Release dual true、Firebase及AI false；沿用原批准私人 Profile 的 Firebase、APP_CHECK_DEBUG、dual、QUESTION、READING true；MENU、MENU_QUESTION、SCENE、PHOTO_ONLY false，無 DeepSeek client key define。原3個本機私人設定與舊副本逐 byte 相同，不提交；Build56 原候選及實體手機1.12.4(56)保留。此輪未簽署／裝機／部署／代發AI請求／刪真實資料。G1.11 M1–4 暫停；真機實地導航、R4/O4、實際相機、VoiceOver及DeepSeek仍須獨立集中驗收。

<a id="g18"></a>
## G1.8　主控驗收修正與效能改善

基準：G1.7 `ef3c6f4` / Build 45。[主控獨立驗收](https://chatgpt.com/c/6b262e8b-933c-83ea-b812-96bc9ce51b72?messageId=bea025b6-e5a9-5fa3-869b-29f40184ee9d) 有條件接受，使用者真機提出輕微轉鏡頭也觸發晃動暫停。僅在遠端既有 `g1-dot` 工作，保留既有 UI、相機、路網、舊資料及 Build 45。只在整合完成後交一個新候選給主控獨立覆核，未另獲批准不安裝、部署、發付費 AI 請求或刪除資料。

開發次序：R1–R5（R3 包含正常視角變化與真正晃動的分離）→ R6–R10 → O1–O5 → 整合與主控驗收。H/Feature Print 不放寬原門檻；實驗受阻照實記錄並保留人工覆核。雲端 Linux 可執行 Flutter；iOS 原生／真機須另外驗收。

| 項目 | 驗收目標 | 進度 |
|---|---|---|
| R1 路線確認 | 單候選、GPS 失敗重試、背景返回不得靜默換路 | 已修正；三個反例與單候選回歸 4/4；獨立 UI fixture 總計 54/54 通過（R1–R5）。 |
| R2 地圖連結 | 多站取末站；歧義拒絕 | 已修正，2/2 專項與獨立 UI fixture 通過。 |
| R3 相機及地標 | 視角失效不等於晃動暫停；舊影格延遲不得指路 | 已改 native `viewChanged`、Flutter gate 及地標後驗 viewEpoch/health；25/25 Dart 回歸（300/800/1500ms 受控平台替身）；Swift/iPhone 未驗。 |
| R4 Feature Print | 重複性／預熱／revision／相容性 | 已加 30 次固定 JPEG cold/warm、支援 revision、異圖、舊 envelope 拒絕實驗；Linux 無 Apple Vision，未執行；保留門檻 8 及人工覆核。 |
| R5 室內問答 | Ready 即時反映、過期撤回 | 已改實際兩個入口 ListenableBuilder，獨立 UI fixture 54/54 含延遲 Ready／有效幀／視角改變／fallback／過期。 |
| R6 熱降頻 | 持續極熱回退仍限頻 | 已改僅首次 critical 降級可跳過限頻；新增固定時鐘 100/300ms 跳過，Swift 未執行。 |
| R7 證據時間 | 同一時間定義、只扣一次 | 已改 native oldest capture offset、Dart 缺失拒絕/單扣，例子 2400ms，另拒絕缺失 pilot 捕捉時間；Dart 12/12，native 待驗。 |
| R8 F8 方位 | 正式 App 方位及播報重算 | 1/1 真實 Dart replay，全部 7×3 sample，n 17框 4不一致（4達預設閾值），mixed10 13框 5不一致（4達閾值）；無準確率或真機聲稱。 |
| R9 英文精簡導航 | 不混入中文 | 精簡模板＋O3 直接格式化已改，專項 2/2 含 500 組雙語比較。 |
| R10 診斷 | 一鍵記錄及即時相機狀態 | 已改四個模式 opt-in 直接按鈕、去重相機狀態；真 Flutter fixture 直接按鈕與狀態測試通過，關閉保持原介面。 |
| O1 模型副本 | 先驗現存副本，不減安全核對 | 已改 cache-first 完整 SHA/size，損壞再讀正式 bundle、保留原子安裝，另拒絕 symlink，最終 5/5、兩檔 analyze 無問題；exact mixed10+hk9 warm cache Desktop 5輪中位1030.648→429.258ms（約58%局部）。 |
| O2 診斷統計 | 抽樣、保留非法輸出拒絕 | 已改首幀/每100成功幀/降級採樣，decoder 安全核對不變；新增 10,000 幀應101次採樣測試，Swift 未驗。 |
| O3 動態文字 | 直接格式化，語言一致 | 已改下一步／精度／轉向／預估直接雙語格式，500組雙語回歸 2/2（含 R9），Linux 桌面1000句×20輪中位37.199→0.402ms（約92.5倍局部，不代表整個 App）。 |
| O4 參考特徵 | 一次準備、路網改變失效 | 已加孤立原生 prepare/距離一致性及取消／非法資料驗證實驗。R4 依賴未過，未啟用正式快取或宣稱收益。 |
| O5 整合效能 | 不增加錯誤、記憶體或導航延遲 | Linux final fixture 靜態分析零問題，完整 default 945通過/8預設跳過/2缺資產失敗（兩個 pilot_model_contract 需要原始精確大模型）；另 O1 最後 symlink 專項5/5及兩檔 analyze 0。修 default setup 後 focused UI 76/8/0；dual+四AI/Firebase=false 純離線 targeted 22/22。原生、精確雙模型及真機效能未驗，不交付假候選。 |

雲端基準復原：GitHub recursive tree 的 362 個 App／文件小檔逐個 Git blob SHA 核對；mixed10/hk9 精確資產復原。兩個大型 sanitised pilot asset 尚未取得 exact blob，不能使用近似模型冒充；Flutter 3.47.5/Dart 3.13.4 官方 Linux、固定 lockfile 已安裝。R1/R2 第一輪 49 通過、3 失敗，其中 1 為原本單候選測試預期舊查詢模式，已改契約重跑通過；2 為 `--no-test-assets` 下 Material shader 缺失（UI 尚不能宣告通過）。純反例／針對性回歸第二輪 6/6 通過。未作 iOS 建置、手機安裝、付費請求或部署。遠端 GitHub 寫入工具要求批准／結果不確定，已核對遠端 HEAD 仍為 ef3c6f4；只交付可套用且逐檔 verified 的私人 patch，不聲稱已提交或推送。 另有兩張 Linux Flutter 430×932 fixture 真實截圖（Noto CJK，模擬 camera/route/recognition，非 iOS 模擬器或真機），診斷一鍵與 Ask Ready，截圖測試 1/1。


### G1.8　Mac 補驗（2026-12-25）

使用者確認允許 Mac 原生補驗及既有 g1-dot 推送。原雲端 40 路徑補丁由私人交付 ZIP 復原，套用前 exact base、每檔 Git blob 和補丁 SHA 核對，套用後 40 個 Git blob 一致；三個既存私人本機工作檔不變，絕不提交。正式四個模型保留，兩個原先缺失的精確 pilot 資產在原 checkout 核對：YOLO26s 38,210,415 bytes SHA-256 `54b0d0e2bcf2acff2bff1909ff47f3abd88042cfe796f677d87a7ee790fece04`；YOLO26n 9,957,943 bytes SHA-256 `de28c62bcf07c70553e4252f236343d83ed8298bb63d5289e428247a6b74e7d1`。

| 項目 | Mac 工程補驗結果 |
| --- | --- |
| R1/R2 | 保留雲端反例與正式導航流程回歸，原本路線核對、歧義拒絕規則不變。 |
| R3 | 原生 testViewChangeIsNotCameraShake、相機品質安全分類及真實共享租用影格測試均通過；普通視角更新使舊證據失效，不等於真正晃動。真機手持轉角及胸前步行尚未驗。 |
| R4 | 已實際執行 iOS Simulator 固定兩張合成 JPEG、每 revision 30 次。首次量測 revision1 同圖 cold/warm 19.737976–23.578945、warm/warm 16.119465–17.58163、異圖 16.754663，原門檻 8 明確不過。revision2 同圖 cold/warm 0.0017806、warm/warm 0，異圖同樣 0，不能區分圖像；不切換 revision，舊 envelope 只接受原 revision，保留原門檻及人工覆核。Simulator 使用 CPU 路徑，此非真機實際失效率。 |
| R5 | 原生共享雙模型 feed、Flutter 問答狀態專項；真機室內 Ask 與 VoiceOver 留 G2。 |
| R6 | 原生 testCriticalFallbackOnlyBypassesCoolingOnFirstTransition 通過，持續極熱狀態不得反覆跳過限頻。 |
| R7 | Dart 證據時間 12/12、原生雙模型新鮮組合／舊證據失效通過；舊 widget fixtures 補正有效 observation timestamp，無降低 production fail-closed 規格。 |
| R8/R9/R10 | 保留正式 frameObjects/Announcer 離線 replay、英文及診斷入口回歸，非真機準確率。 |
| O1/O3 | fixture 靜態、模型 cache SHA/size/symlink、雙語直接格式化保留；僅局部桌面成本比較，不推算 iPhone。 |
| O2 | 原生 10,000 次成功推理抽樣 101 次之規則測試通過，保留每幀安全檢查。 |
| O4 | 原生一次準備參考特徵的實驗與既有距離完全一致，非法及取消均拒絕；R4 仍失敗，故不啟用正式快取或宣稱整合效益。 |
| O5 | 初輪原生與 Flutter 同跑 85/86：共享實際雙模型 feed 10 秒逾時；隔離重跑整套 iOS Simulator 86/86（該案例 3.414 秒）。初輪完整 default 948/8/0，完整 dual+四 AI 替身出現缺 observation timestamp 的舊 UI fixtures；補正共用測試資料後 iOS demo 完整雙模型 UI 54/8/0，最後兩個完整組態與候選建置另記。 |

所有模型及服務權限沿用；Firebase 相關測試離線替身，未發任何付費要求、未部署、未安裝或刪除任何手機資料。Build 45 保留。


**最終工程補驗及候選**　Mac 最終靜態分析 0 問題，完整預設 Flutter 948 通過／8 場景預設跳過／0 失敗，完整付費開關替身（雙模型＋四 AI，FIREBASE_ENABLED=false）948／8／0。Flutter 實際離線 fixture 截圖 61／8／0，13 張畫面（含一鍵回饋、室內 Ask Ready、雙模型辨識與回退，非真機相機）；iOS Simulator 86／86，包含 R3、R4、R6、R7、O2、O4 原生補驗。R4 的 XCTest 量測本身成功不代表可靠性門檻通過；沿用 8.0、候選差距至少 2.0，O4 不啟用。原有 G2 實走、Apple Vision 實機、熱／效能及 VoiceOver 待驗。

1.12.4（46）未簽署 Release arm64 編譯成功（123.8 MB），無私人 App Check debug token。唯一私人 FYP Profile 候選未簽署，原 Bundle ID `hk.pathguide.pathguide`、arm64、188 檔、133,443,846 bytes；保留已批准的 dual trial、Firebase 及問答／餐牌／餐牌追問／閱讀四旗標，場景／純相片／detail/full 關閉、OCR 優先；原私人 debug 設定留本機、不提交、不上載整個 App。Runner SHA256 `a0a45057536015dff18c69ff2c8b6df659d749d8f8466d4b99323e0a229f9654`、App.framework SHA256 `0525beae2e6002487d6c61d6c973ce0d5c908f01d6c378272f2946930e2e8a2f`；四個 bundle 模型 SHA 核對與原資產一致。原 Build45 保留、手機未更新、未部署或付費 AI。候選交主控覆核後另由使用者確認裝機及 G2。

## G1.7　Dot 裝機前整合計劃

**狀態　可執行工程完成，待獨立覆核及 G2。** 目標約一週完成一輪整合，交一個 iPhone 15 Pro Max 候選版做 [G2](#g2-field)。以胸前固定、頂部向上直放、繁中及英文介面、粵語及英文播報為準。同行者負責錄路，日常使用者選店一次，正常接續零按鍵。

**接手第一步**　只在 `actiondarr/pathguide-v2` 的 `g1-dot` 工作。核對遠端提交、本機未提交改動、現有 AI 工作和建置設定，保留進行中成果。讀 [產品流程](PRODUCT.md) 和 [架構](ARCHITECTURE.md)，對照實作與測試，已有功能補驗即可。不要重跑開發階段 0、另建分支或計劃、改舊庫、強推、合併或覆蓋資料。沿用現有共用相機、語音、路網和 UI。

| 時段估算 | 工作順序 | 交付判斷 |
| --- | --- | --- |
| 第 1–2 日 | G 診斷 → A 相機，同步核對 E 的服務狀態 | 可重現故障、匯出紀錄，主動暫停不會自行恢復 |
| 第 3–4 日 | B 熟路 → D 播報 → C 搜尋與預覽 | 從搜尋、行走、補路標到重開重行，保留原有快捷流程 |
| 第 5–6 日 | E 本機降級、F／H 實驗、I 異常回歸 | 已知故障有重現及修正證據，實驗與正式流程隔離 |
| 第 7 日 | J 獨立覆核及建置 | 按實際通過範圍交一版，清楚標示缺項 |

<details open>
<summary><b>裝機前必驗</b>　每項有提交及測試證據才勾選</summary>

- [x] **G　記錄問題**　沿用回饋入口，行程中可一鍵標記事件，語音補充可略過。保存版本、相對時間、導航階段、匿名路段、定位精度及相機狀態。預設本機、可刪除、主動匯出前可覆核。精確軌跡、原始影像及錄音不預設收集或上傳。驗拒咪權限、無網絡、取消及去識別匯出。
- [x] **A　相機偏離及恢復**　模擬短暫晃動、持續偏離、遮鏡、低光及恢復。只在系統暫停原因解除且有新畫面後恢復辨識。手動暫停、求助或權限中斷遵守既有恢復流程。GPS 可用時保留戶外指引，室內先重驗位置和面向，舊影格不可指路。
- [x] **B　熟路及私人路標**　經同意才暫存實際軌跡。可選文字或錄音路標、撤銷、覆核後另存。普通完成不增加必答對話框。略過即清除未保存暫存，斷軌只存草稿。重開後從搜尋快捷區分「照熟路行」和「重新算路」，核對起點及方向，不能把入口冒充店門。
- [x] **D　途中調整**　沿用「更多操作」調整物件播報及導航詳略。導航和失位提示優先，過期問答不補播。驗證靜音、關閉辨識、切換室內、重開 App 後偏好一致，定位不被物件開關中止。
- [x] **E　AI 及閱讀**　先核對現有授權範圍、實際提交、Profile／Release、登入、App Check、服務版本、配額及費用限制。分開記錄場景描述、物件追問、文件及菜單問答的本機／雲端狀態。用替身驗拒絕、取消、斷網、超時、額度耗盡及舊畫面失效。保留本機辨識、固定問答及 OCR 優先。未核實的雲端功能保持關閉，不將私人測試設定帶入 Release。
- [x] **I　整合回歸**　重驗 G1.6 的 23 米提前暫停、最後轉彎、轉後重播、矛盾樓層、只到入口及英文結束掣。回放兩層、一組升降機、兩間店，驗正常自動接續、錯層／錯出口／失位停方向、求助取消、背景、權限、弱 GPS、斷網和相機中斷。兩語及大字檢查焦點、語義、操作數和退出恢復。真實 VoiceOver 與實走留 G2。

</details>

<details>
<summary><b>可獨立推進</b>　遇阻記明缺件及下一步，保留原功能</summary>

- [ ] **C　外部目的地及候選路線**　先驗文字地址、地圖連結和歧義結果。只帶入預覽，核對後才開始。供應商有多條路線才列出比較及逐步試聽，預設只推介一條，不推斷無障礙狀態。分享擴充簽署若受阻，記錄實際可用入口。
- [x] **F　方案 B**　按 [F1–F9 雙模型清單](#g17-f) 接入自訂 YOLO26s 與官方 YOLO26n，先補行人和單車。保留 mixed10 回退。
- [ ] **H　錄路回放實驗**　以既有測試或獲准樣本比較手動與自動選相，記錄缺段、誤配及選圖量。只做離線實驗，保留同行者手動覆核，不改現有路網及正式定位門檻。

</details>

**G1.7 工程進度**

- G｜`31caae1`：沿用 opt-in、45 秒事件環形記錄與加密本機草稿；新記錄不採集經緯度，路段改為當次匿名序號，加入相對時間、實際 iOS build 查詢、室內導航及相機狀態。補充錄音可取消；匿名匯出覆核後複製，排除原文、定位、錄音、照片、絕對日期及識別碼。舊草稿讀取及刪除沿用；無接收服務不會自動送出。Flutter 全套中途 879 通過、8 預設跳過，最終 G 專項 7 通過（含拒咪、語音取消、匿名匯出與舊稿），分析零問題。iOS 原生實際版本查詢及真機聽感留 J/G2；無雲端傳輸。
- A｜`bbfcb17`：共用原生畫面亮度、細節、重力姿態與旋轉速度，本機品質閘即時撤回舊辨識，持續異常才提示；新健康影格相隔至少 350 ms 才恢復（中斷不可超過 1.5 秒），室內清除舊定位並重驗位置及面向，戶外 GPS 仍供指引；手動暫停、求助及權限中斷沿用原恢復流程。全套 Flutter 888 通過、8 預設跳過、0 失敗；最後防止持續異常重複停止語音的小修正後專項 27 通過、RecognitionSession 9 通過，分析零問題。原生品質分類模擬器 1 通過。門檻只是正放胸掛試驗候選，非安全通行證明；真實佩戴/光照、誤報、耗電、真機 VoiceOver 留 G2。
- B｜`efd2b2d`：經同意才由現有 GPS stream 記錄實際戶外軌跡（拒絕同意前或排隊舊 fix），不另開定位；文字/錄音路標、撤銷、覆核另存及略過清除使用既有 OutdoorRecorder/加密 store。斷軌只能保存草稿；普通結束及已核實入口自動接續不強制要求保存，未存暫存清除；保存名稱明示戶外段，不能當成已核實店門。搜尋入口區分重行熟路及重新計算，重行沿用起點及面向核對。全套 Flutter 892 通過、8 預設跳過、0 失敗；B 專項 3、linked 8 通過（含同意後實際合成 GPS、零額外必答及入口安全）；分析零問題。真機 GPS、咪及 VoiceOver 留 G2。
- D｜`2c919da`：既有更多操作共用簡潔／詳盡播報偏好，實際戶外／熟路／室內語音只調節非必要的剩餘距離或重複資訊，保留轉向、失位、樓層及到達安全指示；物件靜音和辨識開關獨立、偏好重開及室內接續持續。問答以當次相機／路線狀態和絕對有效時間判斷，過期不能補播；GPS 弱／失位／轉向／到達時一般相機提示不可搶導航語音。全套 Flutter 899 通過、8 預設跳過、0 失敗，主專項 105 通過、分析零問題，兩語兩倍字測例及零按鍵跨層接續保留；本輪無原生改動，實際 VoiceOver 留 G2。
- C｜部分完成 `6b2e7f8`：既有搜尋入口可貼文字地址及 Apple/Google/HK 完整地圖連結，解析目的地而不跟隨短連結/自動啟動；歧義列候選，座標只作未核實預覽。MapKit 原生預覽請求可回多路線，僅實際多條時比較並逐步試聽、首條預設推介；開始前重新核對選定路線，消失/實質變更要求確認，不會偷偷換路。Google 單一路線接口保留，不推斷無障礙。全套 Flutter 906 通過、8 預設跳過、0 失敗；專項 7，原生 MapKit 合同模擬器 1 通過，分析零問題。**受阻：** 現有 Xcode 只有 Runner/RunnerTests，無分享擴充 target，亦無簽署授權；實際可用入口為搜尋貼上，不聲稱系統分享。未發真實地圖請求，供應商現場可用性及 VoiceOver 待 G2；C 勾選保留未完成。
- E｜`8ffbee5`：按已批准的原私人 Profile 及既有服務工作核對，餐牌／閱讀／物件文字解讀的已恢復後端仍須真機登入、App Check token 與實際回覆驗證；不再次部署、不增加或重設上限、不發付費請求。場景描述仍關閉。獨立本機辨識／固定問答及 OCR-first 不依賴雲端。本機私人 Profile 候選預定 Profile／Release 不共用測試認證：Profile 只在原受權本機配置開 Firebase、物件問答、菜單分析、菜單追問、閱讀問答；SCENE_DESCRIPTION_ENABLED、PHOTO_ONLY_READING_TRIAL 及額外 PHOTO 模式關閉。Release 不帶私人 debug token，保留未驗服務關閉。新增 7 組拒絕／App Check／斷網／逾時／配額等替身，四種閱讀分析及問答路徑共 28 次刻意失敗均保留本機原文；物件問答拒絕、過期及取消無補播。相應全套 flags（FIREBASE=false、Scene=false）914 通過、8 預設跳過、0 失敗；全 AI 替身 flags（FIREBASE=false、Scene=true）922 通過、0 跳過、0 失敗；分析零問題。上述不代表實際 Google 登入、配額結算、AI 回覆或真機 token 通過，私人設置不上 Git。
- H｜離線實驗完成（真實重複性未驗）`2eb0425`：同一 4 段合成錄路，21 次影格（13 候選＋8 人工核對邊界）、7 次查詢，只有兩個既有 64×64 JPEG 網格及合成均勻低光相；手動及首個合格自動選相各 3 張接近位置、連邊界各 9 張，均缺 c 段，錯姿態手動 0／自動 1。以真實品質解碼及既有匹配規則配手寫距離：手動 3 正確／0 錯／1 歧義／2 未知／1 品質拒絕；自動 0 正確／1 錯／2 歧義／3 未知／1 品質拒絕。刻意注入反例，不是實地準確率，不證明哪種方法普遍較佳；自動選相仍需同行者覆核，正式路網／門檻不改。Flutter 915 通過、8 預設跳過、0 失敗；分析零問題。**原生異常研究：** iOS Simulator CPU Vision revision1 同一 320×240 JPEG 的同一 archive 自距離 0，四次獨立取 FeaturePrint 距離 19.74／22.62／22.62／22.79（相對第一次，全超現行 8），相鄰重複 16.26／5.32／3.56；異圖 23.58。首次嚴格同圖距離測試實際失敗，重測只驗證量度有效不把重複性當通過。G2 必須真機核對同圖、同地標、相似走廊重複性；H 保持未全勾選。
- E 初步核對：已保留先前受權的本機私人 Profile 候選及 AI 配置工作；場景仍關閉，Release 不採用私人測試認證。實際登入及雲端回覆待獨立真機驗證；不新增部署、付費請求或設定外傳。

- I｜`0d65707`：原 G1.6 177m/23m 門檻、未完成最後轉彎屏蔽接近提示、轉後重聽最新步驟、矛盾樓層及只到入口英文 Finish，保留實際 controller/linked walk 回放；同層/跨層正常零額外操作，接續取消、路網變更、臨時阻塞、熟路同意，及全套弱 GPS、權限、前後景、相機失位／恢復、OCR fallback、語音優先與英文/雙倍文字。新增同一已錄 West lift 兩店獨立 replay，從加密路網重開後 Cafe 右轉左側店門、Bakery 左轉右側店門，各由樓層/出口核實後才指路。新增測試與原 lift 矛盾證據驗釋 2/2；真機 VoiceOver 與實地 replay 留 G2。修正 mock 辨識「問一下」14pt 真字體 contrast 測試失敗，保持青色及佈局，16pt 粗體，真字體重測 tap target/語義/contrast 全通過。預設 Flutter 926/8/0（加兩店測試前）；實際 Flutter 截圖套 83/8/0、18 張（全測試替身，不是真機鏡頭）。原生全套首次兩輪 78/79：測試在模型載入前只生成一張影格，超過 stale/preview watchdog 規則而無結果；補上開相機後持續串流的載入前及載入後影格，不變更正式閘值，隔離第三輪 79/79、0 失敗。UI 截圖 ZIP SHA-256 `5f0323a5273b8aa233105009c7d7528119373e8f232cbf9c5307ed8b8ae24550`；只交用戶與主控。

**J　交付條件**　逐項記錄完成、部分、受阻或待真機，附提交、比較連結、測試結果與跳過原因。跑靜態分析、完整 Flutter 回歸、iOS 原生測試及未簽署建置，交代未能執行項目。提供實際介面截圖並標明替身，列出候選版號、來源提交、開關、雜湊、舊路線相容性及 G2 欠項，交主控獨立覆核。錯誤指路、破壞資料或核心建置失敗時先修正。C／F／H 或雲端受阻可獨立列明，不得當作已完成。若超出一週，報告影響，不自行刪項。

**J　2026-12-23 工程交付紀錄**　唯一集中真機試驗候選 `1.12.4 (45)`，iPhone 15 Pro Max / iOS arm64 私人 Profile 未簽署；產品程式來源 `a524f3a77dcb9fdab4770e6df2c5f37abd7f10dd`，其後只有 DEVELOPMENT.md 與測試截圖 viewport `d45cf44` 更新（沒有改產品 source）。[G1.7 原計劃至最終程式比較](https://github.com/actiondarr/pathguide-v2/compare/18c9983...a524f3a)。只推 g1-dot；未合併 main、未改舊庫。Build43/44 仍保留，44 是先前 mixed10 中途候選，唯一交付 45。主控獨立覆核及 G2 尚未完成。

| 工程檢查 | 最終已核實 |
| --- | --- |
| 靜態／Flutter | `flutter analyze --no-pub` 零問題；完整預設 929 通過、8 預設場景跳過、0 失敗；`DUAL_MODEL_TRIAL_ENABLED=true` + 四 AI flags true、`FIREBASE_ENABLED=false` 替身全套 929/8/0。最終兩個 Swift freshness/route 修正在後續原生全套核對，Dart 產品 source 無再改。 |
| iOS 原生 | Simulator RunnerTests 81/81、0 失敗，包含雙模型真實推理、控制時鐘雙組合併及連續過期降級、共享 preview、相鄰行人/單車/路障 NMS、地標優先；影格/性能為工程試驗。完整回歸前兩輪失敗及正式閘修正已列 F。 |
| Flutter 實際介面 | 截圖套 dual=true 84 通過、8 場景跳過、0 失敗；額外兩個新模式以 430×932 直向 viewport 同一測試重過，20 張 portrait PNG（首頁、戶外、室內、錄路、設定、英文／雙倍字和正常試驗/回退）；測試替身並非 iPhone 實景。ZIP SHA-256 `ff823243d3df5923eba680c26148bd96d6866cdfcd6c971cb0140c99df572d2b` 私下交用戶/主控。 |
| iOS 建置 | unsigned Release 45 123.4 MB、75.7s，dual=true 無私人 debug token/AI 密鑰參數；私人 unsigned Profile 45 133.4 MB、61.0s，arm64，未簽署（codesign 核對），實際 Info.plist 1.12.4/45 與原 Bundle ID 一致。既有 Firebase config 及 Google URL scheme 相符， camera/mic/motion/location permissions 存在。flutter_tts SPM 未支援警告不阻建置。 |
| 45 設定 | DUAL_MODEL_TRIAL_ENABLED=true；FIREBASE_ENABLED=true；QUESTION_AI_ENABLED、MENU_AI_ENABLED、MENU_QUESTION_AI_ENABLED、READING_AI_ENABLED=true；SCENE_DESCRIPTION_ENABLED=false、PHOTO_ONLY_READING_TRIAL=false（本機 OCR 優先）；沿用已批准私人 App Check Profile token（確認存在，不顯示、不上傳），Release 不採私人認證。未發真 AI/後端請求或部署，Google 登入、App Check token 交換和後端實際回覆須 G2；場景未恢復，不能擴張批准配額。 |
| 45 完整性 | Runner SHA-256 `188a2777c92ea289a478fb13f4b6da89b54def46c2641ebeb5b0d0c8451aec65`；App.framework/App `a922133c8eda84ac3a93b118b330818dd1d9f6763a8e0ab2655d0cd9c731264d`；bundle 正規排序 (每個相對檔名、byte count、SHA-256，symlink 另列目標) 摘要 `eaa1fe974ba18b50bb27b9848c612dd9c35b082d87e222d8a9d9fd4bde55564c`，188 檔 133,426,374 B。實際打包 mixed10 `a6366b71e3bd8c2cc1adff8e8777dac03b08f1dbbefd67422bddcfed42a2a4a0`、s/n 與 F3 SHA 一致。私人 token-bearing App 僅在用戶本機。 |
| 舊資料 | 原版檔案保留、相同 Bundle ID，既有加密路網讀取/兩店 lift replay 及導航偏好回歸通過。未檢查/改動手機資料。裝前須另確認同 Team、provisioning、Keychain 群組，以及可用備份/回復方式；不能刪除 App、覆蓋舊資料或把未簽建置當直接可裝。 |

**仍未完成或待真機**　C iOS Share Extension 未有 target／App Group／分享 provisioning，未獲 Apple 帳戶／能力改動批准，不假裝已可系統分享；目前貼上文字及完整地圖連結入口已具備。H 同圖 FeaturePrint 重複性實驗不過現行 gate，勿改門檻，保留人工覆核及實機取證。F9 正式領域標註、真機單車／路障同場、誤報漏報、胸前直放方向、熱度、掉幀、電量、定位干擾及回退，G2 集中實走；真機 VoiceOver、正常/失位/拒權限、跨樓層兩店、戶外→室內、熟路及 AI 授權逐一驗。沒有正式領域標註時可完成工程試驗但不得稱有效準確率或安全通行能力。G2 未開始。

本計劃不新增部署、付費請求、上傳私人資料或安裝授權。整合前不用使用者逐項接手機。G2 後根據實走安排 G3 修正。橫放、倒掛、公開路網共享、LiDAR 及重寫定位留後續。

## 如何更新

- 0 至 F 的勾選只代表該項工程檢查有證據。記錄提交、測試方法、結果、跳過及受阻原因。自動測試、模擬器與資料回放不能當作真機通過。
- 不因缺少使用者試機而停止開發。真正受阻的項目保持未勾選，繼續不依賴該結果的工作。核心功能或建置仍受阻時不能宣稱已可交付。
- G1 和 G2 分開記錄。一次交付可包含多個情境及重複實走。發現問題先集中修正並重跑相關回歸，確有需要再安排受影響項目重測。

## 逐階段清單

<a name="stage-0"></a>

<details>
<summary><b>0　現有 App 基線與相機重構</b>　·　第 1 週</summary>

沿用已匯入的 Flutter／iOS 程式與 A／B，先記錄各入口何時取得及釋放鏡頭。保留功能和資料，逐項回歸。

**準備**　從本庫 app/ 建置，私人設定只在本機提供。使用未簽署 iOS 建置、模擬器及測試替身。

- [x] 記錄基線提交及差異，核對 A／B 有否整合。比較重構前後的分析、測試、建置及已錄路線讀取結果。
- [x] 用介面測試記錄三個首頁入口及設定的日常流程，包括必做操作、確認次數及焦點順序。已授權時首頁一次啟動基本辨識，免登入。選路時不開鏡，日常導航不經錄路管理。
- [x] 拒絕權限、模型載入失敗及鏡頭中斷有不同提示。重試、背景返回只用新影格，主動暫停不自動解除。
- [x] 切換面板不重開相機，退出最後一項工作才釋放。
- [x] 用語義樹及介面測試檢查繁中、英文的按鈕名稱、焦點順序及開關狀態。VoiceOver 實際聽感留到 G2。

**驗證紀錄**　匯入副本使用鎖定依賴。Flutter 分析無問題，全套測試通過 840 項、跳過 8 項。另重跑 6 個 A／B 相關測試檔，30 項通過，已包含在全套數目內。Swift 原始碼語法檢查、30 個相機使用權案例及餐牌取景檢查通過。兩份模型 SHA-256 符合清單。

**V2 重測**　`development/core-integration` 從 `ec50773` 起步，對 `a4e38a9` 只差四份文件。Flutter 3.47.5 離線按鎖檔取依賴，分析零問題，重跑全套 840 通過、8 個場景開關測試跳過。Swift 相機 30 例及餐牌取景通過。兩份 TFLite 雜湊與 manifest 相符。Xcode 27.3 於沙箱外可列 iOS 27 模擬器並完成 Swift 套件解析。首頁及戶外使用 vision，室內 route 共享地標及物件，錄路只拍地標，閱讀由 menu 取得獨佔使用權，背景由 CameraCoordinator 撤銷。未讀取手機資料。

**匯入時受阻**　Xcode 解析 Swift 套件時受執行環境限制（`sandbox_apply: Operation not permitted`），模擬器服務亦無法連線。本輪以同一 Mac 的沙箱外開發工具重跑成功。未裝機、未驗收、未部署後端。

[版本核對](RESEARCH.md#version) · [相機中斷](RESEARCH.md#techt1)

</details>

<a name="stage-a"></a>

<details>
<summary><b>A　2D 物件辨識與 GPS</b>　·　第 1 週</summary>

回歸 A 的辨識開關、行程與方向狀態，核對既有 YOLO 推理及語音排程。

**正常流程**　導航辨識預設開啟，全程毋須操作開關。轉向及失位提示自動優先。下列關閉、靜音及重開只用來測試使用者自選設定，不是入商場的步驟。

**本輪重測**　新增開關後重讀 SharedPreferences，三個 GPS 案例均重現未寫入（null）。改用共用偏好後連同重行、交接、語音及共用相機 77 項通過。預設值、快速切換、靜音獨立、舊交接快照及重讀已測。真實模型逐類表現仍欠標註樣本。

**原差距**　[戶外頁](app/lib/navigation/navigation_page.dart) 在沒有任務時把辨識重設為開啟，[重行頁](app/lib/outdoor_routes/outdoor_replay_page.dart) 自行初始化。沿用 [AppSettings](app/lib/settings/app_settings.dart) 儲存使用者的「導航時辨識」，與 `objectSpeech` 分開。只修改已證實的差距。

- [x] 全新設定預設開啟。從戶外手動關閉後，重行、直接室內及重啟 App 仍關閉。再開啟後亦保存，快速切換以最後選擇為準。
- [x] 只停物件播報時辨識和導航仍運作。關辨識則撤銷待播物件。拒絕權限、暫停、背景及獨立辨識不改導航偏好。
- [ ] 以相同目標及空畫面核對左、中、右，逐類記錄誤報、漏報和重複播報。
- [x] 模擬 GPS 誤差 26、5、26、5 米。相機只開一次，弱定位停方向，辨識繼續。
- [x] 手動關閉後不因 GPS 恢復而重開，暫停及退出後不讀舊結果。
- [x] 驗證粵語及英文語音請求，模擬播報佇列，確認物件提示不蓋過導航或失位提示。

**驗證紀錄**　[GPS 與相機測試](app/test/navigation_gps_camera_test.dart) 通過。正常啟動後，定位反覆只用一個來源。權限或模型失敗需手動重試，重試成功後亦不因 GPS 而重開。實機精度與播報仍待驗證。

[GPS 模擬](RESEARCH.md#ab)

</details>

<a name="stage-b"></a>

<details>
<summary><b>B　室內導航與辨識共用鏡頭</b>　·　第 1 週</summary>

保留室內導航入口。沿用帶路相機的影格做地標比對，按需啟停物件推理。切換辨識不應另開預覽、奪去鏡頭或重設路線。

**準備**　一個起點、一個分叉、一間店。現有測試把交接傳入的 `false` 用完後回到 `true`。保留一次性交接的隔離測試，另用真實開關操作及重新載入設定驗證偏好。

- [x] 用測試路線和模擬影格關開辨識 10 輪，確認定位和鏡頭不重啟、目的地不變。
- [x] 放慢推理，仍可取得地標影格，舊工作、亂序及過期結果均丟棄。
- [x] [交接測試](app/test/indoor_transfer_test.dart) 分開驗證「一次性交接資料」與「跨行程偏好」。第二次起步讀最新偏好，瀏覽、取消或舊交接資料不可重設選擇。
- [x] 由室內修改後，下一次戶外導航及重行沿用。同行者錄路不跑 YOLO，亦不清除偏好。
- [x] 注入慢速推理和掉幀，檢查地標工作仍獲新影格，轉向不被普通物件打斷。
- [x] 關閉辨識後仍可通過分叉並核對目的地。

**V2**　A 見 `d915151`。B 於 RouteObjectFeed 在推進序號前拒絕過期或未來時間。重跑共用串流、帶路、交接及辨識工作共 22 項通過。含十輪切換、原鏡頭身分、關閉時通過分叉和到店。基線 Xcode 未簽署 release 建置成功。

**驗證紀錄**　[帶路畫面測試](app/test/mall_page_test.dart) 模擬關開辨識 10 輪，路線相機啟動一次，沒有停止。另有[共用串流測試](app/test/route_objects_test.dart)。真機定位連續性、延遲、掉幀與語音仍待驗證。

[相機衝突](RESEARCH.md#conflict) · [共用影格](RESEARCH.md#ab)

</details>

<a name="stage-c"></a>

<details>
<summary><b>C　室內錄路與同層定位</b>　·　第 2 週</summary>

同行者建立本機有向路網。以 Vision Feature Print 核對地標，OCR 輔助讀取文字。

**準備**　建立兩層測試路網，包含指定入口、長走廊、分叉、兩間店及一組升降機。用測試影格模擬同行者手動錄路，再補錄第二間店。

- [x] 先用手動取景。分開記錄起點面向、離開方向、中途地標、接近分叉、實際轉向、店門和入口側。新增不覆蓋舊圖，重拍只替換指定參照。
- [x] 中斷後可覆核及補錄。未核對段只存草稿，不提供帶路。驗證舊路網讀取、上限邊界及超額失敗後原資料不變。
- [x] 儲存並重開後可直接選店，第二間店可共用已核對路段。直接從室內出發才列可達起點，核對位置和面向後自動帶路，不從去程倒推回程。
- [x] 慢行、停 6 秒及 9 秒、遮鏡、步數遲到時不借舊證據報方向。
- [x] 分開驗證分叉預告、確認來向後轉彎、轉後核對。失位保留目的地，可重試、改起點或退出。只見店招不報到達，核對入口後可再確認或完成。
- [x] 模擬同行者儲存後重開 App，從日常入口選店及核對起點，不經管理頁即可帶路。

**工程紀錄**　C 與交接 49 項通過。先選店，再列可達起點。未連接樓層可以由該層已核對起點出發，舊測試的跨層禁用改為核對不可選未接通的地下起點。以固定地標分段，重拍單張，測試 64 張加密重開及拒絕第 65 張。中斷後保留起點及方向供覆核儲存，未完成段須重新對準及取景，沒有保存半段畫面。停步 6、9 秒、遲到步數、店招及反向測試通過。B `6124891` 的 iOS 27 模擬器 RunnerTests 70 項通過，無裝機。

[同行者與日常使用者](RESEARCH.md#citem9) · [容量](RESEARCH.md#capacity11)

</details>

<a name="stage-d"></a>

<details>
<summary><b>D　兩層與一組升降機</b>　·　第 2–3 週</summary>

連接入口至候梯點及目的層出口至店門的兩段路。

**準備**　回放兩層出口、樓層標示及不同面向的對照資料。

- [x] 缺任一端只存草稿，配對後重開可直接選跨層店舖。
- [x] 出發前提示轉層。核對升降機組別、候梯點及目的樓層。候梯及乘梯期間不播步行方向。
- [x] 只見按鈕亮起、經過一段時間或相似大堂，均不可當作已抵達。
- [x] 錯層、錯出口、面向不符及遮擋時零轉向，重試或結束均可用。
- [x] 核對樓層、位置及面向後續行，不重選店。未核對回程不作反向引導。

**工程紀錄**　C `1fd8ff8` 後在正式 MallMap 新增有向升降機。D 合計 50 個商場及交接測試通過。合成兩層路網加密重開，候梯、45 秒無證據、錯層、競爭出口、反向、相機中斷、重試及目的層轉向到店。現階段每程一次轉層。固定樓層牌必須能與出口面向一同入鏡，實地 OCR、配對及門口面向仍待 G2。

[樓層辨認](RESEARCH.md#coremall)

</details>

<a name="stage-e"></a>

<details>
<summary><b>E　戶外導航、錄路重行與接續</b>　·　第 1–2 週</summary>

**E1 · A 後先測戶外**　回放 GPS 軌跡與模擬路線回覆，核對 Core Location 定位處理，沿用 [iOS MapKit 步行規劃](app/ios/Runner/NavigationPlugin.swift)。分開驗證搜尋步行路線和已錄熟路。

- [x] 步行導航可達指定入口。偏離時撤銷舊指令，重獲有效路線後才續行。
- [x] 多點錄路可加入文字及錄音路標、撤銷、暫停和存草稿。斷軌不可當完整路線。重行核對起點和面向，偏離或弱 GPS 不誤報到達。

**E1 重測**　D 見 `18ebd39`。97 項導航、重行及交接測試通過。縮窄熟路可接受橫向偏差，分開「暫停方向」與「重算」門檻，拒絕未來時間和精度不足的方向。新增 7 米平行熟路及 12 米平行步道合成案例。GPS 誤差內的相鄰行人路仍有風險。

**E2 · C 及 E1 後先接同層店舖**　[匯入時戶外頁](app/lib/navigation/navigation_page.dart) 要按「核對入口或結束」及「已核對入口，接續室內導航」。當最終目的地是有已錄路線的店舖時，改由 App 自動核對、接續及開始帶路。保留可恢復的戶外行程至核對成功。另行處理只選商場入口作終點的情況。

- [x] 搜尋同名店時讀出商場、樓層和舖號。選店後找可達入口。無室內覆蓋時先說明只能到入口，確認後才開始。
- [x] [交接測試](app/test/linked_walk_test.dart) 選店並開始後不再模擬點擊，送入接近訊號、指定入口新畫面及正確面向。自動發出第一個有效室內指令，交接只執行一次。不可要求確認、選起點、重選店或重開辨識。
- [x] 預設辨識開啟時自動沿用。另測使用者事先關閉物件辨識時，入口定位仍能核對及自動接續，不能偷偷開回 YOLO。
- [x] 錯入口、遮擋、反向或路線失效時停方向並保留目的地。短暫失配恢復後自動接續，持續失敗才提供操作。取消可回戶外，主動暫停或結束後舊回呼不可啟動導航。
- [x] GPS 轉弱不會自動切換室內。交接完成後不殘留戶外方向。

**工程紀錄**　E1 `c696a5c` 後加入[零按鍵整合回放](app/test/linked_walk_test.dart)。E2 連同戶外導航、商場、交接和教學共 112 項通過，Flutter 分析零問題。從搜尋、選店、開始到店門，之後只注入 GPS、影格、步行、靜止及 OCR 訊號。關辨識同層、預設開啟跨層各一次，原相機只啟動一次。另測弱 GPS、失配後重試、錯出口、錯層、暫停後遲到畫面、取消回戶外、版本改變、封路及英文入口限定確認。這是元件整合測試，以替身代替原生和地圖服務。普通地圖地點的手動交接仍保留。

[入口交接](RESEARCH.md#citem10) · [重行](RESEARCH.md#citem8)

</details>

<a name="stage-f"></a>

<a name="g17-f"></a>

### G1.7-F　方案 B · 雙模型共用相機

**雙模型工程試驗接入及 F1–F8 工程 gate 通過，F9 真機待驗。** 自訂 YOLO26s 負責 18 類香港街道及無障礙設施，官方 COCO YOLO26n 首版只加入行人、單車。取消 YOLO11s 選型對照。原有 mixed10 保留作回退及效能基準。沿用胸前直放與現有操作，使用者毋須揀模型。

| 已放入庫的研究輸入 | SHA-256 |
| --- | --- |
| [YOLO26s_best.pt](models/candidates/YOLO26s_best.pt) | `af2156c6668d0550552b0bfc0fe3bba4681aac431e801877ed65e77c68d7111a` |
| [data.yaml](models/candidates/data.yaml) | `4580c36d690fc211aa0502aa50ad40823b54c6e2a744dc6c043ebc97b4607fdd` |

已核對權重內 18 類的名稱、次序與 YAML 一致。YAML 描述原資料集，庫內沒有相片及配對標註。毋須重訓或先上傳 3.75 GB 資料集。權重不直接打入 App，未替換正式資產。

<details open>
<summary><b>Dot 執行清單</b>　F1–F8 工程驗證，F9 留到 G2</summary>

- [x] **F1–F2　匯出**　核對上表雜湊，從 [Ultralytics 官方來源](https://docs.ultralytics.com/models/yolo26/) 取得偵測版 `yolo26n.pt`。分別匯出 [LiteRT／TFLite](https://docs.ultralytics.com/integrations/tflite/)，先驗 FP32。記錄來源、版本、參數、雜湊及實際張量，保留可重現命令。
  - 2026-12-22 F1–F2 工程試驗：原自訂權重/YAML 雜湊吻合上表；官方 [v8.4.0 yolo26n.pt](https://github.com/ultralytics/assets/releases/download/v8.4.0/yolo26n.pt) 5,544,453 B，SHA-256 `9b09cc8bf347f0fc8a5f7657480587f25db09b34bf33b0652110fb03a8ad4fef` 與 GitHub asset metadata 一致。隔離 Linux CPU Python 3.12、Torch 2.14.1+cpu、Ultralytics 8.4.182、litert-torch 0.11.1、ai-edge-litert 2.4.1；官方 INT8 quantizer extras 有依賴衝突，FP32 不需該依賴，使用獨立 FP32 環境。命令：`YOLO(model).export(format='litert', imgsz=640, batch=1, device='cpu', nms=None, quantize=32)`。自訂 s 匯出 38,210,421 B，SHA-256 `b76b63c021456f580a657e664a32e8f3f755172eb3b202f2e6c0655365c66b56`；官方 n 9,957,972 B，SHA-256 `3388a0e4faa68584758becc219d334cc4c24eb446d7bdeebd682a667faed8072`。兩個實際解譯器讀入 Float32 RGB NCHW (1,3,640,640)，輸出 raw Float32 normalized cxcywh+scores (1,22,8400)／(1,84,8400)，無獨立 objectness，需外部 NMS。4 個相同輸入（3 合成含空景/補邊/雜訊＋官方 bus 樣本），原始 PyTorch 正規化對比 TFLite allclose 1e−3 全通過，s 最大座標誤差 5.10e−6／n 1.99e−5；最大分數誤差 s 1.94e−7／n 7.09e−6。n bus 保留 5 框（四行人一巴士，.25/.45），s 非領域樣本沒有通過門檻框；不能推算準確率/手機速度。模型轉換及授權來源見 [LiteRT](https://docs.ultralytics.com/integrations/litert/)／[Ultralytics license](https://www.ultralytics.com/license)，限本輪私人 FYP 工程實驗，不表示已獲閉源或商業分發授權。iOS 實際載入、正式整合及 F9 待驗；未替換 mixed10。
- [x] **F3　解碼與標籤**　每個模型有獨立清單。核對輸入方向、補邊、座標單位、輸出形狀及 NMS；原始分數與端到端輸出分開處理，未知格式拒用。自訂 0 是垃圾桶，COCO 0／1 是行人／單車，映射至 App 6／11。保留 COCO 完整輸出維度再篩選。覆驗 18＋2 類中英名稱、三類引路磚、左右方位及不支援類別。
  - F3 `2eb86f5`：兩份 App 副本只中性化匯出附帶 ZIP metadata.description 的本機路徑，model flatbuffer prefix 位元組相同；App s 38,210,415 B SHA-256 `54b0d0e2bcf2acff2bff1909ff47f3abd88042cfe796f677d87a7ee790fece04`，n 9,957,943 B SHA-256 `de28c62bcf07c70553e4252f236343d83ed8298bb63d5289e428247a6b74e7d1`，各自嚴格 format2 清單/輸入輸出/完整性/NMS 合約。原生保留 80 通道並在 argmax 後剔除未支援 COCO 類，映射只啟行人 6、單車 11；自訂 18 類及新增 ID 52–56 固定，三引路磚獨立分類、語音合併。NCHW 正規化/補邊、raw 非端到端合約及未知格式拒絕測試。Flutter 全套 921 通過、8 預設跳過、0 失敗；F3 新測 6、原生 3 通過。兩 App 檔實際原生 iOS Simulator 皆 allocate+invoke 成功，raw 184,800/705,600 值有限，測試合成 gradient 單次約 234.45/104.61 ms，非 iPhone 效能/準確率。mixed10 雜湊不變且仍預設，尚未排程或啟用新方案。
- [x] **F4–F5　調度與合併**　同一相機來源取最新有效影格，交錯推理，定位及預覽優先。綁定工作階段、時間、方向及影格序號。丟棄過期、轉向前和上次任務結果。按類別及位置去重，勿把相鄰行人合成一人。分開測不同模型的門檻，防止輪流漏顯或重複播報。
- [x] **F6　接入**　覆蓋獨立辨識、戶外導航、熟路重行、室內帶路及「問一下」。查詢只用仍有效的已載入類別。沿用辨識偏好及導航語音優先。錄路和閱讀不新增常駐推理。物件框不得確認商場入口、樓層、轉向或可通行。
- [x] **F7　降級**　模擬載入失敗、過熱、延遲及中斷。先降頻，持續超負荷時切回已驗證可載入的 mixed10，清除舊結果並交代能力變化。回退失敗則明示辨識不可用。不可重開第二個鏡頭、清除目的地或跳過重新定位。
- [x] **F8　離線回歸**　用相同獲准影格對照原始權重與匯出結果，另以 mixed10 核對共同類別及定位干擾。測空景、多人、單車與路障並存、遮擋、切換模式、失位恢復。記錄樣本數、左右錯誤、誤報漏報、延遲中位數及 P95、掉幀。沒有配對標註的項目列待驗，合成測試不可當準確度。附 Flutter、iOS 原生及建置證據。
  - F4–F7 `fe02920`：兩個模型使用同一既有相機及 route mailbox，交替推理、分別最低分數 .30/.45、同視角及 0.85 秒快照上限、類別 NMS、過期/方向/影格序號拒絕。溫度/持續延遲調度降頻並回退 mixed10，清新類別能力通知；問一下只用觀察到的類別，導航語音及地標優先。獨立/戶外/熟路/室內共用 PlatformVision；錄路及閱讀不新增常駐相機。新功能以 `DUAL_MODEL_TRIAL_ENABLED` 編譯開關（預設 false）。原生三個 focused 試驗通過（實際兩模型交替、同一 lease、過熱/載入失敗回退及地標優先）；雙模型開關 focused Flutter 7 通過。預設全套 926 通過、8 預設跳過、0 失敗，分析零問題。首次回歸重現固定問答在無最新結果時提示文案不符，修正保留原提示且不放寬過期證據，重測通過。舊全套 UI 替身在 dual=true 時模型讀取及 metadata 有未解 fixture 問題，故 F6 的全部新開關場景驗收未勾選。
  - F8 離線證據：獨立 Linux CPU LiteRT 2.4.1，2 執行緒，7 輸入 × 8 重複 × 2 模型 = 112 次（2 warm-up/case）。s invoke P50/P95 155.10/215.12ms、總 162.32/229.49ms；n invoke 48.22/67.13ms、總 57.03/79.95ms。有限及可重複；s 非領域圖無門檻框；n 空/gradient/noise 無框、bus 四人 L,L,C,R，遮擋兩人 C,R，鏡像 R,R,C,L，雙圖七人 3L/1C/3R。原權重同圖 raw parity 見 F1–F2，原生同 gradient 三模型實跑及回退；沒有獨立領域標註/單車正樣本、同一批場景 mixed10 比對、實際掉幀率或手機效能，故 F8 部分完成，不能計準確率、FP/FN 或推斷實走。私有 evidence ZIP 已交用戶，未上傳私有模型測試材料。當時 J 暫以 mixed10 保持可建置候選，不把未完整驗證新模型當正式預設；後續 F1–F8 工程 gate 完成後以 Build45 trial 取代，見下方續驗紀錄。
  - 2026-12-23 續驗 `d3e4c13`、`a524f3a`：最初 dual=true UI fixture 因跨假時計的 pilot manifest cache 及資源載入失敗，改用原 asset bytes、每測例清 cache、還原等候時間，SHA/大小/寫入正式驗證不變；原 fallback UI 斷言及 iOS route feed 真正模型路徑、20 類及舊序號/方向/工作拒絕已覆驗。支援全部四模式＋問答；F6 全套 dual=true 927/8/0、最後加狀態標記後預設和 dual+四 AI 替身（Firebase=false）各 929/8/0，分析零問題；真 UI 主結果區有中英雙模型試驗/回退能力提示、無新增按鍵，不搶導航語音。
  - F7 最初全套原生暴露兩項工程問題：若 capture→result 超過 0.85s 但模型 invoke 未超 0.7s，可能反覆過期不降級；修正過期亦計 load、連續超負荷退 mixed10，仍拒舊幀。無姿態 monitor 的負 epoch 每影格獨立，持續 preview 曾使單幀結果全部被誤判不同姿態；與獨立辨識一致，只准兩個負 epoch 的新鮮單幀，負 epoch 仍不融合；實際 AV camera 的姿態健康 monitor、已知轉向及旋轉拒絕仍維持。原生實際同模型及控制時計測 18→20 類同視角合併、失位撤回、兩個超時拒絕後 fallback 只報 10 類；持續共享 preview 一 lease 實測、熱度回退、無新增 camera，50 個 backlog callbacks 不換取舊結果，地標工作不阻塞。合成同位置單車/路障保留兩類，兩相鄰行人分開、重覆行人框去除；不作模型準確率。末輪原生 81/81、0 失敗。
  - F8 同一批 7 影格三模型重跑 168 次（每例 8 次，2 次 warm-up，Linux x86_64 LiteRT2.4.1 兩 CPU threads，與前 112 次不同 CPU 負載，不混算）：invoke P50/P95 s 250.40/288.87 ms、n 164.74/192.73 ms、mixed10 105.51/125.66 ms；總 P50/P95 s 259.05/303.79、n 179.09/215.18、mixed10 116.68/144.07ms。所有 raw 值有限，各例 8 次 deterministic。bus/遮擋/鏡像/雙圖 n 人框 4/2/4/7、mixed10 2/1/3/6；mixed10 漸層合成圖一右側交通錐框，s/n 無；空/噪音皆0；s 7 張非領域圖無框。證據 ZIP SHA-256 `5b2cd865b54c792d4dacf6e9e9cce2f75cdec1f8ba4719ff3b18597886828dc6` 已交用戶/主控（不含模型、圖片或私人設定）。無獨立完整領域配對標註或單車正樣本，不作 FP/FN/準確率，合成單車/路障只證工程合併；實際手機速度、掉幀率、方向、耗電、定位干擾與雙模型對比仍列 F9/G2。原計劃容許缺正式標註時完成可行工程；現已解除 F6 與 mixed10 baseline 受阻，F1–F8 工程 gate 通過，J 交唯一雙模型 trial 候選，mixed10 保留自動回退，不宣稱正式實地性能。
- [ ] **F9　G2 真機**　同一候選版在 iPhone 15 Pro Max 驗證胸前直放、耗電、發熱、導航延遲、實際播報及回退。重走同層、跨層及戶外接續。未驗前保留試驗標記，若 F1–F8 有阻礙則 J 沿用現有模型並列出缺項。

</details>

[既有測試資料](RESEARCH.md#coremodel) · [房間誤判](RESEARCH.md#techt3room) · [G2 集中驗收](#g2-field)

<a name="stage-g"></a>

<details>
<summary><b>G　整合後一次交付及集中真機驗收</b>　·　第 4 週</summary>

**G1 · Codex 先完成整合**

- [x] 對照階段 0 檢查各入口及受改動的既有功能。測試短答返回原任務、同一份原文免重選、偏好重開後沿用、中斷後保留進度。核對沒有多餘確認、重複播報或焦點跳回頁首。未實作的後續功能另列，不當作已通過。
- [x] 0 及 A 至 E 的核心工程檢查通過。固定提交、模型及設定，重跑靜態分析、完整 Flutter 測試、RunnerTests、iOS 建置及既有路線讀取，逐項說明失敗或跳過原因。
- [x] 串連戶外選店、零按鍵自動接續、室內分叉、升降機、目的層出口及店門。回放正常、取消、錯層、失位和中斷，不重選店，不播舊方向。
- [x] 整合通過後才交付一個候選版本、一份集中試用清單及已知限制。列明安裝方式、簽署及資料保護要求，未簽署建置不可當作已可直接安裝。

**G1 工程紀錄 · 2026-12-21**　分支 `development/core-integration`，整合來源 `060ac9925c250a4ef4fd0b7929da89cfacd5c1c2`。E2 `29cb3cb`，F 限制 `98ce851`。除驗收文件外以此來源建置。未合併、未部署、未簽署、未安裝至手機。G2 尚未開始。

| 工程檢查 | 本輪結果及範圍 |
| --- | --- |
| 依賴及分析 | Flutter 3.47.5、Dart 3.13.4、Xcode 27.3，鎖檔不變。`flutter analyze --no-pub` 零問題。 |
| 全套 Flutter | 在 app 執行 `flutter test --no-pub -r expanded`。基線 840 通過，整合後 856 通過、0 失敗、8 跳過。新開關測試初次誤取文字節點，三例失敗，改查平台實收的合併語義及切換動作再重跑全套。 |
| 設定差異 | 跳過的 8 項全在 ios_demo_test.dart，預設關閉場景功能。另跑 `flutter test --no-pub --dart-define=SCENE_DESCRIPTION_ENABLED=true test/ios_demo_test.dart`，59 通過、0 跳過，包含該 8 項。與全套有重疊。 |
| 模擬器及 Swift | iPhone 18 Pro Max 模擬器、iOS 27，Debug RunnerTests 70 通過、0 失敗。含實際載入隨附模型、直向左右、慢推理跳幀時地標仍可取景、相機中斷、靜止證據及取消回呼。獨立 Swift 相機使用權 30 例與餐牌取景腳本通過。 |
| 整合與相容性 | [完整行程](app/test/linked_walk_test.dart) 使用 Flutter Widget、真實加密測試庫和原生通道替身，未接真實地圖、感測器或相機。另測舊 schema 10 缺欄位、重開、共用及封路、64 張上限、拒絕超額、戶外重行及舊版復原。沒有讀取手機上的私人路線。 |
| 無障礙與其他功能 | 首頁模擬可操作順序為設定、即時辨識、路線導航、AI 智能閱讀。已完成首次說明後，首頁各一次啟動，免登入。路線導航直接選搜尋目的地或已錄戶外路線，移除一層戶外選單，另保留室內和錄製入口。中英文、雙倍字體、開關語義、失位及轉向播報、問答、原文閱讀、菜單、設定、私隱及求助回歸。真實 VoiceOver 滑動、音量及搶讀留待 G2。 |

**唯一候選**　保留 pubspec 的 1.12.2+32，以 `flutter build ios --no-pub --release --no-codesign --build-name=1.12.4 --build-number=37` 產生 Runner.app（74.8 MB）。已讀回 Info.plist 的版本 1.12.4（37）及 `hk.pathguide.pathguide`。本機 `app/build/ios/PathGuide-V2-G1-1.12.4-37-060ac99-unsigned.zip` 已驗壓縮檔，SHA-256 `05b17b8098772fef0105b223de51df45c20e9415346cf2d976755d3089e13147`。二進位檔不入 Git。預設 detector.tflite 版本 `2026-10-27.mixed10.experimental.1`，SHA-256 `a6366b71e3bd8c2cc1adff8e8777dac03b08f1dbbefd67422bddcfed42a2a4a0`。封裝內兩份模型均符合清單。沿用預設功能開關，未加入私人服務設定。場景描述預設關閉，雲端問答未連線驗收。flutter_tts 有 Swift Package Manager 支援警告，本輪建置成功。

**使用限制**　綁定入口依賴同行者的核對和系統定位精度。入口無梯級不保證整條戶外路線無梯級，距離及時間只計至入口。平行步道可能落在 GPS 誤差內。路網每程最多一次升降機，出口須拍到能辨別面向的固定樓層牌。畫面不足時停方向。手動分段錄路，未導入自動選圖。搜尋逐張路網驗證使用中版本，低光、相似場景、多人遮擋、大型路網延遲、電量和溫度均待實測。F 未通過，不能用物件提示判斷可否通行。

**安裝前**　此 ZIP 是未簽署 App，不能直接安裝。先核對實機現有版本及 build、Team、Bundle ID、Keychain 存取群組和授權的 provisioning profile。確認可用備份和舊路線讀取方案，本機金鑰綁定裝置，單獨複製密文或備份未必可還原。不要刪 App 或清資料。另獲安裝確認後才可用相同來源、版本和設定在 Xcode 簽署。

<a name="g2"></a>

<a name="g2-field"></a>

**G2 · 使用者集中試用同一版本**

經確認後在 iPhone 15 Pro Max 胸前直向正放測試。使用可重訪的兩層場地及一組升降機，由同行者陪同。記錄版本、iOS、場地和協助次數。無視障人士參與時只列工程測試。

**場地準備**　同行者從「路線導航 → 錄製路線及管理」錄商場，在入口起點的「更多操作 → 連接戶外入口」核實座標和無梯級狀態。錄分叉及店門，到升降機候梯點記錄組別並保存。補錄目的層出口起點，核實固定樓層牌全文和面向，配對同一組升降機，錄至店門後覆核儲存。出發前核對樓層、入口、通道是否開放，分開記錄首次授權。一般使用者從「路線導航 → 搜尋目的地」選已錄店舖。

- [ ] **先走正常行程**　選店、開始導航後保持預設辨識。到入口不操作手機，自動接續並聽到正確室內指引。任何必須按鍵、重選或同行者代為切換均記為接續未通過。
- [ ] **另測個人偏好**　主動關掉物件辨識，確認仍能自動接續，再選另一店及重開 App 仍保持關閉。手動開回後再試。只靜音時導航仍然播報。
- [ ] 同行者錄兩店、重開後換人找店。另做相機壓力測試，關開辨識 10 輪，定位和預覽不重啟，目的地不變。
- [ ] 記錄實際模型版本及 [G1.7-F9](#g17-f) 狀態。必測 A 的物件方位、誤報與漏報，以及 B 的延遲、掉幀與定位干擾。啟用雙模型時另測發熱、耗電、行人與單車播報、降頻及回退，重跑受影響的回歸和全程實走。
- [ ] 同層、戶外重行及室內外辨識開關均通過回歸。
- [ ] 同一跨層路線完成三次，至少一次由戶外接續，途中毋須重選店。
- [ ] 錯層、錯出口、反向、失位及遮鏡均不發錯誤方向，能重試或結束。
- [ ] 粵語及英文、VoiceOver 開關均驗證重聽、暫停、求助、恢復及結束。取消求助仍暫停，手動繼續要重新定位。用測試聯絡人，不實際撥號。
- [ ] 同一版本抽測首頁辨識、熟路重行、閱讀及設定。用 VoiceOver 記錄取得結果及返回所需的滑動、啟動操作、重聽與人工協助，指出可省去的步驟。首次授權與日常操作分開記錄。
- [ ] 測失位、轉向、預告和物件同時出現。只讀有效提示，不搶焦點。網絡中斷或資源不足時說明受影響功能，保留可用的本機操作。
- [ ] 分別記錄錯轉、漏報、預告時機、失位恢復時間、途中觸屏及人工協助次數和原因。正常行程以核對後到店前不必觸屏為目標。仍有錯轉或錯層引導時不可驗收。

**G2 紀錄**　待補裝機版本、裝置、實走結果及證據。

[真機證據範圍](RESEARCH.md#media)

</details>

<a name="later"></a>

## 首月以外的產品範圍

<details>
<summary>後續能力及驗證方式 · 不計入首月完成度</summary>

| 能力 | 需要驗證的情境 |
| --- | --- |
| [完整商場導航](PRODUCT.md#indoor) | 萬寧出發到百佳、洗手間跨層到餐廳。覆蓋位置先自動定位，不確定才選起點。途中改店或避開封路只使用已核對方向，缺出口要解釋，不能猜路。 |
| [混合式錄路](PRODUCT.md#record) | 同一路線比較手動、自動選圖及混合方式。換人重行，比較錯轉、漏報、失位、觸屏和介入。自動候選需覆核，保留手動補錄。 |
| [相機問答及閱讀](PRODUCT.md#reading) | 保留現有入口及本機原文。追問舊相與重新取景分開，查價有原文依據。長篇閱讀先確認暫停，退出可保持暫停，繼續前須重新定位。 |
| [偏好、回饋與路網分享](PRODUCT.md#data) | 私人資料與共用段分開。分析、訓練及分享逐項同意。用另一裝置核對版本、現場入口、封路、更新與撤回。 |
| [距離與未知障礙](PRODUCT.md#camera) | 另測懸掛物、地面貨物及空景。無可靠資料不報米數，未偵測到物件不可當安全通行依據。 |

現有閱讀、問答或設定若受共用相機改動影響，當輪即做回歸。表內新增能力不阻塞首月主線。

</details>

## G1.5　全 App UI 及使用體驗整合

只在 `g1-dot` 實作。使用者最新書面要求優先，兩份 PDF 作視覺和互動參考；原型跳轉列、模擬控制及示範資料不得加入正式 App。保留目前模型、有效功能、G1 安全閘及原資料；本輪不安裝、部署或合併。

| 階段 | UI-0 核對發現／後續完成條件 |
| --- | --- |
| UI-0 · 基線及差距 | 已核對基準 `367701b`、四份主文件、5 頁設計概覽及 255 頁示範原型。檢查首頁入口、導航及恢復控制、相機與語音狀態、錄路與閱讀資料、現有自動化測例。 |
| UI-1 · 設計系統 | 現有顏色同 PDF 不完全相同，且主要入口仍多用長形掣。統一色票、語義、尺寸、字體縮放、共用操作／狀態／快捷欄／管理布局。 |
| UI-2 · 相機及語音 | 即時辨識、戶外步行、熟路重行、室內帶路布局分散；戶外及室內有固定 220 高度預覽。沿用 CameraCoordinator 及室內共用影格，將可用真實場景與問答接上共用畫面；不得增加另一套相機、未經同意上傳或以 AI 判方向。 |
| UI-3 · 首頁及搜尋 | 保留三主入口；相簿快捷搬入 UI-6 相機而非刪除選相能力。整合戶外／室內收藏、最近及選店，重行同搜尋可達。現有「只到入口／已錄到店／戶外」區分保留。 |
| UI-4 · 導航及恢復 | 保留已驗證自動交接、出𨋢核對及撤銷舊方向。先檢查能否安全從任意已覆蓋點辨識，唔得保留已知起點；低頻操作入更多，本次避開不永久寫路網。 |
| UI-5 · 錄路及管理 | 室內手動錄路含接近與地標分步；戶外保存同覆核已分開。集中入口、管理及草稿；現有有向共用路段、備份和相容讀取不可退化。 |
| UI-6 · 智能閱讀及設定 | 現有 iOS 自動原生拍攝／VoiceOver 語音取景、選相和閱讀結果已存在；需喺實際相機流程直達相簿，同時保留本機原文優先、補光能力、同相追問和原有限制。 |
| UI-7 · 整合交付 | 依序完成以上後，再做全套回歸、真實 Flutter 渲染截圖對稿、未簽署 iOS 建置及 G2 待驗清單。階段 F 候選模型比較保持獨立受阻。 |

**UI-0 基線驗證**　Flutter 靜態分析零問題，完整 Flutter 測試 857 通過、8 項預設跳過、0 失敗。呢組係原版本基準，唔係 G1.5 功能已完成。未跑真機或部署。

**UI-1 共用設計系統**　已採用指定五色及可重用圓形操作（132／88／68／52pt）、圖示與單一語義標籤、導航狀態卡、相機浮層、目的地快捷欄和管理版件。相機布局收現有預覽和操作回呼，不握硬件。細屏或大字轉用可捲動布局。新增六項元件測試，包括色彩對比、雙語標籤、直接側掣、操作尺寸及快捷欄；靜態分析零問題；全套 863 通過、8 項按預設跳過、0 失敗。實際攝影、問答、導覽及資料接線從 UI-2 按序進行，暫未計為完成。

**UI-7 之後 · 補充真機測試準備**　完成原訂 UI-0 至 UI-7 後，另驗所有入口、權限拒絕、失網、失位和恢復；按 A–E 列已實作可真測／需設定／部分完成／未開發／只真機可驗。逐一核對指定七個功能開關、Firebase／Google 登入／App Check／Cloud Functions／AI 權限和費用、現有配置及 OCR 優先。整理單一 iPhone 15 Pro Max 候選及缺項；不盲開 flags、不提交秘密、不觸發付費請求、不部署、不安裝或覆蓋資料。

**UI-2 共用相機及語音**　即時辨識、戶外步行、熟路重行及室內帶路採用同一相機版型，保留原生相機使用權及定位安全閘。接上同一套即時詢問及選擇式場景描述；場景限使用者確認後才可使用，室內沿用路線相機影格，無新相機擁有者。更多操作收納低頻設定；仍可從固定操作欄重聽／暫停。靜態分析零問題，完整 Flutter 865 通過、8 項預設跳過；另外開啟場景的專項測試 60 通過，使用替身服務，無付費要求。未簽署 iOS Debug 成功編譯；未裝機。VoiceOver 實機焦點和場景穩定性留待集中驗收。

**UI-3 首頁及搜尋**　首頁只保留三個圓形主操作及右上設定；相簿不再另佔首頁，閱讀的選相仍可用，直接在相機內選相按計劃在 UI-6 實作。路線導航分兩個日常入口及一個錄製／管理入口。搜尋保留文字、語音、地圖及已連接店舖，並提供已錄戶外路線重行。室內可跨已錄商場按商場、店名、別名或舖號搜尋。兩邊共用最多三個「收藏優先、最近其次」去重快捷圈，更多收在清單，室內標籤附商場及樓層。店舖快捷只保存本機 ID，不保存 GPS 行跡；選擇時重讀有效路網到確認。中英文雙倍字體導航入口、店舖快捷欄及自動接續已回歸；靜態分析零問題、Flutter 866 通過、8 個預設跳過。未裝機。

**UI-4 導航操作及恢復**　保留已核對入口零額外操作接續，以及跨樓層、出口與方向證據不足停止播報。獨立室內仍選已錄且可達的起點，再由相機核對位置及面向：現有定位候選建基於所選起點同路線，未有可靠跨任意起點證據，故無移除安全核對。低頻操作放更多；「只限今次」避開不寫入路網，永久封路或重開只在定向路段管理按現場核實確認。戶外、室內、重行可先安全暫停再開智能閱讀，保留目的地、返回不自動播方向，重新定位才可繼續。確認完成後返回首頁。新增相機未停不開閱讀及避路不寫磁碟的測試；保留同層及跨層零額外操作、入口及失位安全回歸，另驗完成停相機。Flutter 868 通過、8 個預設跳過，靜態分析零問題。未做真機。

**UI-5 錄路及管理**　集中錄／補室內外、已錄路線、商場路網、樓層升降機及草稿，日常已錄戶外入口只揀可重行版本。保留戶外實時 GPS 地圖、距離時間、文字／錄音路標網格、暫停撤銷同先覆核後保存；恢復草稿在最後可信點核對兩次全新 GPS，續錄另存保留原稿，已存在嘅缺口唔會補寫或當完整行程。室內實相機使用圓形快門，繼續手動分開接近、地標／分叉、方向、店門核對，保留共用有向段、升降機、補錄店舖與店招。不加入普通 YOLO 或自動選相。靜態分析零問題；Flutter 869 通過、8 個預設跳過。測試含錄路、共用段同續錄安全；物理 GPS 同拍攝待真機。未裝機。

**UI-6 智能閱讀及設定**　首頁撳閱讀直接入 iOS 拍攝；左相簿、中快門及右補光。由相機直接揀相，無需先手動取消；交接先確認原相機停止。取消相簿以原請求重開相機。VoiceOver 保留語音取景。首先顯示本機 OCR 原文及朗讀／停止，仍可搜尋、查看原文，保留同相問答、分段、菜單及價格證據。設定整理語音、辨識、帳戶／緊急聯絡人、教學、私隱、本機資料及回饋。Flutter 871 通過、8 個預設跳過，靜態分析零問題；iOS 原生 3 項模擬器測試無失敗，未簽署 Debug 成功。真機補光、選相及取景留 G2；未裝機、未發付費請求。

### UI-7　設計逐頁對照與工程驗收

以五頁設計總覽的實際畫面分組，對照 255 頁示範原型所屬流程與真實 Flutter 渲染。截圖用測試固定路網、相機替身、GPS 測試事件及 OCR 文字，並非真機相機影像或定位證據；正式 App 沒有加入任何示範資料。

| 設計總覽 | Flutter 畫面與修正 | 保留差異及理由 |
|---|---|---|
| 01 日常入口與目的地 | 首頁改為置中最大藍色辨識、下方綠色導航及黃色閱讀，並在細屏或大字改用單欄。導航入口、管理、搜尋、室內搜尋及到店確認均對照。 | 搜尋保留明文安全提醒，開始在詳情之前；詳情按需展開，避免 VoiceOver 先經過整張清單。教學在設定。 |
| 02 戶外與室內錄路 | 管理內到戶外錄路，狀態及 GPS 起步提示；室內畫面有圓形快門及明確「記錄接近位置」，和真正分叉分開。 | 測試不載入 Apple 地圖或原生相機畫格；不能當成真機地圖／取景驗證。保留草稿續錄及核對。 |
| 03 跨樓層及路線管理 | 核對錄分叉、店門、共用路段及重開後兩個目的地的整合流程；樓層及升降機入口不另做樣板路網。 | 定向路段不能推斷可逆；圖中分店、樓層及升降機只係示意，不硬編碼入產品。 |
| 04 智能閱讀及設定 | 本機 OCR 原文和朗讀先提供；設定及原有語義、字體與語言有測例；原生相機相簿／快門／補光覆蓋回歸。 | 不會在 Flutter 截圖偽造原生相機。AI 同相追問依賴實際環境配置；離線仍可讀原文。 |
| 05 由街上帶到店門 | 已覆核選店、開始、路線接續、共用導引控制、同層及一次升降機接續。到達畫面改為獨立確認：綠色勾號只作視覺提示，VoiceOver 讀原本到達文字；突出「完成導航」，「再確認入口」另列，移除到達後無關嘅暫停、問答、辨識同下一步。 | 不喺未知位置猜方向、不要求額外切換、不用測試替身當實地通過。重檢及相機停止安全邏輯仍保留。 |

UI-7 不更換模型，階段 F 比較不在此輪。真機待驗：相機權限、鏡頭交接及發熱；VoiceOver 真實焦點及提示時序；商場同層和兩間店共用同一升降機；GPS／失網／失位恢復；OCR 取景、相簿／補光、同相追問及實際雲端授權；舊資料相容與重開後偏好。未安裝、未部署、未用付費服務。

**UI-7 工程結果**　Flutter 靜態分析無問題；完整回歸 871 通過、8 個依預設場景旗標跳過、0 失敗。5 個 iPhone 15 Pro Max 模擬尺寸導航取圖測例及 3 個首頁／辨識／設定取圖測例通過。iOS RunnerTests 71 通過、0 失敗（原生程式在 UI-7 視覺修正後無變）；未簽署 iOS Release 約 75 MB 建置成功。Flutter 列出 flutter_tts 尚未支援 Swift Package Manager 的遷移警告，未阻礙建置。這是工程驗證，不能替代真機 VoiceOver 或實地驗收。

### G1.5 補充：iPhone 15 Pro Max 集中測試準備

基於 UI-7 程式提交 `d774033`。分類反映現有實作及測試條件，不是安裝或正式安全驗收。雲端服務狀態只作 repo、既有本機設定格式與離線測例核對，未啟用、未部署、未向服務送真照片或付費查詢。

| 類別 | 正式入口／功能 | 事前確認及真機留項 |
| --- | --- | --- |
| A 已實作，可安排真機 | 首頁 → 即時物件辨識、左中右及開關；本機固定問答、文字後備；導覽期間鏡頭辨識及各自語音優先次序 | 保留現用模型；模型可跑不代表路上偵測率足夠。實測權限、佩戴方向、物件誤報、導航提示不被壓過。 |
| A | 路線導航 → 搜尋目的地／地圖 → 戶外步行；收藏、最近；錄製及管理 → 戶外錄路、路標／錄音／備註、草稿、保存及重行 | iOS 使用 Apple MapKit 和位置服務，不依賴 Firebase 或 Android Google Routes；搜尋／算路需要可用網絡。失網／GPS 降級不可當成到達；核對復位、暫停及兩筆新 GPS 後續錄。 |
| A | 路線導航 → 室內導航（已錄可達起點）→ 同層；錄製及管理 → 室內錄路、分叉、店門、補錄、樓層及升降機、封路管理 | 有向路網及草稿不作隱式回程。需要陪同者先錄路；核對雙路線共段、草稿重開、位置／面向不明時停提示。 |
| A | AI 智能閱讀 → 原生拍攝／語音取景／相簿／補光 → 本機 OCR、朗讀、搜尋、分段與本機餐牌解析；語言、語速、辨識偏好、教學及本機資料設定 | 鏡頭拒絕可走相簿或重試，部分相片質素不足只讀原文，不猜價格。離線本機原文仍可用。 |
| B 已有實作，需配置 | Google 登入、帳戶與緊急聯絡人、私有照片同意及回饋流程；場景描述 `describeScene` | iOS OAuth、Google provider、真機 DeviceCheck、規則、可信部署版本同上限待核實。不能以舊 App 可用或函式名稱存在作完成證據。 |
| C 部分完成 | AI 理解物件問題、AI 餐牌分析／追問及相片閱讀追問 | 客戶端已接合，但本 repo 冇 `interpretRecognitionQuestion` 同 `analyzeMenu` 服務出口；後者多 schema 由同一 callable 處理。其他版本雲端可能已部署，不等於呢個版本已證實相容。確認部署來源、schema、上限前不開。 |
| C | 自動戶外接室內、一次升降機跨層、方向未知時恢復；已知起點定位 | 模擬同層及跨一次升降機通過。未支持任意位置可靠開導航；入口或樓層／面向不確定便暫停。較早兩版本模擬報告的轉彎停滯、入口前過早暫停、衝突樓層 OCR、入口-only 仍見接續選項，均要用目前提交逐個重驗，不能由此次 UI 測試推定全部已解。 |
| D 未作正式能力 | 自動室內錄路選圖、商場路網分享、未知障礙警報、可靠行走 LiDAR 距離、多次轉層；階段 F 新模型正式比較及替換 | 手動錄路照用；研究／診斷入口不作正式交付，唔阻塞 UI 測試。 |
| E 只可真機驗證 | 真 VoiceOver 焦點順序／粵語清晰度、相機及補光／相簿／實物 OCR、定位與感測器真權限、Apple 地圖覆蓋與路線、發熱耗電、掉幀及時間 | 用一個安全受控場地，以陪同及平常助行工具實走 G/F → 同一升降機 → 3/F 兩間店；再驗失網、停步、相似出口及重啟，出錯不猜方向／不誤報到達。 |

| 開關 | 候選值 | 判斷及依賴 |
| --- | --- | --- |
| `SCENE_DESCRIPTION_ENABLED` | false | 本 repo 有 `describeScene`，需相機在用、用戶選擇、Google 帳戶、DeviceCheck、asia-east2 函式、Secret Manager 中供應商 secret、服務啟用及試用限額。 |
| `QUESTION_AI_ENABLED` | false | 本機固定問答保留；`interpretRecognitionQuestion` 不見本 repo 服務端導出，待核實部署版本。 |
| `MENU_AI_ENABLED` | false | 保留本機 OCR／可核對分析；`analyzeMenu` 待核實，未驗 schema 或配額。 |
| `MENU_QUESTION_AI_ENABLED` | false | 要先有 MENU_AI、已簽入及分析／問答服務；不單獨開。 |
| `READING_AI_ENABLED` | false | 普通 OCR-first 不依賴它；後端已授權且同相 schema 可用後才另開。 |
| `FIREBASE_ENABLED` | false | 舊本機設定檔格式可對齊：必需欄位存在、Bundle ID 匹配、URL scheme 與 iOS Client ID 相符；隔離候選無私密註冊設定或登入驗收。 |
| `PHOTO_ONLY_READING_TRIAL` | false | 旧 trial JSON 會開相片模式及多項雲端功能；不沿用。相片模式會繞過本機 OCR-first。相關 FULL／DETAIL 試用及 APP_CHECK_DEBUG 亦關閉。 |

- **服務與費用：** 配置範本、舊本機忽略檔同 repo 無部署證明。Release 使用 Apple DeviceCheck，不可用 debug token 代替。Scene 見伺服器 Google identity、App Check、白名單、每日／試用計數、預留 micro-USD 額度及不自動重試；程式有控制，不代表已部署上限、Google Cloud 帳單或 AI 供應商餘額已確認。規則及限額未取得實際唯讀證據，保持關閉。Cloud secret／API 私鑰、Provisioning、App Check token 不提交 Git。
- **入口異常複檢：** 工程回歸涵蓋相機／語音拒絕、掉流後可重試、精確位置降級、錄路暫停／草稿和續錄、安全位置與面向核對、重開資料、OCR 離線及同相問答替身；不以測試替身代替權限、授權、後端或行人路的實測。步行搜尋依賴地圖服務，無網路時唔保證重新算路。
- **集中候選：** 只做一個 `1.12.4 (38)` 未簽署 iOS Release，保留 `hk.pathguide.pathguide` 原 Bundle ID 所有條件齊備的本機能力；無自動登入、上傳或 AI 請求，未安裝。沿用相同 Bundle ID，日後簽署安裝有更新現有 App 風險，必須先由 Darr 確認並備份／選定裝機方式。
- **實際裝機先欠：** Darr 確認測試及是否更新舊 App、備份路線與資料、Mac/Xcode 可用同 iPhone 15 Pro Max 連線信任及 Developer Mode、對應 Team 與開發簽署／provisioning、商場合法可測路線與 2 個店目的地。若要額外測雲端，再用私密方式配置或核對既有 Firebase iOS public client 設定、Google OAuth、DeviceCheck、部署函式及相容 schema、各項成本上限與測試帳號；唔好喺聊天／GitHub 貼密鑰。現階段毋須安裝、部署、覆蓋或刪除資料。

**候選已建置及封存**　arm64 Release，1.12.4（38），`hk.pathguide.pathguide`，未簽署。核對七個確切編譯開關均為 false，配置無指定服務憑證，包內無 GoogleService-Info.plist 或 provisioning profile。壓縮包完整性通過；SHA-256：`722dff405a0b4f51bacb43d7c442573f12357f41d37137a6e32adf7c85b018bd`。使用替身、Firebase 關閉的場景專項 59 通過；本機 iOS Firebase 設定產生器 1 個單元測試通過。額外提交只增加此記錄，候選程式仍以 UI-7 `d774033` 為基準。

## G1.6　導航可靠性修正

按[主控 Build 38 獨立驗收](https://chatgpt.com/c/6b262e8b-933c-83ea-b812-96bc9ce51b72?messageId=6a48c08b-d34d-599a-8970-854e6ac41bfc)修正。保留 Build 38 及其原有紀錄，不重做 UI、不更換模型、不變更 OCR 優先或雲端開關。

| 驗收發現 | 修正及已跑模擬 |
| --- | --- |
| 戶外距入口 23 米已停指路；最後彎未行到已報接近目的地。 | 未完成最後一個導航轉向，不可進入接近／核對狀態。已連接及只到入口路線需要兩個新鮮定位樣本，路程剩餘與到已錄入口直線距離均不超過 12 米，樣本定位誤差不超過 10 米。位置只是核對的啟動條件，仍須實際認到入口和面向，才結束戶外行程並確認室內接續。200 米合成路線在剩 23 米維持導航；兩個近入口樣本才進相機核對。另驗最後彎距目的地 15 米的情境。 |
| 升降機出口 OCR 同時見目標與其他樓層仍指路。 | 解析獨立常見樓層記號與別名（如 L6、G/F、相同行帶頓號的 L7、L6），不再只找路網登記名稱。衝突清掉本次出口候選，不播轉向；保留兩幀、出𨋢地標、面向及靜止證據。 |
| 只到入口仍提供室內接續，英文完成掣出中文。 | 明確只到入口行程在抵達、語音、結束視窗均不能提供室內接續。保留普通地圖目的地的手動接續、有效連接店舖的自動接續。英文完成為 Finish navigation，長標籤在共用相機標頭換行，不遮擋按鈕。 |
| 轉彎後仍說「0 米後轉」。 | 保留原本雙樣本門檻；額外允許兩個新鮮、貼合新路段、精度較佳而且繼續前進的樣本（例如轉後約 3 米及 6 米），確認後不再重播已完成轉向，保留路段注意事項。單次、倒退或低質定位不算確認。 |

靜態分析零問題；全套 Flutter 872 通過、8 組場景旗標預設跳過、0 失敗。五個 G1.6 精選情境另跑通過，已渲染 430×932 英文只到入口完成視窗，以及保留同層和跨層零額外操作的測試情境。12 米及定位精度均屬工程門檻，唔係實際入口精度保證。G2 用陪同者先驗最後轉彎、窄街／高樓 GPS 和入口接續，再驗同層及同一部升降機去兩間舖、錯層與 VoiceOver。未簽署候選不等於已裝機或真機通過。

**候選 Build 39**　iOS 原生模擬器 71 通過、0 失敗。iPhone 15 Pro Max 集中測試用 1.12.4（39）arm64 未簽署 Release 成功，Bundle ID 仍為 `hk.pathguide.pathguide`；明確關閉與 Build 38 相同七個開關，未加入服務憑證或配置檔、未部署、未付費請求、未裝機。ZIP 完整性通過；SHA-256 `0dd786b67a6228d2efdec5a29462688b9d44113c906560702d3074d427c5768a`。安裝前沿用 G1.5 的備份、同 Bundle ID 更新確認及 Xcode 簽署要求。

### G1.6 後續　首頁及導航視覺對稿

按使用者確認的同一份 `PathGuide_UI.pdf` 第 1、2、12、14 頁，只調整首頁、路線導航入口和共用室內／戶外導航畫面。Build 39 保留，不改定位、入口／樓層核對門檻、相機租用、語音優先次序、動作回呼或雲端設定。

- 430 × 932 测試畫面量度：首頁辨識／導航與閱讀圓掣為 156／136，圓心約位於畫面 33%／67%，PDF 約 34%／68%。保留藍、綠、黃，補回品牌組、眼睛取景框、圓底設定和現有「使用教學」入口。小屏與 2× 文字改用可捲動排列，不將比例硬套落細尺寸。
- 導航入口按稿置中直排，藍色搜尋、綠色室內、各有副標，管理在下方分隔。室內外帶路共用較大頁標題、目的地、實況方向卡、靠內兩側控制和底部三操作。方向圖示只顯示同現有提示相符的方向；求助紅圓沿用真實求助流程。場景功能未配置或不可用時仍灰色禁用，不假裝可用。
- 留用原有完整 VoiceOver 操作名稱、定位誤差及復位資訊；真實相機預覽不換成 PDF 插畫。比對圖用測試路線同相機替身，中央黑色不代表 App 真機黑屏；PDF 裏面嘅示意操作列／手機外框不是 App 控制。實地對比真機焦點、相機及閱讀仍屬後續驗收。

靜態分析零問題；Flutter 876 通過／8 項按預設旗標跳過／0 失敗，含 430×932 比例與按鈕次序、中英文 320×568 兩倍字測例、既有 G1.6 接續及 SOS 回歸。iOS 原生模擬器 71 通過、0 失敗。獨立未簽署候選 `1.12.4 (40)`、arm64、原 Bundle ID，七個開關仍關閉，無服務憑證及簽署設定入包。ZIP SHA-256：`4e5e67622cec8baae71fb0c2ecf4408a3714e33c8384e0121eb7ea041ce9f15d`。未裝機、未部署、未產生付費 AI 請求。

### G1.6 後續　舊版 AI 服務核對及安全恢復

2026-12-22，依 Darr 指示核對舊 App 私密本機配置、服務端原始碼與實際 Firebase Console（唯讀），保留 Build 40 及所有 G1.6/UI 邏輯。

- 舊版私密 iOS 公用 client 配置欄位齊全，Firebase 專案 PathGuide-Dev、Bundle ID 和 Google OAuth callback 與此版本相符。Firebase Console 確認 Google provider Enabled。
- Firebase Functions Dashboard 確認三個 v2 callable `describeScene`、`interpretRecognitionQuestion`、`analyzeMenu` 已部署於 asia-east2；24 小時請求均為 0。舊 repo 確有分開的條件部署入口及問答／餐牌實作，新 repo 未包含該兩項服務端來源。不可因部署名稱存在假定版本完全相同；例如 Dashboard 的 analyzeMenu timeout 40 秒，舊 checkout 的程式入口 75 秒，長問答供應商 timeout 60 秒，需另核對部署來源、schema 與實際服務。
- **阻擋 AI 真正恢復：** Firebase App Check 的 iOS Bundle ID hk.pathguide.pathguide 顯示 Not registered。Release 只允許 Apple DeviceCheck，而不是舊 Profile 的 debug provider/token；故未啟用五個付費／雲端 AI flags。另需核實每項實際部署 UID 白名單、許可有效期、request/預算上限及 Secret Manager 綁定是否相容；舊程式有閘，但未確認實際值。不要貼秘密、不要偷偷部署或改權限。
- 保留 OCR-first，`PHOTO_ONLY_READING_TRIAL=false`、photo detail/full trial、`APP_CHECK_DEBUG=false`。不得直接套用舊 scene.ios-trial 配置。本機辨識、固定問答及普通 OCR 按原樣。
- 準備單獨 Firebase-only 未簽署候選：只開 `FIREBASE_ENABLED=true`，使用同一專案已有公用 iOS client 配置及回呼；其餘指定六個旗標保持 false。私密本機設定不提交，不帶舊 debug token 或供應商密鑰，不同於已恢復 AI。真機 Google 登入、DeviceCheck token、雲端功能和帳戶資料行為尚待驗證。未安裝、未部署、未向 AI 按量服務發請求。

**Build 41 Firebase-only 工程候選（程式仍為 0cac8a0）**　靜態分析零問題；開 FIREBASE_ENABLED 但不載入真實 client 配置的完整 Flutter 回歸 876 通過、8 預設場景旗標跳過、0 失敗；場景旗標替身另測 59 通過。未重跑原生模擬器（本輪無原生程式修改）。使用已核對公用 client 配置建置 arm64 1.12.4（41）未簽署 iOS Release 75.4 MB；Bundle ID、Google callback、七旗標、無 debug token 及 ZIP 完整性均核對；SHA-256：`f5262ee1fdede59328d022fec76cc165bcfb85b78f2e1febdfcb8998dbf6cddb`。App Check 尚未註冊，保留 AI 關閉；不能把此包稱為 AI 已可用。

### DeviceCheck restoration: recovery regression (2026-12-22)

- Apple Developer authentication / DeviceCheck key availability still requires the owner's signed-in portal access. iOS App Check registration has not been changed. Build 41 remains Firebase-only.
- A transient false attestation result is no longer retained indefinitely. Concurrent starts share one attempt; a successful result is retained, while failure permits a subsequent caller to retry after a three-second cooldown. No background retries or automatic callable/image requests.
- Verified offline-to-online fixture (no upload before attestation success), concurrent failure, cancellation and account switching: 13 focused tests passed. Firebase-enabled full Flutter regression: 878 passed, 8 default feature skips, no failures; analyzer clean. No device token, paid service call, backend deployment or phone install.
