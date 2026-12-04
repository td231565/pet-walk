# Pet Walk v1 — 測試規格、實作計畫與執行 Checklist

> 本文件先依據 [architecture.html](file:///Users/richard/Documents/projects/practice/pet-walk/architecture.html) 中 `PRD`、`關係圖`、`架構` 三分頁定義測試驗收標準，再對應規劃並行實作步驟與勾選清單。
> 12 月場景已更新為晴天聖誕。現行效果與驗收方式見 [v1 Patch 第三批](v1-patch-plan.md#第三批--微調預設森林配色與晴天聖誕)。

---

## 一、Testing 測試規格與驗收案例

### 1. 單元測試（`PetWalkTests`，純邏輯與 Mock 驗證，不依賴實機感測器）

#### 1.1 `GrowthStageTests`（成長階段門檻邊界）
* `0`、`1500` → `.egg`（蛋）
* `1501`、`8000` → `.juvenile`（幼年期）
* `8001`、`19000` → `.youth`（青年期）
* `19001`、`34000` → `.prime`（壯年期）
* `34001`、`100000` → `.final`（完全期，不設上限）
* 進度條計算：各階段回傳正確 `currentInStage / stageSpan` 比例，`.final` 固定為滿進度。

#### 1.2 `HolidayThemeTests`（寫死節慶月份對照表 `HolidayTheme?`）
* 輸入節慶月份 `2, 4, 5, 6, 9, 10, 12` 皆回傳對應非 `nil` 的 `HolidayTheme`；輸入非節慶月份 `1, 3, 7, 8, 11` 皆回傳 `nil`（維持一般森林草地）。
* 驗證 `month == 12` 回傳聖誕節（`id == "christmas"`），並正確帶出層 A 色調參數、層 B 雙層下雪粒子設定、層 C 裝飾貼圖鍵值。
* 驗證不依賴農曆或特定年份日期（例如不同年份的 12/01 與 12/31 皆回傳同一主題）。

#### 1.3 `StepSyncCoordinatorTests`（使用 Mock `HealthKitStepService` + In-Memory `SwiftData`）
* **初始狀態**：v1 首次建立資料庫時，預設生成 1 筆 `PetRecord`（`id: UUID`、`breedId == "rabbit_mix"`、`species == "rabbit"`、`tierLevel == 0`、`accumulatedSteps == 0`、`slotType == "ground"`），且 `AppState.activePetId == rabbitRecord.id`、`AppState.totalLifetimeSteps == 0`。
* **首次授權基準點**：授權當下 `HealthKit` 今日已有 `4,200` 步 → `AppState.lastSyncedDaySteps` 初始化為 `4,200`；`rabbitRecord.accumulatedSteps` 與 `AppState.totalLifetimeSteps` 皆仍為 `0`。
* **同日正常增量**：今日步數升至 `4,850` → 同步後 `rabbitRecord.accumulatedSteps == 650`、`AppState.totalLifetimeSteps == 650`，`lastSyncedDaySteps == 4,850`。
* **防重算／防倒扣**：連續同步同一數值 `4,850` 或模擬異常回傳較小值 `4,800` → `delta == 0`，`rabbitRecord.accumulatedSteps` 與 `totalLifetimeSteps` 維持 `650`。
* **穿戴裝置（Apple Watch / Garmin 等）延遲補傳**：先前同步在 `4,850`，穿戴裝置稍後透過健康 App 補傳稍早時段的 `300` 步使今日總量跳至 `5,150` → 下次同步正確補進 `300` 步，`rabbitRecord` 與 `totalLifetimeSteps` 皆為 `950`。
* **跨日結算尾數**：`lastSyncedDateKey` 為昨日且 `lastSyncedDaySteps == 6,000`，昨日最終總步數為 `6,400`，今日目前為 `350` → 同步後結清昨日尾數 `400` ＋ 今日 `350` ＝ `+750` 同時記給原 `activePetId` 與 `totalLifetimeSteps`，`lastSyncedDateKey` 更新為今日且 `lastSyncedDaySteps == 350`。
* **切換寵物原子結算（預留多寵物驗證）**：測試環境額外寫入 1 筆 `cat_mix`（`catRecord`）；`rabbitRecord` 與 `totalLifetimeSteps` 目前皆為 `950`、今日已同步 `5,150`；切換至 `catRecord` 前今日步數已升至 `5,300` → 切換後 `rabbitRecord.accumulatedSteps` 先結算為 `1,100`、`totalLifetimeSteps == 1,100`，`activePetId` 變為 `catRecord.id`，`catRecord.accumulatedSteps` 為 `0`；之後再走 `200` 步（今日 `5,500`），`catRecord` 升為 `200`、`totalLifetimeSteps` 升為 `1,300`，`rabbitRecord` 維持 `1,100`。
* **完全期後持續累計**：`rabbitRecord.accumulatedSteps` 達 `34,001` 進入完全期後，再新增 `500` 步 → `rabbitRecord.accumulatedSteps == 34,501`、`totalLifetimeSteps` 同步 `+500`，兩者皆不封頂。

#### 1.4 `MotionStateServiceTests`（去抖動與動作狀態）
* 輸入連續模擬感測事件時，短時間瞬斷抖動不會立刻將 `.walk` 切回 `.idle`。
* 明確區分 `.idle`（待機）、`.walk`（走路）、`.run`（跑步）三種輸出狀態。

---

### 2. UI / `SpriteKit` 場景與實機驗收案例

* **隱私與權限檢查**：
  * 啟動與設定頁流程中，系統**絕不**跳出定位（GPS）、行事曆（`EventKit`）或通知（`UNUserNotificationCenter`）權限請求。
  * 設定頁僅顯示「每日目標步數」與「`HealthKit` / `CoreMotion` 授權管理（含跳轉系統設定）」。
* **第一屏 HUD 與互動**：
  * 頂部正確顯示今日總步數、當前寵物名稱／時期標籤與進度條。
  * 點擊切換寵物抽屜，顯示目前持有寵物（v1 為米克斯兔）與累計步數／階段，無取消跟隨入口，畫面切換與關閉無閃退。
* **`WalkScene` 動畫與視覺**：
  * 蛋階段（`0 ~ 1,500`）於主角身後滾動跟隨；幼年期以上使用拆件節點彈跳／擺動跟隨；預留空中槽位 2 與地面槽位 1 不重疊。
  * 切換 `idle / walk / run` 時，4 層視差背景捲動速度與主角／寵物動畫速率同步改變。
  * 同一月份內切換手機時間，背景光線維持一致。
  * 系統月份為 `12` 月時選用聖誕場景；跨月後依新月份切換。

---

## 二、實作計畫（測試驅動，程式與美術並行）

### Phase 0：Xcode 專案初始化與介面契約落地
1. 於 `/Users/richard/Documents/projects/practice/pet-walk/` 建立 iOS App 專案 `PetWalk`（最低支援 iOS 17，含 `SwiftData`、`SpriteKit`、`HealthKit`、`CoreMotion`）與 `PetWalkTests` 測試目標。
2. 開啟 HealthKit Capability，於 `Info.plist` 設定 `NSHealthShareUsageDescription` 與 `NSMotionUsageDescription`。
3. 於 `Assets.xcassets` 建立約定命名的佔位圖集（幾何色塊），固定程式與美術的檔名與錨點約定。

### Phase 1：核心邏輯實作 ＋ 最小美術樣本（雙軌並行）
* **Track A（程式核心與測試）**：
  1. 實作 `Models/`：`AppState`、`PetRecord`、`GrowthStage`、`HolidayTheme`。
  2. 實作 `Services/`：`HealthKitStepService`（含 Protocol 供測試注入）、`StepSyncCoordinator`、`MotionStateService`。
  3. 撰寫並跑通 `PetWalkTests` 全數單元測試（1.1 ～ 1.4）。
* **Track B（最小美術樣本，依 `protagonist_draft.png` 風格）**：
  1. 主角 7 拆件透明 PNG（`hero_hair_back`、`hero_leg_back`、`hero_arm_back`、`hero_torso_dress`、`hero_leg_front`、`hero_head_face`、`hero_arm_front`）。
  2. 米克斯兔蛋（`pet_rabbit_mix_egg`）與幼年期拆件（`pet_rabbit_mix_juvenile_*`）。
  3. 森林草地 3 層水平無縫循環背景（`bg_far`、`bg_mid`、`bg_fore`）與 12 月聖誕粒子／裝飾貼圖（`holiday_christmas_particle`、`holiday_christmas_prop_1`）。

### Phase 2：`SpriteKit` 場景建置與樣本替換驗收
1. 實作 `WalkScene`（固定插畫、共用近景捲動及節慶月份選擇）。
2. 實作 `CharacterRigNode`（7 拆件關節動畫）與 `PetRigNode`（槽位 1 蛋滾動／拆件動畫，預留槽位 2）。
3. 先以佔位圖驗證關節旋轉與視差速率，再將 Track B 最小美術樣本同名覆蓋進 `Assets.xcassets`，於實機確認無邊緣毛刺與關節露縫。

### Phase 3：`SwiftUI` 介面串接
1. 實作 `MainWalkView`（全螢幕 `SpriteView` ＋ 頂部 HUD ＋ 底部操作列）。
2. 實作 `PetPickerSheet`（寵物列表進度顯示、原子切換呼叫 `StepSyncCoordinator`，僅提供切換跟隨、不提供取消跟隨）。
3. 實作 `SettingsView`（每日目標步數調整、`HealthKit` / `CoreMotion` 授權狀態與跳轉系統設定）。

### Phase 4：剩餘美術補齊與實機總驗收
1. 依 Phase 2 驗收通過的規範，補齊 v1 米克斯兔其餘 3 階段（青年／壯年／完全）拆件（米克斯貓、米克斯狗於 v1 跑通後再依同規格補齊）。
2. 實機完成步行／跑步、跨日結算、切換寵物與 12 月節慶特效全流程驗收。

---

## 三、Checklist（執行勾選清單）

### 測試撰寫與驗證
- [ ] 建立 `PetWalkTests` 並撰寫 `GrowthStageTests` 通過邊界測試
- [ ] 撰寫 `HolidayThemeTests` 通過 7 個節慶月 / 5 個一般月（`nil`）與聖誕參數測試
- [ ] 撰寫 `StepSyncCoordinatorTests` 通過首次基準、增量、防重算、補傳、跨日與切換結算測試
- [ ] 撰寫 `MotionStateServiceTests` 通過狀態切換與去抖動測試

### 程式實作
- [ ] 建立 Xcode 專案與 `HealthKit` / `CoreMotion` 權限設定
- [ ] 完成 `Models/`（`AppState`、`PetRecord`、`GrowthStage`、`HolidayTheme`）
- [ ] 完成 `Services/`（`HealthKitStepService`、`StepSyncCoordinator`、`MotionStateService`）
- [ ] 完成 `Scene/`（`WalkScene`、`CharacterRigNode`、`PetRigNode`）與佔位圖動畫驗證
- [ ] 完成 `Views/`（`MainWalkView`、`PetPickerSheet`、`SettingsView`）

### 美術樣本與量產
- [ ] 產出並去背主角 7 拆件透明 PNG
- [ ] 產出米克斯兔蛋與幼年期拆件
- [ ] 產出森林背景 3 層無縫循環圖與 12 月聖誕粒子／裝飾貼圖
- [ ] 最小樣本實機視覺驗收通過（無白縫、無毛邊、捲動自然）
- [ ] 補齊 v1 米克斯兔其餘 3 期（青年／壯年／完全）拆件

### 實機最終驗收
- [ ] 確認無任何定位、行事曆、通知權限請求
- [ ] 實機走路／跑步時近景速度切換正常
- [ ] 實機切換寵物與步數保留／結算正確
- [ ] 12 月切換聖誕場景，光線由各自背景呈現
