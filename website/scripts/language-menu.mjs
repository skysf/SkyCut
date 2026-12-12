// The language menu of every page: an icon and the language's own name, in the button and in the list, as on Sky Studio.
// Flags are SVG images (flags.mjs), never flag emoji: Windows shows those as two letters (tests/language-menu.test.mjs).
import {icon} from '../src/icons.js';
import {flagSVG} from './flags.mjs';
import {LANGUAGE_OPTIONS} from './site-config.mjs';
const label=option=>`<span class="language-icon" aria-hidden="true">${option.icon||flagSVG(option.flag)}</span><span>${option.name}</span>`;
// `paths` maps each language this page exists in to its address there; only those are listed, in the site's order.
export function languageMenu(current,paths) {
  const listed=LANGUAGE_OPTIONS.filter(option=>paths[option.code]);
  return `<details class="language-menu" name="header-menu"><summary>${label(LANGUAGE_OPTIONS.find(option=>option.code===current))}${icon('chevron')}</summary><div>${listed.map(option=>
    `<a href="${paths[option.code]}" lang="${option.code}" hreflang="${option.code}"${option.code===current?' aria-current="true"':''}>${label(option)}</a>`).join('')}</div></details>`;
}
