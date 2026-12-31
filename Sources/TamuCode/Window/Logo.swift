import AppKit

/// The official logos of languages and tools, for the files that belong to them. Where they come from and on what
/// terms is listed in `design/logos/README.md`: only those are here whose owners allow it or do not speak of it.
/// The drawings are packed into the executable (`LogoData`, made by `scripts/make-logos.sh`).
enum Logo: String, CaseIterable, Sendable {
    case angular, bash, bun, clojure, cpp, css, cypress, deno, dotnet, elixir, elm, erlang, eslint, fortran, fsharp
    case gleam, go, godot, haskell, html5, javascript, jest, jupyter, kotlin, lua, markdown, nim, nix, node, nuxt, ocaml
    case perl, php, pnpm, prettier, prisma, pug, pytest, python, r, rollup, ruby, rust, scala, solidity
    case storybook, svelte, svg, toml, vite, vitest, wasm, webpack, yarn, zig

    /// The dark ones, which have another drawing for dark mode
    var hasDarkVersion: Bool { [.bash, .cypress, .rust, .solidity].contains(self) }

    /// The drawing. Unpacked each time, in a tenth of a millisecond, and not kept: an icon is drawn once and then read
    /// from the cache (`IconCache`).
    func image(dark: Bool) -> NSImage? {
        guard let packed = Data(base64Encoded: LogoData.packed),
              let text = try? (packed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        let start = Data((rawValue + (dark && hasDarkVersion ? "~dark" : "") + " ").utf8)
        return text.split(separator: UInt8(ascii: "\n")).first { $0.starts(with: start) }
            .flatMap { NSImage(data: Data($0.dropFirst(start.count))) }
    }
}
