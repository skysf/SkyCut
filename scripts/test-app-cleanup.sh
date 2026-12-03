#!/bin/bash
# What check, render and smoke scripts may delete, overwrite and stop, and how a run owns its identity. The two rules
# (docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md; docs/build/build-and-packaging.md, "Installed copies on the
# developer Mac"), each kept here once and pinned by checks/test-app-cleanup.sh:
#  1. A run deletes, overwrites or stops only its own things: what is in a folder it made (a fresh `mktemp -d`, a folder it
#     claimed with test_claim_folder, a session folder test_session_folder marked), a test identity's data through
#     remove_test_app_folders, and processes it started, matched by their executable's path as plain text (stop_test_app).
#  2. Two runs never share an identity. A launcher whose id no other process needs takes a new one per run (test_app_run_id);
#     one whose id others need (the smokes' drivers find the app by it; the in-process smoke is always SrtFlowDev) holds it
#     (test_identity_hold): it refuses to start while another run holds it, and deletes its data only while holding it.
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
  lower="$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z')"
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

# A test identity's data folders: its stores, its URL cache and cookie store, and the window state macOS saved for it. The
# only code in scripts/ and checks/ that deletes anything under ~/Library's data folders (checks/test-app-cleanup.sh scans).
remove_test_app_folders() {
  local home="${TEST_DEFAULTS_HOME:-${HOME:?}}"
  test_app_folders_ok "$1" || return 0
  rm -rf -- "${home}/Library/Application Support/$1" "${home}/Library/Caches/$1" "${home}/Library/HTTPStorages/$1" \
    "${home}/Library/Saved Application State/$1.savedState"
}

