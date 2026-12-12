import {seoCopy} from './seo.js';
import showcase from './showcase-ja.js';
import {prices} from './pricing.js';
import compare from './comparison-ja.js';
// 日本語のサイト文言。製品の動作は Mac アプリが決める。アプリに日本語表示はないため、ボタン名は英語表示のまま書く。
const price=prices('ja');
// Japanese has no spaces to break a line at, so headings and table labels would break inside a word. A "|" in such a text
// marks where it may break: it becomes a zero-width space here and a <wbr> on the page (placeBreaks in scripts/html.mjs), and
// the styles of headings and labels break there and nowhere else. A Latin word in a marked text keeps the particle after it
// ("Mac の"). Text without a mark breaks as usual.
const typeset=value=>typeof value==='string'?(value.includes('|')?value.replaceAll('|','\u200b').replace(/([A-Za-z0-9]) (?=[のをにではがとも])/g,'$1\u00a0'):value)
  :Array.isArray(value)?value.map(typeset):value&&typeof value==='object'?Object.fromEntries(Object.entries(value).map(([key,item])=>[key,typeset(item)])):value;
// Titles and descriptions for search stay as they are written: a "|" there is a "|".
export default {seo:seoCopy.ja, ...typeset({
  showcase,
  lang: 'ja', locale: 'ja_JP', name: '日本語',
  nav: ['機能', 'ドキュメント'],
  download: 'Mac 版をダウンロード', watch: 'デモを見る', menu: 'メニュー', close: '閉じる',
  skip: '本文へ移動', home: 'ホーム', back: 'SkyCut に戻る',
  hero: ['あなたが監督', 'AI が編集'],
  intro: 'あなたの言葉で動画編集',
  compatibility: 'Apple シリコン macOS 15 以降',
  badges: ['Mac ネイティブ', 'AI 編集', '思いどおりの操作'],
  imageAlt: '南極の砕氷船とペンギンの映像 その下にマルチトラックタイムラインのイラスト',
  sceneLabel: '操作できる 3D タイムライン ドラッグして見る',
  motionPause: 'アニメーションを一時停止', motionPlay: 'アニメーションを再開',
  edit: 'あなたのタイムライン 決めるのはあなた',
  editBody: 'カット 重ね合わせ アニメーション すべて自分の手で調整できます',
  filmTitle: 'SkyCut で|編集した|作品', filmName: '南極',
  filmBody: 'Sky Lu の短編 Sky Studio で制作 SkyCut で編集',
  filmCaption: '短編を見る', previous: '前のフレーム', next: '次のフレーム',
  filmAlt: 'SkyCut で編集した短編 南極 の一場面',
  // One description per still, in the order ship penguin dive campfire
  filmStills: ['上空から見た南極の海氷を進む砕氷船', '氷の上でキングペンギンに囲まれて座る黄色いジャケットの人', '潜る前に青いマスクを整えるダイバー', '夜の焚き火を囲む羽根飾りの踊り手たち'],
  native: 'あなたの Mac の|ために', nativeBody: '本物のタイムライン ネイティブアプリ あなたのやり方で',
  available: '公開中', coming: '近日公開', notify: '公開時に通知',
  platformNames: ['Mac Apple シリコン', 'Mac Intel', 'Windows'],
  downloadNote: '現在公開中の Mac 版 Intel 版と Windows 版はまだありません',
  getting: 'はじめ方',
  pricing: {
    ...prices('ja'), compare,
    title: '料金', intro: 'AI 編集つきで無料スタート Pro なら透かしなしで書き出せます',
    aiNote: 'AI 編集は無料 アカウント不要',
    free: '無料版', freePrice: 'ずっと無料',
    freeSummary: 'すべての手動編集と AI 編集 字幕 画面収録 各種ツール 書き出しには透かしが入ります', freeCompare: '比較表をすべて見る',
    billedYearly: '年額一括', saving: '月払い 1 年分より {amount} お得',
    pro: 'Pro',
    monthlyLabel: '月払い', yearlyLabel: '年払い', month: '/ 月', year: '/ 年',
    monthlyCredits: 'クレジットは|付きません', yearlyCredits: '1 年分の|支払いごとに Sky Studio クレジット 1,000',
    buy: 'Pro を購入', login: 'Sky Studio にログインして購入',
    devices: 'Pro は 1 人用で 最大 2 台の Mac で使えます',
    clients: 'Claude または Codex のクライアントは各自でご用意ください',
    tax: '料金は米ドル 税別です 地域の税金は決済時に加算されます',
    cancel: '自動更新はいつでも解約できます 支払い済みの期間は Pro を使えます',
    refund: '支払い済みの料金は法律で定められた場合を除き返金されません',
    credits: '画像や動画の生成 アップスケール Sky Studio の声には 別途購入する Sky Studio クレジットを使います',
    wechat: '',
  },
  faqTitle: 'はじめる前に',
  faq: [
    ['SkyCut とは', 'Sky Lu が開発した Mac 向けの AI 動画編集ソフトで Sky Studio ファミリーの製品です マルチトラックタイムラインで自分で編集することも Claude や Codex に任せることもできます'],
    ['どの Mac で使えますか', 'Apple シリコン搭載の Mac と macOS 15 以降で動きます 自動文字起こしには macOS 26 が必要です Intel Mac 版と Windows 版はまだありません アプリの表示言語は英語 簡体字中国語 スペイン語です'],
    ['AI 編集の仕組みは', 'Claude Desktop Claude Code Codex などの対応する MCP クライアントを接続します AI がタイムライン上で編集し あなたはその場で確認して手直しできます どのプランでも使え アカウントは不要です'],
    ['料金はいくらですか', `AI 編集も含めてずっと無料です 無料版の書き出しには透かしが入ります Pro は月額 ${price.symbol}${price.monthly} または年額 ${price.symbol}${price.yearly} 米ドルです 透かしがなくなり Sky Studio の編集スタイルとクラフトカードも使えます`],
    ['Sky Studio のアカウントは必要ですか', '編集だけなら不要です AI 編集もアカウントなしで使えます Pro の購入と利用 そして Sky Studio のサービスにはアカウントが必要です 画像や動画の生成 アップスケール Sky Studio の声には Sky Studio クレジットを使います'],
    ['素材はすべて Mac の中に残りますか', '編集とプロジェクトファイルは Mac の中に残ります 接続した AI クライアントやクラウド生成には 依頼に必要な内容が送られることがあります 共有する内容と接続するサービスをご確認ください']
  ],
  newsletterTitle: '最新情報を|受け取る', newsletterBody: '新しい機能 新しい可能性',
  email: 'メールアドレス', emailPlaceholder: 'you@example.com',
  newsletterChoice: 'SkyCut のニュースレターを受け取る',
  intelChoice: 'Intel Mac 版が公開されたら通知を受け取る',
  windowsChoice: 'Windows 版が公開されたら通知を受け取る',
  languageLabel: 'メールの言語', signup: '登録する',
  consent: '受け取る内容を選べます 配信はいつでも停止できます',
  privacy: 'プライバシー', subscriptionTitle: '必要なお知らせだけを',
  subscriptionBody: '公開のお知らせ ニュースレター またはその両方',
  subscribeSuccess: '登録しました お知らせがあるときにメールをお送りします',
  subscribeUnavailable: 'メール登録はまだ受け付けていません しばらくしてからもう一度お試しください',
  subscribeError: '登録できませんでした しばらくしてからもう一度お試しください',
  subscribeInvalid: '有効なメールアドレスを入力し 項目を 1 つ以上選んでください',
  subscribeBusy: '少し待ってからもう一度お試しください',
  subscribeSending: '送信中',
  noJs: 'メール登録には JavaScript が必要です そのほかの内容はそのままご覧いただけます',
  footer: 'あなたが監督 AI が編集', by: 'Sky Lu 制作', support: 'お問い合わせ',
  docsTitle: 'はじまりは、|ひとつの|アイデア。', docsLead: '最初の編集まで 4 ステップ。',
  docsVideo: {
    title: 'Mac に SkyCut を|インストールする|方法',
    description: 'SkyCut をインストールして、初めて開くまでの流れです。録画は無音で、字幕は最初からオンになっています。',
    fallback: 'インストール動画をダウンロード',
  },
  docsSteps: [
    ['SkyCut を|インストールする', 'Mac 版をダウンロードし、ディスクイメージを開いて SkyCut を「アプリケーション」にドラッグします。Apple シリコン搭載の Mac と macOS 15 以降が必要です。アプリの表示言語は英語、簡体字中国語、スペイン語で、このページのボタン名は英語表示のものです。'],
    ['素材を|読み込む', 'プロジェクトを作ってクリップを読み込みます。タイムライン上で映像、音声、字幕を並べます。'],
    ['AI を|接続する', '「Settings → Connect AI」を開き、Claude Desktop、Claude Code、Codex のいずれかを選びます。AI 編集は無料で、Sky Studio のアカウントもキーも要りません。この Mac で Pro を使うとき、または Sky Studio のサービスを使うときは、「Settings → Sky Studio」で「Connect Sky Studio」を押します。開いたブラウザでログインし、SkyCut に表示されたコードを入力して「許可」を押します。代わりに「Paste a key instead」からキーを貼り付けることもできます。画像や動画の生成、アップスケール、Sky Studio の声、声の差し替えにはクレジットを使います。'],
    ['確認して|書き出す', '再生して細部を整え、書き出します。透かしが入る場合は、書き出しパネルに表示されます。クラウド生成の料金は、Sky Studio クレジットで別に精算されます。']
  ],
  docsCompatibility: '最新の|状態に|保つ',
  docsCompatibilityBody: 'ここまでの手順は、現在公開しているダウンロード版のものです。SkyCut 0.18.70 以降は自動で更新されます。新しいバージョンはバックグラウンドでダウンロードされ、SkyCut を終了したときにインストールされます。「Restart and Update」を押せば、すぐにインストールできます。それより古いバージョンをお使いの場合は、このサイトからもう一度ダウンロードしてください。自動ダウンロードと自動インストールは「Settings → General → Software Update」でオフにできます。オフにしても SkyCut は新しいバージョンを確認し、ツールバーに「New Version」と表示します。',
  docsClients: '対応する AI クライアント',
  docsClientsBody: 'Claude Desktop、Claude Code、Codex の接続設定は組み込み済みです。そのほかのクライアントは、ローカルの stdio MCP に対応している必要があります。通常の ChatGPT のウェブチャットから、Mac で動く SkyCut の MCP サーバーに直接つなぐことはできません。',
  docsKey: 'Sky Studio を開く',
  privacyTitle: 'あなたの|受信箱。|選ぶのは|あなた。',
  privacyLead: 'このサイトが集める情報と、その理由。',
  privacySections: [
    ['メールの|お知らせ', '登録時に、メールアドレス、3 つの選択（SkyCut のニュースレター、Intel Mac 版の公開、Windows 版の公開）、言語、登録日時と更新日時を収集します。これらは Sky Studio の Google スプレッドシートに保存し、Google がデータ処理者となります。選んだ種類のお知らせを送るためだけに使います。'],
    ['保存期間と|配信停止', '登録データは、配信停止または削除の依頼があるまで保存します。配信停止やデータの削除は、support@skycut.app までメールでご連絡ください。'],
    ['サイトの設定', '言語とアニメーションの設定をブラウザに保存します。広告用のトラッカーは使っていません。ホスティングやメールの事業者が、サービスの提供に必要な技術情報を処理することがあります。'],
    ['短編と|ダウンロード', 'デモを再生すると、downloads.skylu.ai から動画を読み込みます。Mac アプリのダウンロードには、既存の Sky Lu のダウンロードサービスを使います。'],
    ['Mac アプリ', 'このページはウェブサイトについての説明です。接続した AI ツールと Sky Studio のサービスは、それぞれの方法でデータを扱います。編集プロジェクトは Mac に残りますが、クラウドへの依頼に使う内容は、選んだサービスに送られることがあります。新しいバージョンを確認するため、SkyCut は起動の約 1 分後に skylu.ai から小さなファイルを 1 つ読み込み、その後は起動している間、1 日に 1 回読み込みます。新しいバージョンは downloads.skylu.ai からダウンロードします。これらの通信に、アカウント情報、Sky Studio のキー、あなたや Mac を特定する識別子は含まれません。ほかのウェブ通信と同じく、IP アドレスと言語設定は送られます。']
  ],
  errorTitle: 'タイムラインから少し外れました。', errorBody: 'このページは見つかりません。ホームに戻りましょう。'
})};
