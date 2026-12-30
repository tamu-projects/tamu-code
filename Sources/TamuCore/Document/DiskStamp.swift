import CommonCrypto
import Foundation

/// What `stat` says about a file: a cheap way to notice that it may have changed. Equal stamps do not prove equal
/// content (a file can be rewritten in place with its date put back), so a save compares the content instead.
package struct DiskStamp: Hashable, Sendable {
    package let modifiedSeconds: Int
    package let modifiedNanoseconds: Int
    package let size: Int
    /// The inode. An atomic replacement changes it even when the date and the size stay the same
    package let fileNumber: UInt64
    /// The permission bits
    package let mode: mode_t

    /// nil when there is no file. Symbolic links are followed: loading, comparing and saving all work on the
    /// target, so the stamp has to describe the same file.
    package init?(_ url: URL) {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        modifiedSeconds = st.st_mtimespec.tv_sec
        modifiedNanoseconds = st.st_mtimespec.tv_nsec
        size = Int(st.st_size)
        fileNumber = UInt64(st.st_ino)
        mode = st.st_mode & 0o7777
    }
}

/// SHA-256 of file contents, used to tell whether the file on disk is still the version that was loaded.
package enum FileDigest {
    package static func sha256(_ data: Data) -> Data {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG($0.count), &out) }
        return Data(out)
    }

    /// A digest as text, in lower case: 64 characters that can be the name of a file
    package static func hex(_ digest: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: digest.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }

    /// Reads the file in pieces, so there is no size limit. nil when it cannot be read.
    package static func sha256(contentsOf url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        while true {
            // nil for a read error, false at the end of the file
            let more: Bool? = autoreleasepool {
                do {
                    guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
                    chunk.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG($0.count)) }
                    return true
                } catch {
                    return nil
                }
            }
            guard let more else { return nil }
            if !more { break }
        }
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&out, &context)
        return Data(out)
    }
}
