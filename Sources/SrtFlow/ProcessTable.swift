import Darwin
import Foundation

// MARK: - What a process is, as the kernel says (read only)
//
// What it does: reads one process's parent, user, start time, executable path and short name (`proc_pidinfo`,
// `proc_pidpath`), and lists every pid on the Mac (`proc_listpids`). A pid together with its start time names one process:
// a pid that exits can be given to a new process later, the start time never repeats for it. The executable path is the one
// the kernel resolves (`/private/tmp/…`, not `/tmp/…`); when the executable has been deleted it can't be read (nil).
// What it doesn't: decide anything (OrphanedFFmpeg) or signal anything (OrphanedFFmpegSweep). Only the launch sweep lists
// every process (`records()`); the checks read single processes they started themselves (`record(_:)`) and never list.
// Rules: docs/architecture/blocking-media-reads.md "ffmpeg never outlives SkyCut".

/// One process, read from the kernel at one moment.
struct ProcessRecord: Equatable, Sendable {
    let pid: pid_t
    let parent: pid_t
    let user: uid_t
    /// When it started, in microseconds since 1970: with `pid`, which process this is.
    let started: UInt64
    /// Its executable as the kernel reports it; nil when that can't be read (deleted, or another user's protected process).
    let executable: String?
    /// The kernel's short name for it: the executable's name, at most 16 characters (readable when the path is not).
    let name: String
}

enum ProcessTable {
    /// One process now; nil when there is none with this pid, it has already exited (a zombie its parent has not waited
    /// for yet), or it can't be read at all.
    static func record(_ pid: pid_t) -> ProcessRecord? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_pid == UInt32(pid),
              info.pbi_status != UInt32(SZOMB) else { return nil }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        let name = withUnsafeBytes(of: info.pbi_comm) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return ProcessRecord(
            pid: pid, parent: pid_t(info.pbi_ppid), user: info.pbi_uid,
            started: UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec),
            executable: length > 0 ? String(cString: path) : nil, name: name
        )
    }

    /// Every process on the Mac that can be read now. Only the launch sweep calls this (checks/file-io-off-main-wiring.sh).
    static func records() -> [ProcessRecord] {
        pids().compactMap(record)
    }

    private static func pids() -> [pid_t] {
        let needed = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard needed > 0 else { return [] }
        // Room for processes started between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(needed) / MemoryLayout<pid_t>.stride + 64)
        let filled = pids.withUnsafeMutableBytes { proc_listpids(UInt32(PROC_ALL_PIDS), 0, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled) / MemoryLayout<pid_t>.stride).filter { $0 > 0 }
    }
}
