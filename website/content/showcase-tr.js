// Localized interactive product demos. No service requests or billing.
// The demo translates one clip into the same seven subtitle languages on every page: those come from the English file.
import english from './showcase-en.js';
export default {
  ui:{
    agent:'Yapay zekâ sohbeti',connected:'SkyCut’a bağlı',thinking:'Düşünüyor',compose:'Sırada ne var',
    demo:'Etkileşimli demo',pause:'Demoyu duraklat',resume:'Demoyu sürdür',replay:'Yeniden oynat',
    project:'Antarktika',library:'Kitaplık',transitions:'Geçişler',filters:'Filtreler',audio:'Ses',inspector:'Proje',
    duration:'Süre',clips:'Video klipleri',audioClips:'Ses klipleri',resolution:'Çıktı boyutu',
    subtitles:'Altyazılar',export:'Dışa aktar',settings:'Ayarlar',add:'Ekle',video:'Video',music:'Müzik',ambience:'Ortam',voice:'Konuşma',
    original:'Orijinal',translation:'Çeviri',ready:'Hazır',complete:'Tamamlandı',storyboard:'Storyboard',character:'Karakter',
    generating:'Üretiliyor',editing:'Düzenleniyor',enhancing:'İyileştiriliyor',upscaled:'1080p’ye yükseltildi',
    language:'Altyazı dili',translateReady:'Çok dilli altyazılar hazır',keepFps:'Orijinal kare hızını koru',output:'Çıktı',source:'Orijinal',
    clipName:'Antarktika',light:english.ui.light,
  },
  scenes:[
    {
      kind:'create',title:'Siz söyleyin film başlasın',intro:'Senaryodan karaktere Çekimlerden son kurguya',
      prompt:'Antarktika’da geçen bir kısa film yap Bir buzkıranda başla sonra penguenlerle ve balinalarla karşılaşan bir kâşifi izle',
      steps:['Fikir','Senaryo','Karakter','Çekimler','Kurgu'],
      messages:['Anlatmaya değer bir hikâye aranıyor','Üç çekimlik bir Antarktika hikâyesi yazılıyor','Yolculuğun kâşifi oluşturuluyor','Buzkıran penguen ve balina çekimleri üretiliyor','Çekimler sıralanıyor müzik ve ses ekleniyor'],
      done:'Fikriniz bir filme dönüştü',
    },
    {
      kind:'upscale',title:'Her ayrıntı daha net',intro:'720p’den 1080p’ye Orijinal dokusuyla',
      prompt:'Bu 720p videoyu 1080p’ye yükselt Dokusunu ve orijinal kare hızını koru',
      steps:['İncele','İyileştir','Değiştir','Bitti'],
      messages:['Görüntü ve çıktı ayarları inceleniyor','Ayrıntılar korunarak çözünürlük artırılıyor','İyileştirme tamamlandı Zaman çizelgesindeki görüntü değiştiriliyor','1080p görüntü hazır Tüm düzenlemeler yerinde'],
      done:'Daha net bir görüntü Zaman çizelgenizde',
    },
    {
      kind:'translate',title:'Tek hikâye Daha çok dil',intro:'Altyazıları çevirin her satır zamanında kalsın',
      prompt:'Bu İngilizce videonun altyazılarını Fransızca Japonca Almanca İspanyolca Basitleştirilmiş Çince ve Geleneksel Çinceye çevir Her satırın zamanlamasını koru',
      steps:['Oku','Çevir','Hizala','Bitti'],
      messages:['Orijinal altyazılar ve zamanlamaları okunuyor','Birden çok dile çevriliyor','Her satırın zamanlaması hizalanıyor','Çok dilli altyazılar hazır Önizlemek için dil değiştirin'],
      done:'Aynı hikâyeyi daha çok dilde anlatın',
    },
  ],
  script:['Bir buzkıran buzların arasından Antarktika’ya ilerliyor','Bir kâşif bir penguenle ve yeni bir dostla tanışıyor','Bir balina koyu mavi suda süzülüyor Yolculuk sürüyor'],
  shots:['Güneye doğru','Penguenlerle','Balinaların izinde'],
  characterName:'Antarktika kâşifi',
  languages:english.languages,translations:english.translations,captions:english.captions,
};
