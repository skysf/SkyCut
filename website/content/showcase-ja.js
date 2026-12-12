// Localized interactive product demos. No service requests or billing.
// The demo translates one clip into the same seven subtitle languages on every page: those come from the English file.
import english from './showcase-en.js';
export default {
  ui:{
    agent:'AI との会話',connected:'SkyCut に接続済み',thinking:'考えています',compose:'次は何を作りますか',
    demo:'インタラクティブデモ',pause:'デモを一時停止',resume:'デモを再開',replay:'もう一度再生',
    project:'南極',library:'ライブラリ',transitions:'トランジション',filters:'フィルタ',audio:'オーディオ',inspector:'プロジェクト',
    duration:'長さ',clips:'動画クリップ',audioClips:'音声クリップ',resolution:'出力サイズ',
    subtitles:'字幕',export:'書き出し',settings:'設定',add:'追加',video:'映像',music:'音楽',ambience:'環境音',voice:'声',
    original:'オリジナル',translation:'翻訳',ready:'準備完了',complete:'完了',storyboard:'絵コンテ',character:'キャラクター',
    generating:'生成中',editing:'編集中',enhancing:'高画質化中',upscaled:'1080p に高画質化',
    language:'字幕の言語',translateReady:'多言語字幕の準備完了',keepFps:'元のフレームレートを維持',output:'出力',source:'元の映像',
    clipName:'南極',light:english.ui.light,
  },
  scenes:[
    {
      kind:'create',title:'言葉が 映画になる',intro:'脚本からキャラクターへ ショットから完成まで',
      prompt:'南極の短編を作って 砕氷船から始めて ペンギンやクジラと出会う探検家を追って',
      steps:['構想','脚本','キャラクター','ショット','編集'],
      messages:['語る価値のある物語を考えています','3 ショットで描く南極の物語を書いています','旅の主人公になる探検家を作っています','砕氷船 ペンギン クジラのショットを生成しています','ショットを並べて音楽と音を加えています'],
      done:'あなたのアイデアが映画になりました',
    },
    {
      kind:'upscale',title:'細部まで くっきり',intro:'720p から 1080p へ 元の質感のまま',
      prompt:'この 720p の動画を 1080p に高画質化して 質感と元のフレームレートはそのままで',
      steps:['確認','高画質化','差し替え','完了'],
      messages:['映像と出力設定を確認しています','細部を保ちながら解像度を上げています','高画質化が完了 タイムラインの映像を差し替えています','1080p の映像が準備できました 編集内容はそのままです'],
      done:'よりくっきりした映像が タイムラインに戻りました',
    },
    {
      kind:'translate',title:'ひとつの物語を 多くの|言語で',intro:'字幕を翻訳して すべての行のタイミングを保ちます',
      prompt:'この英語の動画の字幕をフランス語 日本語 ドイツ語 スペイン語 簡体字中国語 繁体字中国語に翻訳して タイミングはそのままで',
      steps:['読み込み','翻訳','調整','完了'],
      messages:['元の字幕とタイミングを読み込んでいます','複数の言語に翻訳しています','各行のタイミングを合わせています','多言語字幕が準備できました 切り替えて確認できます'],
      done:'同じ物語を もっと多くの言語で',
    },
  ],
  script:['砕氷船が流氷を越えて南極へ向かう','探検家がペンギンと出会い 新しい仲間ができる','クジラが深い青の海を泳ぐ 旅は続く'],
  shots:['南へ出航','ペンギンと出会う','クジラを追う'],
  characterName:'南極の探検家',
  languages:english.languages,translations:english.translations,captions:english.captions,
};
