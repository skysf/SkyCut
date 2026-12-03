#!/bin/bash
# Unregister and remove only the scratch bundle the calling harness assembled, a staged check app's preferences, and the data
# folders of the test app's own identity.
. "$(dirname "${BASH_SOURCE[0]}")/test-defaults-cleanup.sh"

unregister_test_app() {
  local register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # A partial build or directly launched executable may never have been registered.
  "${register}" -u "$1" >/dev/null 2>&1 || true
}

# A test app's own data folders: SkyCut keeps every store of an app that is not the release or the beta under
# Application Support/<bundle id>/ and Caches/<bundle id>/ (Sources/SrtFlowCore/AppDataFolder.swift). Any com.srtflow.… id
# but the release's and the beta's in any letter case: Mac drives ignore case, so a variant would name the release's folder.
test_app_folders_ok() {
  local pattern='^com\.srtflow\.[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*$' lower # a variable: /bin/bash 3.2 misreads it inline
  [[ "$1" =~ ${pattern} ]] || return 1
  lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  [ "${lower}" != com.srtflow.srtflow ] && [ "${lower}" != com.srtflow.srtflow.beta ]
}

remove_test_app_folders() {
  local home="${TEST_DEFAULTS_HOME:-${HOME:?}}"
  test_app_folders_ok "$1" || return 0
  rm -rf -- "${home}/Library/Application Support/$1" "${home}/Library/Caches/$1"
}

remove_test_app() {
  local bundle="$1" domain=""
  if [ -d "${bundle}" ]; then
    domain="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${bundle}/Contents/Info.plist" 2>/dev/null || true)"
    unregister_test_app "${bundle}"
    rm -rf -- "${bundle}"
  fi
  # Its data folders (check, render, smoke, measurement, dev and E2E apps alike); never the release's or the beta's.
  remove_test_app_folders "${domain}"
  # A check or render app's own UserDefaults domain (its bundle id); real, dev and smoke identities are left alone.
  if test_defaults_domain_ok "${domain}"; then
    remove_test_defaults "${domain}"
  fi
}

test_app_exit_signals() {
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

test_app_cleanup_on_exit() {
  local cleanup
  printf -v cleanup 'remove_test_app %q && rm -rf -- %q' "$1" "$2"
  trap "${cleanup}" EXIT
  test_app_exit_signals
}
