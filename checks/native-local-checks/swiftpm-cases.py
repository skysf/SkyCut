"""The scanner's own cases (swiftpm-calls.py --self-test, run by checks/native-local-checks.sh every time).

Each case is a small file: where the scanner must report a SwiftPM call that doesn't pin the native build system (the
lines listed), or must stay quiet (no lines). The red ones are the forms a call can take (B116's brief: xcrun, a variable
for swift, continuation lines, swift package, dynamic subcommands, Python and Swift spawns, workflows); the green ones
are the mentions the repository really has (progress messages, grep patterns, comments, the interpreter) and the
pinned forms. A new way around the scanner becomes a red case here first.
"""

SH, WF, PY, SW = "scripts/case.sh", ".github/workflows/case.yml", "checks/case.py", "checks/case.swift"
SOURCED = ". scripts/swiftpm.sh\n"

RED = [
    ("a bare build", SH, "swift build --arch arm64\n", [1]),
    ("a bin path in $( )", SH, 'BUILD_DIR="$(swift build --arch arm64 --show-bin-path)"\n', [1]),
    ("captured output", SH, 'OUT="$(swift build --arch arm64 --product SrtFlow 2>&1)" || exit 1\n', [1]),
    ("run_check", SH, 'run_check "core" swift run --arch arm64 SrtFlowCoreChecks\n', [1]),
    ("xcrun", SH, "xcrun swift build -c release\n", [1]),
    ("xcrun with options", SH, "xcrun --sdk macosx swift test\n", [1]),
    ("the driver by path", SH, "/usr/bin/swift build --arch arm64\n", [1]),
    ("a quoted path", SH, '"/usr/bin/swift" build\n', [1]),
    ("a path built from a variable", SH, '"${TOOLCHAIN}/usr/bin/swift" build --arch arm64\n', [1]),
    ("a variable for swift", SH, 'SWIFT=swift\n"$SWIFT" build --arch arm64\n', [2]),
    ("a braced variable", SH, "${SWIFT_BIN} run Foo\n", [1]),
    ("a continuation before build", SH, "swift \\\n  build --arch arm64\n", [1]),
    ("a continuation after build", SH, "swift build \\\n  --arch arm64\n", [1]),
    ("a quoted subcommand", SH, 'swift "${SUB}" --arch arm64\n', [1]),
    ("all arguments", SH, 'swift "$@"\n', [1]),
    ("swift package", SH, "swift package resolve\n", [1]),
    ("the swift-build tool", SH, "swift-build --arch arm64\n/usr/bin/swift-test\n", [1, 2]),
    ("another build system", SH, "swift build --build-system swiftbuild\n", [1]),
    ("the flag in a later command", SH, "swift build --arch arm64; echo --build-system native\n", [1]),
    ("the flag after a pipe", SH, "swift build | tee log --build-system native\n", [1]),
    ("if, !, command, exec, time, env", SH, "if swift build; then :; fi\n! swift build\ncommand swift build\n"
     "exec swift build\ntime swift build\nenv A=1 swift build\n", [1, 2, 3, 4, 5, 6]),
    ("a group and a subshell", SH, "{ swift build; }\n(swift build)\n", [1, 2]),
    ("cd in a substitution", SH, 'out="$(cd pkg && swift build 2>&1)"\n', [1]),
    ("backticks", SH, "x=`swift build --show-bin-path`\n", [1]),
    ("a substitution inside a message", SH, 'echo "bin: $(swift build --show-bin-path)"\n', [1]),
    ("$# and ${#x} are not comments", SH, "[ $# -gt 0 ] && swift build\nn=${#x}; swift build\n", [1, 2]),
    ("bash -c, sh -lc, eval", SH, 'bash -c "swift build --arch arm64"\nsh -lc \'swift run X\'\neval "swift test"\n',
     [1, 2, 3]),
    ("the helper given another system", SH, SOURCED + "swiftpm build --build-system swiftbuild\n", [2]),
    ("the helper never sourced", SH, "swiftpm build --arch arm64\n", [1]),
    ("the helper before its source line", SH, "swiftpm build\n" + SOURCED, [1]),
    ("a Python heredoc", SH, "python3 - <<'PY'\nimport subprocess\nsubprocess.run([\"swift\", \"build\"])\nPY\n", [3]),
    ("two targets in one call", SH, SOURCED + "swiftpm build --arch arm64 --target SrtFlowCore --target SrtFlowMCPKit\n", [2]),
    ("two products in one call", SH, "swift build --build-system native --product SrtFlow --product skycut-mcp\n", [1]),
    ("a second --build-system later", SH, "swift build --build-system native --arch arm64 --build-system swiftbuild\n", [1]),
    ("native twice, and = with another system", SH, "swift build --build-system native --build-system=native\n"
     "swift build --build-system=xcode\n", [1, 2]),
    ("a bin path before any build", SH, SOURCED + 'BUILD="$(swiftpm build --arch arm64 --show-bin-path)"\ncp "$BUILD/SrtFlow" a\n', [2]),
    ("a bin path before the build", SH, SOURCED + 'B="$(swiftpm build --arch arm64 --show-bin-path)"\nswiftpm build --arch arm64\n', [2]),
    ("a workflow line", WF, "jobs:\n  a:\n    steps:\n      - name: Build\n        run: swift build --arch arm64\n", [5]),
    ("a workflow line with a second system", WF, "steps:\n  - run: swift build --build-system native --arch arm64 "
     "--build-system swiftbuild\n", [2]),
    ("a Python list with two systems or two targets", PY, 'run(["swift", "build", "--build-system", "native", '
     '"--build-system", "swiftbuild"])\nrun(["swift", "build", "--build-system", "native", "--target", "A", "--target", "B"])\n', [1, 2]),
    ("a workflow block", WF, "steps:\n  - run: |\n      echo hi\n      swift build --arch arm64\n", [4]),
    ("Python argument lists", PY, 'subprocess.run(["swift", "build", "--arch", "arm64"])\n'
     'subprocess.run(["/usr/bin/swift", "run", "X"])\n', [1, 2]),
    ("a Python shell string", PY, 'os.system("swift build --arch arm64")\n', [1]),
    ("a Swift argument list", SW, 'process.arguments = ["swift", "run", "X"]\n', [1]),
    ("Swift by path", SW, 'p.executableURL = URL(fileURLWithPath: "/usr/bin/swift")\np.arguments = ["build"]\n', [1]),
]

