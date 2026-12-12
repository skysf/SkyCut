// Match the device's primary language on entry; explicit locale URLs stay shareable and indexable.
// The site's languages (scripts/site-config.mjs LANGUAGES; tests/language.test.mjs compares the two).
export const supported = ['en','zh','zh-hant','es','ja','fr','tr','de'];
export function browserLanguage(preferences = []) {
  const tag = String(preferences[0] || '').trim().toLowerCase().replaceAll('_','-');
  // Taiwan, Hong Kong and Macau write Traditional Chinese unless the tag names the other script, as Sky Studio reads it.
  if (/^zh-(hant|tw|hk|mo)(-|$)/.test(tag)) return 'zh-hant';
  const base = tag.split('-')[0];
  return supported.includes(base) ? base : 'en';
}
export function applyLanguage() {
  const key = 'SrtFlow.website.language';
  const url = new URL(location.href);
  const explicit = url.searchParams.get('lang');
  const hasExplicit = supported.includes(explicit);
  const links = [...document.querySelectorAll('.language-menu a[lang]')];
  let preferred;
  try {preferred = localStorage.getItem(key);} catch { /* Storage may be unavailable. */ }
  if (hasExplicit) {
    try {localStorage.setItem(key,explicit);} catch { /* Preference storage is optional. */ }
  }
  const preferences = navigator.languages?.length ? navigator.languages : [navigator.language];
  const target = hasExplicit ? explicit : supported.includes(preferred) ? preferred : browserLanguage(preferences);
  // The menu holds this page's address in every language it exists in: all of them for a site page, an article's own for
  // an article. An article without the wanted language has nowhere to send the reader, so its address is left alone.
  const page = url.pathname === '/' || hasExplicit ? links.find(link => link.lang === target) : null;
  if (page) {
    url.pathname = page.pathname;
    if (hasExplicit) url.searchParams.delete('lang');
    if (location.href !== url.href) {location.replace(url.href);return;}
  }
  links.forEach(link => link.addEventListener('click', () => {
    try {localStorage.setItem(key,link.lang);} catch { /* Preference storage is optional. */ }
  }));
}
