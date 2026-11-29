import Darwin
import Foundation

// Some local connectors send a generic SDK name. Identify the two Doubao hosts by the
// bundle containing the helper's own parent. This is a display hint, never an authorization.
public enum MCPLocalClient {
    public static let doubaoParentName: String? = {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(getppid(), &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return doubaoName(containing: URL(fileURLWithPath: String(cString: buffer)))
    }()

    public static func doubaoName(containing executable: URL,
                                  bundleID: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }) -> String? {
        var directory = executable.deletingLastPathComponent()
        while !directory.path.isEmpty, directory.path != "/" {
            if directory.pathExtension == "app" {
                switch bundleID(directory) {
                case "com.work.pc.doubao": return "Doubao Work"
                case "com.bot.pc.doubao": return "Doubao Desktop"
                default: break
                }
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }
}
