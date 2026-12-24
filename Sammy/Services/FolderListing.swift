import Darwin
import Foundation

/// Lists one folder with everything the disk tools need, in one call to macOS for many files at a
/// time (`getattrlistbulk`). Asking for each file by itself is what makes a whole-disk walk slow.
/// It only reads names, sizes, and dates; no file is opened.
nonisolated enum FolderListing {
    enum Kind: Sendable {
        case file, folder, link
        /// A named pipe, socket, or device.
        case other
    }

    struct Entry: Sendable {
        let name: String
        let kind: Kind
        /// Bytes on disk, resource fork included.
        let size: Int64
        /// Bytes of content.
        let length: Int64
        let modified: Date?
        let isHidden: Bool
        /// Kept only in iCloud or another cloud. Listing such a folder would download it.
        let isInCloudOnly: Bool
    }

    static func path(_ name: String, in folder: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    /// The volume a folder is on, or nil when it isn't there.
    static func volume(of path: String) -> dev_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_dev : nil
    }

    /// What's in the folder at `path`, in no order. Nil when it can't be read. A folder on a
    /// volume other than `volume`, like a disk image mounted inside, gives an empty list and
    /// `isElsewhere`.
    static func read(_ path: String, on volume: dev_t? = nil) -> (entries: [Entry], isElsewhere: Bool)? {
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        defer { close(folder) }
        if let volume {
            var info = stat()
            guard fstat(folder, &info) == 0 else { return nil }
            guard info.st_dev == volume else { return ([], true) }
        }

        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(bitPattern: ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FLAGS)
        wanted.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE) | attrgroup_t(ATTR_FILE_DATALENGTH)

        var entries: [Entry] = []
        return withUnsafeTemporaryAllocation(byteCount: 128 * 1024, alignment: 8) { buffer in
            while true {
                let count = getattrlistbulk(folder, &wanted, buffer.baseAddress!, buffer.count, UInt64(FSOPT_PACK_INVAL_ATTRS))
                if count == 0 { return (entries, false) }
                guard count > 0 else { return nil }
                var start = 0
                for _ in 0..<count {
                    let length = Int(buffer.loadUnaligned(fromByteOffset: start, as: UInt32.self))
                    if let entry = entry(UnsafeRawBufferPointer(rebasing: buffer[start..<(start + length)])) { entries.append(entry) }
                    start += length
                }
            }
        }
    }

    /// One entry: its length, which attributes came back, then each attribute in the order of its
    /// bit, packed on 4 bytes. `FSOPT_PACK_INVAL_ATTRS` keeps the places fixed.
    private static func entry(_ bytes: UnsafeRawBufferPointer) -> Entry? {
        var offset = MemoryLayout<UInt32>.size + MemoryLayout<attribute_set_t>.size
        func next<T>(_ type: T.Type) -> T {
            defer { offset += MemoryLayout<T>.size }
            return bytes.loadUnaligned(fromByteOffset: offset, as: type)
        }
        guard next(UInt32.self) == 0 else { return nil }
        let nameStart = offset
        let reference = next(attrreference_t.self)
        let type = next(fsobj_type_t.self)
        let modified = next(timespec.self)
        let flags = next(UInt32.self)

        let start = nameStart + Int(reference.attr_dataoffset)
        let end = start + max(Int(reference.attr_length) - 1, 0)
        guard start >= 0, end <= bytes.count else { return nil }
        let name = String(decoding: bytes[start..<end], as: UTF8.self)

        let kind: Kind = switch type {
        case VREG.rawValue: .file
        case VDIR.rawValue: .folder
        case VLNK.rawValue: .link
        default: .other
        }
        let isFile = kind == .file
        let size = isFile ? next(off_t.self) : 0
        let length = isFile ? next(off_t.self) : 0
        return Entry(
            name: name, kind: kind, size: size, length: length,
            modified: modified.tv_sec == 0 ? nil : Date(timeIntervalSince1970: Double(modified.tv_sec) + Double(modified.tv_nsec) / 1_000_000_000),
            isHidden: name.hasPrefix(".") || flags & UInt32(UF_HIDDEN) != 0,
            isInCloudOnly: flags & UInt32(SF_DATALESS) != 0
        )
    }

    /// Bytes the volume at `path` itself holds, without the other volumes that share its disk.
    static func spaceUsed(by path: String) -> Int64? {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        return withUnsafeTemporaryAllocation(byteCount: 64, alignment: 8) { buffer in
            guard getattrlist(path, &wanted, buffer.baseAddress!, buffer.count, 0) == 0 else { return nil }
            let used = buffer.loadUnaligned(fromByteOffset: 4, as: off_t.self)
            return used > 0 ? used : nil
        }
    }
}