# The bundle id a bundle's plist names (empty when it names none): only for remove_test_app's note, never to decide.
test_app_plist_id() {
  [ -f "$1/Contents/Info.plist" ] || return 0
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

# remove_test_app <bundle> <id>: unregisters and deletes the bundle, then deletes the data folders and (a check or render
# app's) preferences of <id>, the identity this run assigned. A bundle there that names another id is removed all the same,
# but that id's data stays: a stale bundle never decides whose data goes. An empty <id>: this run's app keeps nothing in the
# login home (the E2E apps run with a fixture home), or another run holds the identity, so nothing there is deleted.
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
# "|" is syntax: a folder named like "a|.|b" matches every process, the user's SkyCut included.
test_app_literal() {
  printf '%s' "$1" | LC_ALL=C sed 's/[][\.*^$+?(){}|]/\\&/g'
}

# Stops the processes whose command line holds this executable's path (as plain text: also under /private/var for /var), and
# waits until they are gone (a kill after 10 s). The only pkill in scripts/ and checks/. Always returns 0: a cleanup goes on.
stop_test_app() {
  local pattern waited=0
  [ -n "$1" ] || return 0
  pattern="$(test_app_literal "$1")"
  pkill -f -- "${pattern}" 2>/dev/null || return 0
  while pgrep -f -- "${pattern}" >/dev/null 2>&1; do
    waited=$((waited + 1))
    if [ "${waited}" -eq 50 ]; then pkill -9 -f -- "${pattern}" 2>/dev/null || true; fi
    if [ "${waited}" -ge 60 ]; then echo "✗ ${1} is still running" >&2; return 0; fi
    sleep 0.2
  done
}

test_app_exit_signals() {
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# test_app_cleanup_on_exit <bundle> <root> <id>: at exit, remove_test_app <bundle> <id>, then <root>. <bundle> sits straight
# in <root>, the run's own fresh `mktemp -d` (checks/test-app-cleanup.sh pins the callers), and <id> is the identity the run
# assigned (test_app_run_id). Nothing on disk decides what goes.
test_app_cleanup_on_exit() {
  local cleanup name="${1#"$2"/}"
  if [ -z "$2" ] || [ "$2" = / ] || [ "${name}" = "$1" ]; then
    echo "✗ test_app_cleanup_on_exit: the bundle ${1} is not in the run's own root ${2}" >&2
    return 2
  fi
  case "${name}" in
    ''|.|..|*/*) echo "✗ test_app_cleanup_on_exit: the bundle ${1} is not straight in the run's own root ${2}" >&2; return 2 ;;
  esac
  if ! test_app_folders_ok "$3"; then
    echo "✗ test_app_cleanup_on_exit: '${3}' is not a test identity" >&2
    return 2
  fi
  printf -v cleanup 'remove_test_app %q %q; rm -rf -- %q' "$1" "$3" "$2"
  trap "${cleanup}" EXIT
  test_app_exit_signals
}

# ---- Rule 2, an identity per run ----

# test_app_run_id <base>: prints this run's own identity, <base>.run<pid of this script>, for a launcher whose id no other
# process needs (a check or render app, a probe). It first clears what finished runs of <base> left (test_app_sweep_runs).
test_app_run_id() {
  local id="$1.run$$"
  if ! test_app_folders_ok "${id}"; then
    echo "✗ test_app_run_id: not a test identity: ${id}" >&2
    return 2
  fi
  test_app_sweep_runs "$1"
  printf '%s' "${id}"
}

# The data folders and preferences that earlier runs of <base> left in the home (a run killed before its exit hook): only
# ids <base>.run<pid> whose script is gone (a pid in use, even by another process now, keeps them), whose app no longer
# runs, and that nothing wrote for 10 minutes (cfprefsd writes late). A run still going is never touched.
test_app_sweep_runs() {
  local base="$1" home="${TEST_DEFAULTS_HOME:-${HOME:?}}" entry name pid
  for entry in "${home}/Library/Preferences/${base}".run*.plist "${home}/Library/Application Support/${base}".run* \
    "${home}/Library/Caches/${base}".run* "${home}/Library/HTTPStorages/${base}".run* \
    "${home}/Library/Saved Application State/${base}".run*.savedState; do
    [ -e "${entry}" ] || continue
    name="${entry##*/}"
    name="${name%.plist}"
    name="${name%.savedState}"
    pid="${name#"${base}".run}"
    case "${pid}" in ''|*[!0-9]*) continue ;; esac
    if kill -0 "${pid}" 2>/dev/null || test_identity_app_runs "${name}"; then continue; fi
    if [ -n "$(find "${entry}" -mmin -10 -print -quit 2>/dev/null)" ]; then continue; fi
    remove_test_app_folders "${name}"
    if test_defaults_domain_ok "${name}"; then delete_test_defaults_now "${name}"; fi
  done
}

# ---- Rule 1, folders a run makes ----

