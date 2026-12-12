// The flags of the language menus, drawn as small SVG images: Windows has no flag emoji, and Chrome and Edge
// there show two letters (US, CN…).
// Our own drawings, simplified for icon size: no third-party artwork, no notice to keep. skycut.app and Sky Studio
// (its shared/flags.ts) carry the same set, and each site's test pins it by hash: change both together.
// Each flag fills a 24 × 16 field with rounded corners; nothing needs an id, so a page can repeat one.
const field=fill=>`<rect width="24" height="16" rx="2" fill="${fill}"/>`;
// A neutral hairline keeps a white flag visible on a light menu and a black one on a dark menu.
const edge='<rect x=".25" y=".25" width="23.5" height="15.5" rx="1.75" fill="none" stroke="#808080" stroke-opacity=".45" stroke-width=".5"/>';
export const FLAGS={
  us:field('#b22234')
    +'<path fill="#fff" d="M.16 1.23h23.68v1.23H.16zM0 3.69h24v1.23H0zM0 6.15h24v1.23H0zM0 8.62h24v1.23H0zM0 11.08h24v1.23H0zM.16 13.54h23.68v1.23H.16z"/>'
    +'<path fill="#3c3b6e" d="M2 0h8.2v8.62H0V2a2 2 0 0 1 2-2z"/>'
    +'<path fill="none" stroke="#fff" stroke-width=".9" stroke-linecap="round" stroke-dasharray="0 2" d="M1.1 1.3h8.1M2.1 2.8h6.1M1.1 4.3h8.1M2.1 5.8h6.1M1.1 7.3h8.1"/>',
  cn:field('#de2910')
    +'<path fill="#ffde00" d="M4 1.6L4.54 3.26L6.28 3.26L4.87 4.28L5.41 5.94L4 4.92L2.59 5.94L3.13 4.28L1.72 3.26L3.46 3.26z'
    +'M7.31 2.01L7.7 1.57L7.4 1.07L7.93 1.3L8.31 .86L8.26 1.44L8.8 1.67L8.23 1.8L8.18 2.38L7.88 1.88z'
    +'M8.81 3.31L9.33 3.06L9.25 2.48L9.65 2.9L10.17 2.64L9.9 3.16L10.31 3.57L9.73 3.47L9.46 3.99L9.38 3.41z'
    +'M8.83 5.38L9.41 5.36L9.57 4.8L9.77 5.35L10.35 5.33L9.89 5.68L10.09 6.23L9.61 5.91L9.15 6.26L9.31 5.7z'
    +'M7.38 6.7L7.92 6.91L8.28 6.45L8.26 7.03L8.8 7.24L8.24 7.39L8.21 7.97L7.89 7.49L7.33 7.64L7.69 7.19z"/>',
  es:field('#aa151b')
    +'<path fill="#f1bf00" d="M0 4h24v8H0z"/>'
    +'<path fill="#aa151b" d="M6.6 6.9h2.8v2.3a1.4 1.4 0 0 1-2.8 0zM6.9 5.6h2.2l-.3.9H7.2z"/>'
    +'<path fill="#f7efe0" d="M5.4 6.6h.6v3.8h-.6zM10 6.6h.6v3.8H10zM8 6.9h1.4v1.5H8zM6.6 8.4H8v1.5H6.8a1.4 1.4 0 0 1-.2-.7z"/>',
  jp:field('#fff')+'<circle cx="12" cy="8" r="4.8" fill="#bc002d"/>',
  fr:field('#fff')
    +'<path fill="#0055a4" d="M2 0h6v16H2a2 2 0 0 1-2-2V2a2 2 0 0 1 2-2z"/>'
    +'<path fill="#ef4135" d="M16 0h6a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-6z"/>',
  tr:field('#e30a17')
    +'<path fill="#fff" d="M11.38 10.14a4 4 0 1 1 0-4.28 3.2 3.2 0 1 0 0 4.28z'
    +'M11.13 8L12.52 7.55L12.52 6.1L13.37 7.27L14.75 6.82L13.9 8L14.75 9.18L13.37 8.73L12.52 9.9L12.52 8.45z"/>',
  de:field('#d00')
    +'<path d="M2 0h20a2 2 0 0 1 2 2v3.33H0V2a2 2 0 0 1 2-2z"/>'
    +'<path fill="#ffce00" d="M0 10.67h24V14a2 2 0 0 1-2 2H2a2 2 0 0 1-2-2z"/>',
};
// 1.25em wide, as wide as the icon box it sits in, so it grows with the text around it.
export function flagSVG(code) {
  if(!FLAGS[code])throw new Error(`no flag drawn for ${code}`);
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1.25em" height=".8333em" viewBox="0 0 24 16">${FLAGS[code]}${edge}</svg>`;
}
