# PathGuide V2 技術架構

[產品定義](PRODUCT.md) · [開發與驗收](DEVELOPMENT.md) · [研究證據](RESEARCH.md)

[產品定義](PRODUCT.md)說明使用者要完成的任務。**V2 延續現有 Flutter／iOS App，逐步重構。** 下圖描述目標分工。現況及證據另列，開發進度以[驗收清單](DEVELOPMENT.md)為準。

## 1　誰決定下一步

**Dart 管理行程，Swift 管理相機與影像分析。** [首頁](PRODUCT.md#home)保留即時辨識、路線導航、AI 智能閱讀三個入口及設定。日常導航與錄路管理分開，毋須選帳戶角色。行程保存最終目的地、當前路段、定位有效性和暫停原因。只有導航能發出轉向。

```mermaid
flowchart TD
    UI["Flutter 介面 · Semantics"] -->|選店、暫停、開關辨識| Trip["Dart 行程控制"]
    Loc["Core Location"] -->|位置與精度| Out["戶外規劃或重行"]
    Out -->|進度、偏離、入口候選| Trip
    Graph["本機有向路網"] --> In["室內導航"]
    Vision["Swift 地標分析"] -->|位置證據| In
    In -->|路段與面向| Trip
    Trip -->|任務狀態| UI
    Trip -->|有效指令| Audio["Dart 語音協調"]
    Objects["Swift 物件辨識"] -->|類別與框| Filter["Dart 核對工作、方位、時效"]
    Filter -->|允許物件播報| Audio
    Audio --> Speech["系統 TTS · 配合 VoiceOver"]
```

介面支援繁中及英文，播報支援粵語及英文。[iOS 現有實作](app/ios/Runner/NavigationPlugin.swift)用 Core Location 定位，MapKit 的 `MKLocalSearch` 搜尋、`MKDirections` 規劃步行路線。先回歸現有服務。商場店舖、可達入口及已錄方向由本機路網核對，不能由地圖搜尋結果推定。

## 2　同一個鏡頭如何分配影格

**保留室內導航的獨立入口，統一相機預覽與影格來源。** A／B 前的研究原型中，室內帶路用路線相機比對地標，首頁物件辨識另行申請鏡頭。直接啟動第二套預覽可能中斷定位。整理時由現有帶路相機提供影格，辨識開關只控制物件分析和相關播報。見[原型相機衝突](RESEARCH.md#conflict)及 [B 階段驗收](DEVELOPMENT.md#stage-b)。

```mermaid
flowchart TD
    Task["Dart 按任務啟停所需功能"] --> Cam["Swift · AVFoundation 單一相機"]
    Cam --> View["共用直向預覽"]
    Cam --> Latest["最新影格"]
    Latest -->|錄路或室內定位| Mark["Apple Vision Feature Print 與 OCR"]
    Latest -->|已開啟辨識| Detect["YOLO · LiteRT 裝置端推理"]
    Mark -->|地標比對、文字| Evidence["Dart 路線資料與定位"]
    Detect -->|類別、信心分數、框| Filter["核對時效及左中右方位"]
```

- 獨立辨識毋須導航。室內帶路可同時取用兩項分析。同行者錄路不跑 YOLO。
- Swift 管理權限、方向及中斷。兩項分析各取最新影格，物件推理同時最多一項，忙時略過中間影格。持續分析不逐幀傳原圖到 Dart。
- 切換面板不重開鏡頭。最後一項相機工作結束才釋放。中斷時撤銷依賴畫面的結果並通知使用者，恢復後重新取證。

## 3　分開辨識偏好、相機運行及播報

[產品要求](PRODUCT.md#camera)是跨行程記住選擇。**匯入時差距**　[戶外導航](app/lib/navigation/navigation_page.dart)及[戶外重行](app/lib/outdoor_routes/outdoor_replay_page.dart)有頁面自己的 `_recognize`。[室內入口](app/lib/mall/mall_page.dart)取用交接值後重設為開啟。[設定](app/lib/settings/app_settings.dart)保存的 `objectSpeech` 控制物件播報，不能用來代替辨識偏好。

| 狀態 | 目標責任及生命週期 |
| --- | --- |
| 導航時辨識 | 沿用 AppSettings 保存一項本機偏好。未設定才預設開啟。戶外、重行、室內讀寫同一選擇，僅使用者明確切換時更新。交接只傳本次行程資料，不用過期快照覆蓋新選擇。 |
| 當前工作 | 依使用者選擇、任務、權限、前景和鏡頭可用性決定是否運行。規劃及選店不開鏡，獨立辨識和同行者錄路不改導航偏好。弱 GPS 撤銷戶外方向，不停用物件辨識。 |
| 物件播報 | 靜音撤銷待播物件，保留影像分析與導航。關辨識才停物件推理，室內地標比對繼續。重開只接收新結果。 |

<details>
<summary>GPS 波動、手動關閉與延遲結果</summary>

```mermaid
sequenceDiagram
    participant T as 行程控制
    participant C as 相機與辨識
    participant S as 語音協調
    T->>C: 啟用物件辨識
    T->>S: GPS 不穩，撤銷戶外方向
    C->>S: 繼續送出有效物件觀察
    T->>S: 重新核對位置後才送新方向
    T->>C: 使用者關閉辨識，停止推理
    T->>S: 撤銷這次辨識的待播結果
    C-->>S: 舊推理延遲返回
    S->>S: 工作 ID 已失效，丟棄
```

</details>

現時三個入口共用 AppSettings.navigationRecognition，只有未設定時才讀取一次性交接值，每次切換按次序寫入。辨識設定寫入失敗時保留本次選擇並告知未能保存，不誤報下次仍生效。

相機重啟更換相機 ID，重開辨識另發工作 ID。接收時核對 ID、影格序號、取景時間及方向。播報前再核對任務、路段及時效。失位、中斷和轉向優先，重聽只讀仍有效的內容。

[失位與恢復](PRODUCT.md#recovery)按原因處理。短暫失位可自動取新證據。主動暫停、求助或長篇閱讀後，須由使用者選擇繼續，再核對位置。取消求助、回前景或收到定位更新都不能解除主動暫停。結束即清除該行程回呼及語音，保留個人設定。

## 4　錄路如何形成可共用的路網

```mermaid
flowchart TD
    Entry["地下入口"] -->|共用走廊| Junction["分叉"]
    Junction -->|同層路段| Shop["地下藥房"]
    Junction --> Lift["地下候梯點"]
    Lift -->|同一組升降機，兩端已核對| Exit["目的層出口"]
    Exit --> Restaurant["另一層餐廳"]
```

**首月**　沿用 [MallRecording](app/lib/mall/mall_recording.dart)、[MallMap](app/lib/mall/mall_map.dart)、[MallStore](app/lib/mall/mall_store.dart) 及 [MallNavigation](app/lib/mall/mall_navigation.dart)。圖中位置是例子，實際資料決定可達性。

| 責任 | 規則 |
| --- | --- |
| 同行者錄路 | 手動確認起點面向、離開方向、分叉來向及出口、店門停靠位置和入口側。沿路參照有次序，接近畫面供預告，店招只輔助識別。新增與替換分開。 |
| 持久化 | 未連接、未核對或中斷的段保留為草稿，不加入可導航路網。共用段只錄一次，反向另核對。修改或刪除前列出受影響路線。 |
| 定位與規劃 | 同層路段保留樓層限制。升降機用獨立的有向接駁關係連接兩層，核對組別、候梯點、出口和面向。首版先選店，再列可達起點，核對成功才開始。 |

**首月研究基線（歷史限制）**　每段有一個 `approachViewId` 和一個 `endViewId`，重拍接近畫面會替換。先用已核對的中途地標分段驗證長走廊。若需單段多參照，加入有序資料及相容讀取測試，舊路網不可遺失。保留[64 張邊界](RESEARCH.md#capacity11)，擴容需同時驗證儲存、載入、候選比對及延遲。自動選圖只產生待覆核候選。

**首月研究基線（歷史實作）**　舊版 schema 10 缺少新增欄位時視為空。unfinished 只保留補錄起點與方向。lifts 將候梯路段與出口起點有向配對，未配對只存草稿。MallMap.itinerary 分別尋找兩段已核對同層路徑，首版最多接一次升降機。定位同時比較兩層候選，維持總上限 64。出𨋢須有兩張新鮮、靜止、方向一致的出口畫面及其中一次匹配已覆核樓層牌，遮擋或模糊時重新累積。步數不跨層推進。

**Build65 現有工程規格（真機尚待 G2）**　MallMap 已支援最多 128 幅參照（每層最多 64），每個有向路段最多兩幅較早的有序途中參照，仍需獨立接近及終點影像。MallItinerary 的有序 walk/lift legs 允許多次已錄升降機接續；舊單次升降機介面不作全程上限。跨版本及完整實地辨識仍按開發驗收。

**最終方案 C**　從任何已覆蓋且可核對的入口、店舖或設施出發。先嘗試定位，不確定才改選已知起點。按來向與已核對出口組合路段。改目的地或臨時封路時先撤銷舊方向，重新定位及規劃。本次避開不永久修改路網。詳見[完整商場導航](PRODUCT.md#indoor)。

## 5　一次選店如何接續至另一層

```mermaid
flowchart TD
    Shop["街上選店"] --> Link{"有可達店舖的入口？"}
    Link -->|有| Outside["戶外帶到指定入口"]
    Link -->|無| Limit["出發前說明覆蓋範圍，確認或退出"]
    Outside --> Start{"自動核對指定入口及面向成功？"}
    Direct["直接室內出發，選已錄起點"] --> Local{"起點及面向吻合？"}
    Local -->|是| Guide
    Local -->|否| Hold
    Start -->|是| Guide["自動沿已確認路段帶路"]
    Start -->|否| Hold["停播方向，保留目的地"]
    Guide -->|已核對店門| Done["提示到達"]
    Guide -->|到達候梯點| Lift["提示目的樓層，暫停步行方向"]
    Lift --> Check{"樓層、出口及面向吻合？"}
    Check -->|是| Next["啟用目的層路段"]
    Next --> Guide
    Check -->|否| Hold
    Hold --> Retry["先自動重試，仍失敗才提供操作"]
```

**入口連接**　同行者在已錄起點核對座標、面向及無梯級狀態。gates 以起點 ID 關聯，要求新鮮定位及回報誤差不大於 10 米，舊路網沒有連接時不猜座標。[本機搜尋](app/lib/mall/mall_destination.dart)逐一讀取已發佈版本，驗證媒體後只保留路網。按可達、入口無梯級、座標精度分級、已錄段數及 MapKit 步行距離排序。沒有量度室內米數，亦不能保證整條戶外路線無梯級。選店結果不以入口座標冒充已收藏店舖。

**實作交接**　有連接的行程由 NavigationPage 使用 MallCamera。辨識開啟時由戶外沿用該相機至 MallGuidancePage，關閉時到入口才啟用定位。接近後暫停戶外方向，重讀路網和封路狀態，採用兩幀互相獨立、無競爭匹配、靜止及左右布局吻合的畫面。匹配時從加密目錄核對版本與修訂，避免每幀讀取所有歷史影像。核對成功一次才結束戶外工作，取消返回暫停行程。

**自動接續條件**　行程保存最終店舖、途經入口及對應的已錄起點。接近預選入口只啟動核對。自動比對新鮮地標、面向及仍可到店的路段，吻合才一次性切換導航來源並播報室內下一步。毋須按確認、重選起點或重開辨識。GPS 精度下降或到達座標單獨不足以交接。

**相機與失敗處理**　核對入口使用室內定位所需的影格，獨立於 YOLO 開關。沿用使用者偏好，必要的相機使用權交接由 App 處理。核對期間停播過期方向，保留可恢復的戶外行程。短暫失配自動重試，持續失敗才提供調整、改起點或返回戶外。取消、暫停或結束後丟棄舊回呼。乘梯時不發步行方向，錯層或錯出口留在當前核對步驟。

<details>
<summary><b>其他功能如何配合行程</b> · 閱讀、問答、私隱與資料</summary>

- [場景描述及問答](PRODUCT.md#reading)用當前相機取樣，區分追問同一張與重新取景。智能閱讀保留獨立入口。需要獨佔取景或長篇朗讀時先確認暫停，完成後交還相機。AI 不決定樓層或轉向。
- [語音及旁白](PRODUCT.md#recovery)先處理失位及中斷，再處理有效轉向、預告及普通物件。收音和 VoiceOver 操作期間避免搶讀。偵測更新不移動焦點。
- [資料與授權](PRODUCT.md#data)分開本機路網、私人行程、聯絡人及回饋。雲端分析、訓練照片及路網分享各自授權。後續分享僅限已覆核版本，支援更新及撤回。

</details>

## 已匯入的 A／B

A 已在[戶外導航](app/lib/navigation/navigation_page.dart)分開行程與方向狀態。B 從[室內帶路](app/lib/mall/mall_guidance_page.dart)經 [RouteObjectFeed](app/lib/route_memory/route_observation_source.dart) 和 [RouteObjectTask](app/ios/Runner/RouteCameraPlugin.swift) 使用路線影格。連接店舖的行程共用路線相機，介面重建預覽時保留相機會話。獨立辨識、一般戶外、重行沿用 vision，閱讀沿用 menu，原生 CameraCoordinator 管理互斥和交還。

| 來源 | 重用決定 | V2 必須重跑的案例 |
| --- | --- | --- |
| A · `walkingTask`、`hasDirection` | 沿用行程與方向分開判斷的規則。核對現有行程狀態，保留手動關閉選擇 | GPS 精度在 26、5、26、5 米間變化，相機只開一次。弱定位停方向，辨識不中斷 |
| B · `RouteObjectTask`、`RouteObjectFeed` | 沿用最新影格、單次推理、工作 ID 和序號檢查。核對共用相機及事件介面 | 開關辨識 10 次，定位不重啟。慢推理不阻塞地標分析，舊回呼不生效 |
| B · `IOSObjectModel` | 沿用推理與相機分離的寫法。A／B 保留隨附模型。到 F 才測 YOLO26s，以 YOLO11s 對照。按匯出格式核對類別、座標及解碼，最終模型待真機比較 | 同一組左中右目標及空畫面核對框、方向、誤報和延遲 |
| A／B · 語音及測試 | 保留過期撤銷、導航優先及測試情境。按介面差異調整測試替身，VoiceOver 保護時間不照搬舊常數 | 轉向時收到物件結果、失位後重聽、結束後收到延遲結果，均不可播出失效提示 |

**階段 0**　從[已匯入基線](DEVELOPMENT.md#stage-0)重測。保留既有路線格式和使用者資料，不重建工程、不重套 A／B。每次改動重測受影響的行為。
