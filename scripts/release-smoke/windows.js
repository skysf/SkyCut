// For scripts/release-smoke/run.sh (JXA: osascript -l JavaScript windows.js …):
//   pid <bundle path>   the pid of the running app launched from exactly that bundle, or nothing
//   windows <pid>       one line per on-screen window that pid owns, "window: …" for an ordinary one, "other: …" for the
//                       rest, with layer, size and alpha (names need a permission, and the smoke doesn't need them)
ObjC.import('AppKit');
ObjC.import('CoreGraphics');

function run(argv) {
  if (argv[0] === 'pid') {
    // Both sides resolved the same way (NSURL drops a leading /private, pwd -P keeps it).
    var target = ObjC.unwrap($.NSURL.fileURLWithPath(argv[1]).URLByResolvingSymlinksInPath.path);
    var apps = $.NSWorkspace.sharedWorkspace.runningApplications;
    for (var i = 0; i < apps.count; i++) {
      var app = apps.objectAtIndex(i);
      var url = app.bundleURL;
      if (url && !url.isNil() && ObjC.unwrap(url.URLByResolvingSymlinksInPath.path) === target) {
        return String(app.processIdentifier);
      }
    }
    return '';
  }
  if (argv[0] === 'windows') {
    var pid = parseInt(argv[1], 10);
    var options = $.kCGWindowListOptionOnScreenOnly | $.kCGWindowListExcludeDesktopElements;
    var windows = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(options, $.kCGNullWindowID))) || [];
    return windows
      .filter(function (w) { return w.kCGWindowOwnerPID === pid; })
      .map(function (w) {
        var b = w.kCGWindowBounds;
        // "window": an ordinary window (layer 0) that shows (alpha above 0) at a usable size; "other": a status item, panel…
        var ordinary = w.kCGWindowLayer === 0 && w.kCGWindowAlpha > 0 && b.Width >= 100 && b.Height >= 100;
        return (ordinary ? 'window' : 'other') + ': layer ' + w.kCGWindowLayer + ', ' + Math.round(b.Width) + 'x' +
          Math.round(b.Height) + ', alpha ' + w.kCGWindowAlpha;
      })
      .join('\n');
  }
  throw new Error('usage: windows.js pid <bundle path> | windows <pid>');
}