GREEN = [
    ("the helper", SH, SOURCED + "swiftpm build --arch arm64\n"
     'BUILD_DIR="$(swiftpm build --arch arm64 --show-bin-path)"\nrun_check "core" swiftpm run --arch arm64 SrtFlowCoreChecks\n'),
    ("the helper by its path from $0, a build before the bin path", SH, '. "$(dirname "$0")/../../swiftpm.sh"\n'
     'assemble() {\n  built="$(cd "$repo" && swiftpm build --arch arm64 2>&1)" || exit 1\n'
     '  build="$(cd "$repo" && swiftpm build --arch arm64 --show-bin-path)"\n}\n'),
    ("one target per call, then the bin path", SH, SOURCED + "swiftpm build --arch arm64 --target SrtFlowCore\n"
     "swiftpm build --arch arm64 --target SrtFlowMCPKit\n" 'B="$(swiftpm build --arch arm64 --show-bin-path)"\n'),
    ("the flag written out", SH, "swift build --build-system native --arch arm64\nswift build --build-system=native\n"
     "swift build \\\n  --build-system native\n"),
    ("progress and failure messages", SH, 'echo "==> swift build -c release (arm64, -O)"\n'
     'fail "add a run_check line (swift run --arch arm64 <target>)"\n'),
    ("comments", SH, '# swift build --arch arm64\n  # BUILD_DIR="$(swift build --show-bin-path)"\necho ok # swift build\n'),
    ("patterns in single quotes", SH, "grep -nE 'swift (build|run)[^|]*>/dev/null' x\n"
     "in_order f 'echo \"==> swift build -c release (arm64, -O)\"'\n"),
    ("the interpreter and the version", SH, 'swift scripts/make-icon.swift "$ICONSET" >/dev/null\n'
     "swift -module-cache-path .build/c scripts/dmg/make-background.swift out\nswift --version\nxcrun -f swift\nwhich swift\n"),
    ("a case pattern and a parameter expansion", SH, 'case "${run}" in\n  "swift build"*) n=1 ;;\nesac\n'
     '[ "${run}" != "${run#swift build}" ]\n'),
    ("a heredoc that only writes a package", SH, "cat >Package.swift <<'EOF'\nlet package = Package(name: \"P\")\nEOF\n"),
    ("a here-string is no heredoc", SH, 'grep -c x <<<"${ROWS}"\nfail "swift build is the plain build"\n'),
    ("a variable holding a Swift source file", SH, 'forbid "no timer" \\\n  "${WINDOWS_SWIFT}" \'^[^/]*(Task\\.sleep)\'\n'),
    ("a Python pattern and comment", PY, 're.search(r"check-|swift (build|run|test)|npm", c)\n# swift build --arch arm64\n'),
    ("a Python list with the flag", PY, 'subprocess.run(["swift", "build", "--build-system", "native"])\n'),
    ("a Swift file extension", SW, 'guard url.pathExtension == "swift" else { continue }\n'),
    ("a workflow with the flag", WF, "steps:\n  - name: swift build\n    run: swift build --build-system native --arch arm64\n"),
]


def run(scan_type, scan_file, helper_text):
    """Runs every case; prints the ones that went wrong. The helper itself must be green too."""
    wrong = []
    cases = [(name, path, text, lines) for name, path, text, lines in RED]
    cases += [(name, path, text, []) for name, path, text in GREEN]
    cases.append(("scripts/swiftpm.sh itself", "scripts/swiftpm.sh", helper_text, []))
    for name, path, text, want in cases:
        scan = scan_type()
        scan_file(scan, path, text)
        got = sorted({line for _, line, _ in scan.findings})  # two rules on one line count once
        if got != sorted(want):
            wrong.append(f"✗ self-test「{name}」: reported lines {got}, expected {sorted(want)}")
    for line in wrong:
        print(line)
    if wrong:
        return 1
    print(f"✓ swiftpm-calls self-test: {len(RED)} forms red on the right lines, {len(GREEN) + 1} mentions and pinned forms green")
    return 0
