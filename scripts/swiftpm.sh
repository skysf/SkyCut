# Sourced, never run on its own: `swiftpm <build|run|test|package> [arguments…]` runs
# `swift <command> --build-system native [arguments…]`. It is how every script in scripts/ and checks/ calls SwiftPM.
#
# Why (docs/build/build-and-packaging.md, "SwiftPM's build system"; the case:
# docs/bugfixes/2026-12-10-swiftpm-default-build-system.md): Xcode 27.2 (Swift 6.4.2) builds with SwiftPM's new default
# build system, swiftbuild. Its products go to another folder (.build/out/Products/Debug), with no Modules/ folder and no
# <Target>.build/*.o, so the checks that compile or link against .build fail ("no such module"), and the old products
# at .build/arm64-apple-macosx/debug stay behind, stale. CI's Xcode 26.6 (Swift 6.3.3) builds native by default. Pinning
# native keeps this Mac, CI and the release build on one build system, and keeps a build and its `--show-bin-path` on
# one folder.
#
# - Usage, after the script's `cd` to the repository root: `. scripts/swiftpm.sh`, then for example
#   `swiftpm build --arch arm64 --product SrtFlow`, `BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"` or
#   `swiftpm run --arch arm64 SrtFlowCoreChecks`. A script elsewhere sources it by its path from "$0".
# - It runs `swift` from PATH (checks/MCP/SmokeLauncherCases.py puts a fake one there) and returns swift's status.
# - Swift 6.4's `swift build` and `swift package` print a deprecation warning for `native` on stderr, once per call
#   (`swift run` prints none). stdout, a bin path for example, stays clean. The day a toolchain drops `native`, every
#   call fails with SwiftPM's own error: then supporting swiftbuild's layout becomes a task (the build doc says what it
#   takes), not a flag to delete.
# - A caller's own --build-system is refused: SwiftPM takes the last one it is given.
# - Runs under /bin/bash 3.2 with set -euo pipefail (CI and check-all.sh use it): only "$@", never an array, since bash
#   3.2 calls an empty array unbound.
# checks/native-local-checks.sh pins every SwiftPM call in scripts/, checks/ and .github/workflows/, and runs this function
# against a fake swift.
swiftpm() {
  local command="${1:-}" argument
  case "${command}" in
    build | run | test | package) shift ;;
    *)
      echo "✗ swiftpm: the first argument must be build, run, test or package, not「${command}」(scripts/swiftpm.sh)" >&2
      return 2
      ;;
  esac
  for argument in "$@"; do
    case "${argument}" in
      --build-system | --build-system=*)
        echo "✗ swiftpm ${command}: the build system is pinned to native here; drop ${argument} (scripts/swiftpm.sh)" >&2
        return 2
        ;;
    esac
  done
  swift "${command}" --build-system native "$@"
}
