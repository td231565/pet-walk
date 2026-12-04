# Pet Walk v1 Patch 調整計畫

規劃日期 2026-12-04。需求來源為 [架構文件的 v1 Patch](architecture.html#panel-roadmap)。本次追蹤五項調整，主角外觀暫緩。原始素材與後續變更可在 [版本圖集](art-gallery/index.html) 查看。

## 第一批 · 修正即時走路感應

- [ ] **確認中斷位置。** 在實機打開及關閉設定與寵物選擇，分別測試全程走路，以及在頁面開啟期間開始走路或停下。觀察 Core Motion 回呼、`currentState` 和 SpriteKit 動畫，確認訊號在哪一層中斷。偶發問題的根因待實機確認。
- [x] **補上返回散步畫面時的狀態更新。** 設定與寵物選擇關閉時，立即將已知動作狀態套用到場景，並在 App 處於前景時重新訂閱 Core Motion，以取得當前動作。`MotionStateService` 在建立新訂閱前停止舊訂閱，並忽略舊訂閱已排隊的回呼。App 回到前景時也會套用已知狀態。這條勾選代表程式已修改，實機驗收另列於下方。
- [ ] **實機驗收。** 連續開關兩個頁面，再測一次背景回前景。返回散步畫面即呈現目前已知的動作，後續走路、跑步與停步皆能反應，停步維持約 2 秒去抖動。

相關程式 [PetWalkApp.swift](PetWalk/App/PetWalkApp.swift)、[MainWalkView.swift](PetWalk/Views/MainWalkView.swift)、[MotionStateService.swift](PetWalk/Services/MotionStateService.swift)。

## 第二批 · 加入 App 主題與改善夜間可讀性

- [x] **加入 App 介面主題。** 設定提供「跟隨系統、淺色、深色」，預設跟隨系統。使用 `@AppStorage` 保存，並由 App 視窗統一套用外觀，使開啟中的設定頁同步換色。散步場景的光線依背景插畫固定呈現。
- [x] **改善夜間文字與圖示的對比。** 淺色採暖米白與苔綠，深色採深松綠與柔薄荷色。兩套配色涵蓋散步 HUD、底部按鈕、設定和寵物選擇。HUD 與底部按鈕的材質加入主題底色，以維持不同時段的可讀性。
- [x] **模擬器驗收。** 在 iOS 27 驗證三種主題切換、開啟中的設定頁跟著換色、重開 App 保留選擇，以及跟隨系統時切換 iOS 外觀。比對同一夜景的淺色與深色 HUD 和底部按鈕，確認步數、寵物資訊和圖示可辨識。

主題切回系統外觀的回歸測試通過。M5 套件另有 8 項既有案例在 iOS 27 測試環境未通過，失敗多涉及測試程式查找或操作介面元素。

相關程式 [AppAppearance.swift](PetWalk/Views/AppAppearance.swift)、[SettingsView.swift](PetWalk/Views/SettingsView.swift)、[PetWalkApp.swift](PetWalk/App/PetWalkApp.swift)、[MainWalkView.swift](PetWalk/Views/MainWalkView.swift)、[PetPickerSheet.swift](PetWalk/Views/PetPickerSheet.swift)。

## 第三批 · 微調預設森林配色與晴天聖誕

- [x] **微調預設森林配色。** 保留背景構圖與原有貼圖，讓白天天空的藍色更柔和，略提高中景草地、樹叢與前景的飽和度。
- [x] **採用晴天聖誕。** 12 月沿用晴空，停用雪花與雪堆。重用彩燈灌木，在步道旁隨中景捲動。
- [x] **原版場景驗收。** 在 iOS 模擬器並排比較同一時段的預設森林與晴天聖誕。已驗證入場可見彩燈灌木、跑步循環、黃昏和夜間的局部暖光，以及離開 12 月後清除裝飾。場景相關的 24 項測試通過。另有一項既有資產盤點測試在模擬器中回報找不到工作區檔案，已在工作區核對 34 組圖集與 PNG。

相關程式 [HolidayTheme.swift](PetWalk/Models/HolidayTheme.swift)、[WalkScene.swift](PetWalk/Scene/WalkScene.swift)。

## 預設森林插畫與近景

預設畫面使用已確認的直式森林插畫，並以步道落腳點為裁切基準。近景已選定保留細草、雛菊草叢、碎石與闊葉四組，縮減與循環測試留待程式實作。雪地聖誕村搭配的覆雪碎石、雪中枯草與薄雪松枝已收入第二版圖集，尚未套用到遊戲。


## 場景光線由插畫決定

- 遊戲依本機月份切換節慶。同一套背景在任何小時都維持相同光線。
- 美術規劃維持 1 張預設森林與 7 張節慶背景。每張依題材選擇光線，聖誕節與萬聖節可以是夜景，端午節可以是白天或正午。這些是插畫方向。
- 現行預設森林使用已採用的白天插畫。12 月仍使用既有晴空和彩燈灌木，[晴天聖誕候選稿](assets/concepts/christmas-forest-day.png)尚未套用。
- App 的「跟隨系統／淺色／深色」仍獨立套用於設定、HUD 與其他介面。
