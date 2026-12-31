// Writes the logos of a folder into one Swift file, compressed.
// Usage: swift scripts/pack-logos.swift <folder of .svg> <out.swift>
// One line for each logo, its name, a space and its SVG; all lines together are compressed with LZFSE and written in
// Base64. LZMA makes it 4 KB smaller, and takes 1 to 2 ms instead of 0.1 to read, which is done for each icon drawn.
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: pack-logos.swift <folder> <out.swift>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: args[1])
let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "svg" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
let lines = try files.map { file in
    let svg = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline).joined(separator: " ")
    return file.deletingPathExtension().lastPathComponent + " " + svg
}
let text = Data(lines.joined(separator: "\n").utf8)
let packed = try (text as NSData).compressed(using: .lzfse).base64EncodedString()
try """
// Made by scripts/make-logos.sh from design/logos, where the sources and the licenses of the logos are listed.
// Do not edit.
enum LogoData {
    static let packed = "\(packed)"
}

""".write(toFile: args[2], atomically: true, encoding: .utf8)
print("Wrote \(args[2]): \(files.count) logos, \(text.count) bytes, \(packed.utf8.count) packed")
