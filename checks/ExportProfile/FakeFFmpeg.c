// A stand-in for SkyCut's bundled ffmpeg in the orphan sweep checks (checks/ExportProfile/OrphanSweepChecks.swift):
// scripts/check-export-profile.sh compiles it into the check app's own Contents/Helpers/ffmpeg, and the check copies it into
// a few made-up bundles. It sleeps for argv[1] seconds, so one a failed check leaves behind ends by itself soon. (The check
// makes it ignore SIGTERM, like an ffmpeg stuck in its filter graph, with `trap '' TERM` before the exec.) A copy of
// /bin/sleep can't stand in: macOS kills a platform binary run from outside the system volume.
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv) {
    sleep(argc > 1 ? (unsigned)atoi(argv[1]) : 20);
    return 0;
}
