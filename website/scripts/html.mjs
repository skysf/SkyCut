// Shared HTML escaping and line-break points; rendering belongs to the section templates.
export const escape = value => String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
// Where a Japanese heading or label may break (content/ja.js marks it with a zero-width space) the finished page gets a <wbr>:
// the line breaks there all the same, and a reader who copies or searches the text meets nothing invisible. Inside a tag
// (aria-label, data-*), a title, an option or a script the mark is dropped.
export const placeBreaks = html => html.includes('\u200b')
  ? html.replace(/<(title|option|script|style|textarea)\b[^>]*>[\s\S]*?<\/\1>|<[^>]*>|\u200b/g, part => part === '\u200b' ? '<wbr>' : part.replaceAll('\u200b', ''))
  : html;
