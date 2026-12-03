#!/usr/bin/env bash
# 把一份工程**连素材**拷到别处，给进程内冒烟用（docs/testing/gui-smoke-testing.md「四之六」）。
#
#   scripts/gui-smoke/in-process/copy-project.sh <工程.srtflowproj> <目标目录>
#
# 为什么要拷、还要连素材一起拷、还要改路径：
# 1. 自动保存会改写工程文件，不能拿用户的原件跑。
# 2. 调试用的 SrtFlowDev.app 每次重编都是新签名，素材留在 ~/Downloads、~/Desktop、~/Documents
#    这些 TCC 保护的文件夹里，系统每次都重新弹「想访问下载文件夹」；人不点，App 就卡在第一次
#    访问那个文件的 getxattr 里，脚本停在 settle 上，看起来像工程没打开（2026-09-24 案例）。
#    所以素材要一起搬到 /private/tmp 这种没有 TCC 的地方，工程里指向它们的路径也得改。
# 3. 路径不止在 media 表里：每段还带 file:// 形式的 sourceURL；书签会解析回原处，去掉，让载入
#    走路径。工程目录之外的素材拷成 stray-<文件名>。
#
# 产物：<目标目录>/Edit.template.json（改好路径的工程，只读模板）和
#      <目标目录>/Edit.srtflowproj（每次跑之前从模板复原：cp 模板 → 它）。
# <目标目录> must be new: the script claims it with an exclusive mkdir (scripts/test-app-cleanup.sh, test_claim_folder) and
# writes only there, never in a folder that existed. Edit.srtflowproj is written last (a rename): a copy that stopped half
# way has none, so it can't pass for a finished one.
set -euo pipefail
. "$(dirname "$0")/../../test-app-cleanup.sh"
if [ $# -ne 2 ] || [ ! -f "$1" ]; then
  echo "✗ 用法：$0 <工程.srtflowproj> <目标目录>" >&2
  exit 2
fi
SRC_FILE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
SRC_DIR="$(dirname "$SRC_FILE")"
DST="$2"
case "$DST" in
  "$HOME/Downloads"*|"$HOME/Desktop"*|"$HOME/Documents"*)
    echo "✗ 目标目录还在 TCC 保护的文件夹里：${DST}（放到 /private/tmp 下的 scratchpad 去）" >&2
    exit 2 ;;
esac
# 拷的是工程所在的**整个文件夹**（素材多半就在旁边）。工程直接放在根目录、家目录、「下载」「桌面」「文稿」里时，那就是把整个
# 文件夹拷过去 —— 2026-10-17 拷了 45 GB、把磁盘写满（docs/bugfixes/2026-10-17-copy-project-copied-all-of-downloads.md）。
# 这几处一律不整夹拷；别的文件夹太大也不拷（上限 SRTFLOW_COPY_PROJECT_MAX_GB，默认 4 GB）。先判、再拷 (into a new folder only)。
case "$SRC_DIR" in
  "/"|"$HOME"|"$HOME/Downloads"|"$HOME/Desktop"|"$HOME/Documents")
    echo "✗ 工程直接放在 ${SRC_DIR} 里：这个脚本会把工程所在的整个文件夹当素材目录拷过去。" >&2
    echo "  先把工程和它用到的素材挪进一个单独的文件夹（或者在 scratchpad 里同一个素材文件夹中复制一份工程文件）再拷。" >&2
    exit 2 ;;
esac
MAX_GB="${SRTFLOW_COPY_PROJECT_MAX_GB:-4}"
SIZE_KB="$(du -sk "$SRC_DIR" | awk '{ print $1 }')"
if [ "${SIZE_KB}" -gt $((MAX_GB * 1024 * 1024)) ]; then
  echo "✗ ${SRC_DIR} 有 $((SIZE_KB / 1024 / 1024)) GB，超过 ${MAX_GB} GB：整个文件夹都会被拷过去。" >&2
  echo "  挪进一个只放这个工程和素材的文件夹再拷；确实要拷就设 SRTFLOW_COPY_PROJECT_MAX_GB。" >&2
  exit 2
fi
test_claim_folder "$DST" || exit 2
cp -R "$SRC_DIR/." "$DST/"
# This run's own copies, in the folder it just claimed: the project file, any earlier products of this script and its mark.
rm -f "$DST/$(basename "$SRC_FILE")" "$DST/Edit.template.json" "$DST/Edit.srtflowproj" "$DST/.skycut-test-session"
SRC_DIR="$SRC_DIR" DST="$DST" SRC_FILE="$SRC_FILE" python3 - <<'PY'
import json, os, shutil, urllib.parse
src, dst, src_file = os.environ["SRC_DIR"], os.path.abspath(os.environ["DST"]), os.environ["SRC_FILE"]
d = json.load(open(src_file))
counts = {"path": 0, "sourceURL": 0, "bookmark": 0, "stray": 0}
def relocate(p):
    if p.startswith(src + "/"):
        return dst + p[len(src):]
    home = os.path.expanduser("~")
    if any(p.startswith(home + f"/{f}/") for f in ("Downloads", "Desktop", "Documents")):
        target = dst + "/stray-" + os.path.basename(p)
        if os.path.exists(p) and not os.path.exists(target):
            shutil.copy(p, target); counts["stray"] += 1
        return target
    return None
def walk(o):
    if isinstance(o, dict):
        for k, v in list(o.items()):
            if k == "bookmark":
                o.pop(k); counts["bookmark"] += 1
            elif k == "sourceAssetFingerprint":
                continue
            elif isinstance(v, str) and v.startswith("file://"):
                q = relocate(urllib.parse.unquote(v[len("file://"):]))
                if q: o[k] = "file://" + urllib.parse.quote(q); counts["sourceURL"] += 1
            elif isinstance(v, str):
                q = relocate(v)
                if q: o[k] = q; counts["path"] += 1
            else:
                walk(v)
    elif isinstance(o, list):
        for x in o: walk(x)
walk(d)
template = dst + "/Edit.template.json"
with open(template, "x") as out:
    json.dump(d, out, ensure_ascii=False, indent=2)
shutil.copy(template, dst + "/.Edit.srtflowproj.partial")
os.rename(dst + "/.Edit.srtflowproj.partial", dst + "/Edit.srtflowproj")  # last: its presence means the copy is whole
print(f"✓ 拷到 {dst}：改了 {counts['path']} 处路径、{counts['sourceURL']} 处 sourceURL，去掉 {counts['bookmark']} 份书签，"
      f"工程目录外的素材 {counts['stray']} 个")
PY
test_folder_mark "$DST" # last: a finished copy these scripts made, the only kind the in-process smoke opens
