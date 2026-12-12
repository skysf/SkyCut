// Localized interactive product demos. No service requests or billing.
// The demo translates one clip into the same seven subtitle languages on every page: those come from the English file.
import english from './showcase-en.js';
export default {
  ui:{
    agent:'AI 對話',connected:'已連接 SkyCut',thinking:'思考中',compose:'說說你的下一個想法',
    demo:'互動示範',pause:'暫停示範',resume:'繼續示範',replay:'重新播放',
    project:'南極',library:'素材庫',transitions:'轉場',filters:'濾鏡',audio:'音訊',inspector:'專案',
    duration:'總長度',clips:'主軌片段',audioClips:'音訊片段',resolution:'輸出尺寸',
    subtitles:'字幕',export:'輸出',settings:'設定',add:'加入',video:'畫面',music:'配樂',ambience:'環境音',voice:'旁白',
    original:'原片',translation:'譯文',ready:'準備就緒',complete:'已完成',storyboard:'分鏡',character:'角色',
    generating:'正在生成',editing:'正在剪輯',enhancing:'正在增強',upscaled:'已提升到 1080p',
    language:'字幕語言',translateReady:'多語言字幕已就緒',keepFps:'保留原始影格率',output:'輸出',source:'原片',
    clipName:'南極',light:english.ui.light,
  },
  scenes:[
    {
      kind:'create',title:'說出想法 讓電影發生',intro:'從劇本到角色 從畫面到剪輯',
      prompt:'製作一部南極短片 從破冰船出發 跟隨探險者遇見企鵝和鯨魚',
      steps:['構思','劇本','角色','畫面','剪輯'],
      messages:['先想一個值得說的故事','正在為南極旅程寫三個鏡頭的劇本','正在生成貫穿旅程的探險者角色','正在生成破冰船 企鵝和鯨魚的畫面','正在排列鏡頭 加入配樂與聲音'],
      done:'你的想法 已經成為一部短片',
    },
    {
      kind:'upscale',title:'讓畫面 更清晰',intro:'從 720p 到 1080p 保留每一個細節',
      prompt:'把這段 720p 影片提升到 1080p 保留畫面的質感和原始影格率',
      steps:['檢查','增強','替換','完成'],
      messages:['正在檢查畫面與輸出規格','正在提升解析度 保留畫面細節','增強完成 正在替換時間軸裡的畫面','1080p 畫面已就緒 剪輯位置保持不變'],
      done:'更清晰的畫面 已回到時間軸',
    },
    {
      kind:'translate',title:'一句話 讓世界看懂',intro:'字幕自動翻譯 多種語言同步',
      prompt:'把這段英文影片的字幕翻譯成法文 日文 德文 西班牙文 簡體中文和繁體中文 並保持時間對齊',
      steps:['讀取','翻譯','對齊','完成'],
      messages:['已讀取原文字幕和時間資訊','正在翻譯成多種語言','已對齊每一句字幕的時間','多語言字幕已就緒 可以切換預覽'],
      done:'同一個故事 用更多語言說出來',
    },
  ],
  script:['破冰船穿過浮冰 向南極前進','探險者走近企鵝 迎接新的夥伴','鯨魚游過深藍海水 旅程還在繼續'],
  shots:['駛向南極','遇見企鵝','追隨鯨魚'],
  characterName:'南極探險者',
  languages:english.languages,translations:english.translations,captions:english.captions,
};