# test_folder_path_ok <folder>: a folder named without a "." or ".." part, refused before anything is made. Past a "..",
# `mkdir -p` would make folders the claim then refuses, and past a symlinked folder a ".." names another folder than the one
# claimed. The callers drop every trailing slash first.
test_folder_path_ok() {
  case "/$1/" in
    //) echo "✗ No folder given." >&2; return 1 ;;
    */./*|*/../*) echo "✗ ${1} has a \".\" or \"..\" part: give the folder's plain path (nothing was made)." >&2; return 1 ;;
  esac
}

# test_claim_folder <folder>: makes the parents, then claims <folder> itself with an exclusive mkdir. It fails when anything
# is there already (or made by another run first), so all a run writes in it is its own.
test_claim_folder() {
  local folder="$1"
  while [ "${folder}" != "${folder%/}" ] && [ "${folder}" != / ]; do folder="${folder%/}"; done
  test_folder_path_ok "${folder}" || return 2
  mkdir -p -- "$(dirname -- "${folder}")" || return 2
  if ! mkdir -- "${folder}" 2>/dev/null; then
    echo "✗ ${folder} already exists: give a new folder (nothing in one that exists is written, overwritten or deleted)." >&2
    return 2
  fi
}

# test_session_folder <folder>: a folder a tool keeps from one command to the next (a smoke session's, a measurement run's)
# is its own: claimed here and marked with a session name, or carrying that mark already. Any other folder is refused (2):
# a session never writes, overwrites or deletes anything in a folder these scripts did not make.
test_session_folder() {
  local folder="$1"
  while [ "${folder}" != "${folder%/}" ] && [ "${folder}" != / ]; do folder="${folder%/}"; done
  test_folder_path_ok "${folder}" || return 2
  if [ -e "${folder}" ] || [ -L "${folder}" ]; then
    test_folder_made "${folder}" && return 0
    echo "✗ ${folder} exists and is not a session folder these scripts made: give a new folder." >&2
    return 2
  fi
  test_claim_folder "${folder}" || return 2
  test_folder_mark "${folder}"
}

# test_folder_mark <folder>: marks a folder this run just claimed as one these scripts made, with a name of its own (a
# session's name). test_folder_made <folder>: the folder is one these scripts made and marked; the smoke drivers and the
# in-process smoke take nothing else.
test_folder_mark() {
  printf 'made %s\n' "$(uuidgen)" > "${1%/}/.skycut-test-session"
}

test_folder_made() {
  local folder="${1%/}" mark="${1%/}/.skycut-test-session"
  [ -n "${folder}" ] && [ -d "${folder}" ] && [ ! -L "${folder}" ] && [ -f "${mark}" ] && [ ! -L "${mark}" ] && [ -s "${mark}" ]
}

# The session's name, which its identity hold records: the mark's text (empty for a folder that is not a session's).
test_session_name() {
  cat -- "${1%/}/.skycut-test-session" 2>/dev/null || true
}

# test_session_command <folder>: this command has its session to itself while it runs. Another command of the same session
# (a second terminal on the same folder) is refused (2) until this one ends; the lock of a command that is gone is taken over.
test_session_command() {
  test_lock "${1%/}/.skycut-test-session.busy" 0 && return 0
  echo "✗ Another command of the session in ${1%/} is still running: let it finish." >&2
  return 2
}

# test_lock <folder> <seconds>: takes the lock folder for this shell ($$), waiting up to <seconds>. A lock whose process is
# gone, or one left half made for 5 s, is taken over. (Not shlock: on macOS it never takes over a lock whose process is gone.)
test_lock() {
  local lock="$1" tries=0 owner
  until mkdir -- "${lock}" 2>/dev/null; do
    owner="$(cat -- "${lock}/pid" 2>/dev/null || true)"
    case "${owner}" in
      ''|*[!0-9]*) [ -n "$(find "${lock}" -maxdepth 0 -mtime -5s 2>/dev/null)" ] || rm -rf -- "${lock}" ;;
      *) kill -0 "${owner}" 2>/dev/null || rm -rf -- "${lock}" ;;
    esac
    [ -e "${lock}" ] || continue # taken over: try again at once
    tries=$((tries + 1))
    [ "${tries}" -le $(( $2 * 5 )) ] || return 1
    sleep 0.2
  done
  printf '%s\n' "$$" > "${lock}/pid"
}

# test_unlock <folder>: drops the lock if this shell has it.
test_unlock() {
  if [ "$(cat -- "$1/pid" 2>/dev/null || true)" = "$$" ]; then rm -rf -- "$1"; fi
}

# ---- Rule 2, an identity other processes need: one run holds it at a time ----

# The holds: one folder per identity in macOS's per-user temporary folder (getconf DARWIN_USER_TEMP_DIR), never a caller's
# TMPDIR, so two terminals with different TMPDIRs still see each other's holds. No such folder: nothing is held (1).
test_identity_holds() {
  local folder
  folder="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || true)"
  case "${folder}" in
    /*) ;;
    *) echo "✗ macOS gave no per-user temporary folder (getconf DARWIN_USER_TEMP_DIR) to hold identities in" >&2; return 1 ;;
  esac
  folder="${folder%/}/skycut-test-identities"
  mkdir -p -- "${folder}" || return 1
  printf '%s' "${folder}"
}

# An app with this bundle id runs: LaunchServices lists every app started in this login session, by hand or by a script.
test_identity_app_runs() {
  case "$(lsappinfo find "bundleID=$1" 2>/dev/null || true)" in
    *ASN:*) return 0 ;;
  esac
  return 1
}

# Runs "$@" holding the holds' mutex (test_lock), so no two runs decide at once.
test_identity_mutex() {
  local holds="$1" status=0
  shift
  if ! test_lock "${holds}/.mutex" 30; then
    echo "✗ ${holds}/.mutex stayed taken for 30 s" >&2
    return 1
  fi
  "$@" || status=$?
  test_unlock "${holds}/.mutex"
  return "${status}"
}

# Under the mutex: <run> takes the hold <hold> on <id>, or has it already. 2 when another run holds it and is still going (the
# pid it left runs, or an app with <id> does), or when no run holds it but an app with <id> runs (by hand, an older script).
test_identity_take() {
  local hold="$1" id="$2" run="$3" holder="" pid="" where=""
  if [ -d "${hold}" ]; then
    holder="$(cat -- "${hold}/run" 2>/dev/null || true)"
    pid="$(cat -- "${hold}/pid" 2>/dev/null || true)"
    where="$(cat -- "${hold}/where" 2>/dev/null || true)"
    if [ "${holder}" = "${run}" ]; then
      printf '%s\n' "$$" > "${hold}/pid"
      return 0
    fi
    case "${pid}" in ''|*[!0-9]*) pid="" ;; esac
    if { [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null; } || test_identity_app_runs "${id}"; then
      echo "✗ ${id} is in use by another run (${where:-${holder}}): let it stop, or give this run another identity." >&2
      return 2
    fi
    rm -rf -- "${hold}"
  elif test_identity_app_runs "${id}"; then
    echo "✗ An app with the id ${id} runs that no script holds (one started by hand, or by an older script): quit it first." >&2
    return 2
  fi
  mkdir -- "${hold}" && printf '%s\n' "${run}" > "${hold}/run" && printf '%s\n' "$$" > "${hold}/pid" \
    && printf '%s\n' "${4:-${run}}" > "${hold}/where"
}

# test_identity_hold <id> <run> [<where>]: <run> (the session's name, or "in-process <pid>") holds <id>: 0 when taken now or
# held already, 2 (nothing touched) when another run has it, 1 when there is nowhere to hold it. <where> is for messages.
test_identity_hold() {
  local holds
  if ! test_app_folders_ok "$1" || [ -z "$2" ]; then
    echo "✗ test_identity_hold: '${1}' is not a test identity, or no run was named" >&2
    return 1
  fi
  holds="$(test_identity_holds)" || return 1
  test_identity_mutex "${holds}" test_identity_take "${holds}/$1" "$1" "$2" "${3:-}"
}

test_identity_drop() {
  [ "$(cat -- "$1/run" 2>/dev/null || true)" = "$2" ] || return 0
  rm -rf -- "$1"
}

# test_identity_release <id> <run>: drops the hold when <run> has it; anyone else's stays.
test_identity_release() {
  local holds
  test_app_folders_ok "$1" || return 0
  holds="$(test_identity_holds)" || return 0
  test_identity_mutex "${holds}" test_identity_drop "${holds}/$1" "$2" || true
}

# test_identity_held_by <id> <run>: <run> holds <id> right now.
test_identity_held_by() {
  local holds
  test_app_folders_ok "$1" || return 1
  holds="$(test_identity_holds)" || return 1
  [ -n "$2" ] && [ "$(cat -- "${holds}/$1/run" 2>/dev/null || true)" = "$2" ]
}

# test_identity_mine <id> <run>: 0 when this run may delete <id>'s data, keychain item and preferences now: it holds <id>
# (taking it when it is free or left by a run that is gone) and no app with <id> runs any more (stop this run's own app
# first). Otherwise 2, with a line saying why the data stays.
test_identity_mine() {
  local waited=0
  if ! test_identity_hold "$1" "$2"; then
    echo "Left the data of ${1} alone: another run holds it." >&2
    return 2
  fi
  while test_identity_app_runs "$1"; do
    waited=$((waited + 1))
    if [ "${waited}" -ge 25 ]; then
      echo "Left the data of ${1} alone: an app with that id still runs." >&2
      return 2
    fi
    sleep 0.2
  done
}
