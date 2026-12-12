# 检查器的排版：一条固定的窄栏

> 2026-09-24 起。往检查器（`VideoEditInspector*.swift`）里加任何一行之前必读。
> 案例：[选了声音场景却看不见选的是哪个](../bugfixes/2026-09-24-sound-scene-row-widens-inspector.md)。

## 约束

1. **一行的最小宽度不许超过检查器那条窄栏**（去掉两边 14pt 边距约 220pt）。检查器的 `ScrollView`
   只纵向滚、横向只裁：哪一行要得比栏宽，整列跟着被撑宽，**右边一截全看不见**（菜单上的字、「Mute」、
   滑杆后面的数值），而且症状落在别的行上，很难一眼看出是哪一行惹的。
2. **菜单型 Picker 不许 `.fixedSize()`**：它的理想宽度按最长的选项算，锁死就不能收缩。守卫
   `checks/inspector-fits-width.sh` 钉着（只管 Picker；标签固定又很短的小菜单，比如裁切比例的
   None / Custom，锁住没关系）。
3. **标题 + 选项多、名字长的下拉**：标题单独一行，下拉铺满下一行（「转场」「声音场景」都是这样）；
   标题和控件挤一行的，控件必须能收缩（动画那两行的 Picker 就没锁宽度）。
4. 固定宽度只给短而定长的东西：标签列（`frame(width: 68)`）、滑杆行的数值框（50，单位 10）、
   「Shows for」的秒数框（54）。滑杆行的预算：68 + 6 + 滑杆 + 6 + 50 + 6 + 10 —— 滑杆至少还剩
   70 多 pt，别再往这一行里塞东西。
5. A block shown for a selected clip is paid for on every clip selection: a view of its own, a number field or a tooltip
   there turns the preview-perf ratchet's select phase red. Build it inline from plain SwiftUI controls
   ([preview-perf ratchet](preview-perf-ratchet.md) section 13). The voice band and `InspectorClipHeader`
   are examples. Each `ClipHeaderButtonStyle` owns its hover state, fill and icon. The inspector owns the copy
   confirmation. Only a name beside its confirmation tries a condensed width. Each number reserves the space
   for both states. When the numbers and picture dimensions cannot share a line, they stack.
   A new copy restarts the 1.5 s confirmation. Changing clips clears it.

## Clip names and numbers (2026-12-13)

The inspector, transition seam, timeline block and its tooltip read `ClipDisplayName`. A web motion uses
`OfficialWebMotionLabels.title` with a locale dependency. A library clip uses `LibraryClipTitles` in the current
interface language when known. Otherwise the file name stays visible. Only a library clip reads the observable
dictionary. Its block starts idle lists on appearance. The index watches both existing lists and the language
and writes only when the titles change. It never changes a saved name.

The optional library number identifies a sound across uses. The clip number identifies one placement by the
first eight lowercase characters of its UUID. See [copying plain text](timeline-clipboard.md) and
[matching a pasted reference](ai-control-mcp.md) section 4 item 23.

## 回归

| 检查 | 守什么 |
| --- | --- |
| `checks/inspector-fits-width.sh` | 检查器文件里的 Picker 修饰器链上没有 `.fixedSize()`（反向验证 2026-09-24：放回去就红） |
| `scripts/check-audio-library.sh` | Names in three languages, loading, missing titles and which clips observe the index |
| `scripts/check-motion-placement.sh` | Mounted official and custom names across language changes |

**人工回归**（自动化够不着「放不放得下」，改检查器之后实机看一眼）：

- [ ] At 252 and 290 pt, in both themes and all languages, hover and copy a video, image, sound and web-motion
      name. Paste the name, library number and clip number separately into a chat draft. Check the full text,
      no prefix on the clip number and different clip numbers for two uses of one sound. Copy again immediately,
      then switch clips. The confirmation restarts, stays with its button and never appears on the next clip.

- [ ] 英文界面（英文比中文长）下，选中一段带声音、挂了场景的剪辑：「Mute」、音量的 dB、下拉上的选中项、
      每个滑杆后面的数值都完整可见；往下滚到 Split / Delete，右边没有被裁掉的字。
- [ ] 选中一段打了两个以上关键帧的画面：Opacity 下面多出「Easing」一行，菜单上「Ease in and out」完整可见、没把整列撑宽；
      播放头挪到另一段、换一种曲线，预览里推镜的节奏跟着变，⌘Z 一步撤回。
