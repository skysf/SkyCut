#!/bin/bash
# Unregister and remove only the scratch bundle the calling harness assembled, and the data folders and check preferences
# of the identity the run itself assigned: never those a bundle's plist names, except a bundle the run built in its own
# fresh mktemp root (test_app_cleanup_on_exit). A test app is stopped by its executable's path as plain text, never a pattern.
. "$(dirname "${BASH_SOURCE[0]}")/test-defaults-cleanup.sh"

unregister_test_app() {
  local register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # A partial build or directly launched executable may never have been registered.
  "${register}" -u "$1" >/dev/null 2>&1 || true
}

# A test identity: ASCII reverse-DNS under com.srtflow. (letters, digits and hyphens, in parts joined by dots), never the
# release's or the beta's id in any letter case (Mac drives ignore case, so a variant would name the release's folders).
# The one rule for whose data folders a script may delete; Sources/SrtFlowCore/AppDataFolder.swift gives every such app its
# own.
test_app_folders_ok() {
  local LC_ALL=C pattern='^com\.srtflow\.[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*$' lower # a variable: /bin/bash 3.2 misreads it inline
  [[ "$1" =~ ${pattern} ]] || return 1
  lower="$(printf '%s' "$1" | tr 'A-Z' 'a-z')"
  [ "${lower}" != com.srtflow.srtflow ] && [ "${lower}" != com.srtflow.srtflow.beta ]
}

# A Sky Studio smoke's identity: a test identity ending in .skystudiosmoke (the only kind the fake key answers). The smoke
# launchers refuse any other before they stop, delete or write anything.
test_smoke_identity_ok() {
  case "$1" in
    *.skystudiosmoke) test_app_folders_ok "$1" ;;
    *) return 1 ;;
  esac
}

# A test identity's data folders: every one of its stores and the window state macOS saved for it. The only code in scripts/
# and checks/ that deletes anything under ~/Library/Application Support, Caches or Saved Application State
# (checks/test-app-cleanup.sh scans for others).
remove_test_app_folders() {
  local home="${TEST_DEFAULTS_HOME:-${HOME:?}}"
  test_app_folders_ok "$1" || return 0
  rm -rf -- "${home}/Library/Application Support/$1" "${home}/Library/Caches/$1" \
    "${home}/Library/Saved Application State/$1.savedState"
}

# The bundle id a bundle's plist names (empty when it names none).
test_app_plist_id() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

# remove_test_app <bundle> <id>: unregisters and deletes the bundle, then deletes the data folders and (a check or render
# app's) preferences of <id>, the identity this run assigned. A bundle there that names another id is removed all the same,
# but that id's data stays: a stale bundle in a reused staging folder never decides whose data goes. An empty <id>: this
# run's app keeps nothing in the login home (the E2E apps run with a fixture home), so nothing there is deleted.
remove_test_app() {
  local bundle="$1" assigned="$2" found=""
  if [ -d "${bundle}" ]; then
    found="$(test_app_plist_id "${bundle}")"
    unregister_test_app "${bundle}"
    rm -rf -- "${bundle}"
  fi
  if [ -n "${assigned}" ] && [ -n "${found}" ] && [ "${found}" != "${assigned}" ]; then
    echo "Left the data of ${found} alone: the bundle at ${bundle} named it, this run is ${assigned}." >&2
  fi
  remove_test_app_folders "${assigned}"
  if test_defaults_domain_ok "${assigned}"; then
    remove_test_defaults "${assigned}"
  fi
}

# A path as an extended regular expression that matches only that text. Raw in a pkill or pgrep pattern, a folder's "." or
# "|" is syntax, and a folder name holding a lone "|" matches every process, the user's SkyCut included.
test_app_literal() {
  printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'
}

# Stops the processes whose command line holds this executable's path (as plain text: also under /private/var for /var).
stop_test_app() {
  pkill -f "$(test_app_literal "$1")" 2>/dev/null || true
}

test_app_exit_signals() {
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# For a bundle this run builds in the fresh mktemp root it passes: at exit that bundle's own plist names the id this run
# assigned, so it decides whose data goes. The only place a plist decides that (checks/test-app-cleanup.sh pins the
# callers to a `mktemp -d` root).
test_app_cleanup_on_exit() {
  local cleanup
  case "$1" in
    "$2"/*) ;;
    *) echo "✗ test_app_cleanup_on_exit: the bundle ${1} is not in the run's own root ${2}" >&2; return 2 ;;
  esac
  printf -v cleanup 'remove_test_app %q "$(test_app_plist_id %q)" && rm -rf -- %q' "$1" "$1" "$2"
  trap "${cleanup}" EXIT
  test_app_exit_signals
}
