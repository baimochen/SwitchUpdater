import Darwin
import Foundation

public enum DirectoryCleaner {
    private static let systemJunkDirectories: Set<String> = [
        ".trashes",
        ".spotlight-v100",
        ".fseventsd",
        ".temporaryitems",
        "__macosx"
    ]

    public static func removeMacJunk(at rootURL: URL) -> CleanSummary {
        var dotUnderscoreCount = 0
        var dsStoreCount = 0
        var systemTrashCount = 0

        walkAndClean(
            directoryPath: rootURL.path,
            dotUnderscoreCount: &dotUnderscoreCount,
            dsStoreCount: &dsStoreCount,
            systemTrashCount: &systemTrashCount
        )

        return CleanSummary(
            removedDotUnderscoreCount: dotUnderscoreCount,
            removedDSStoreCount: dsStoreCount,
            removedSystemTrashCount: systemTrashCount,
            xattrCleared: false,
            dotCleanRan: false
        )
    }

    private static func walkAndClean(
        directoryPath: String,
        dotUnderscoreCount: inout Int,
        dsStoreCount: inout Int,
        systemTrashCount: inout Int
    ) {
        guard let dir = opendir(directoryPath) else { return }
        var childNames: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX)) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            childNames.append(name)
        }
        closedir(dir)

        let fm = FileManager.default
        for name in childNames {
            let childPath = (directoryPath as NSString).appendingPathComponent(name)
            let lower = name.lowercased()

            var statBuf = stat()
            guard lstat(childPath, &statBuf) == 0 else { continue }
            let isDir = (statBuf.st_mode & S_IFMT) == S_IFDIR
            let isLink = (statBuf.st_mode & S_IFMT) == S_IFLNK

            if systemJunkDirectories.contains(lower) {
                if (try? fm.removeItem(atPath: childPath)) != nil {
                    systemTrashCount += 1
                }
                continue
            }

            if name.hasPrefix("._") {
                if unlink(childPath) == 0 || (try? fm.removeItem(atPath: childPath)) != nil {
                    dotUnderscoreCount += 1
                }
                continue
            }

            if lower == ".ds_store" {
                if unlink(childPath) == 0 || (try? fm.removeItem(atPath: childPath)) != nil {
                    dsStoreCount += 1
                }
                continue
            }

            if isDir && !isLink {
                walkAndClean(
                    directoryPath: childPath,
                    dotUnderscoreCount: &dotUnderscoreCount,
                    dsStoreCount: &dsStoreCount,
                    systemTrashCount: &systemTrashCount
                )
            }
        }
    }
}
