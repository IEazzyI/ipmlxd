// SPDX-License-Identifier: AGPL-3.0-only
// Standalone experiment, intentionally not linked with ipmlxd's LLVM 19.
import SwiftUI
import UniformTypeIdentifiers
import Foundation
import Darwin

private let basicSource = "public func calculate() -> Int { 21 * 2 }"
private let uiSource = """
import SwiftUI
@main struct Demo: App {
    var body: some Scene {
        WindowGroup { Text("SwiftUI built on iPhone!") }
    }
}
"""

private func runNativeFrontend(_ args: [String], log: URL) -> Int32 {
    let allocated = args.map { strdup($0) }
    defer { allocated.forEach { free($0) } }
    guard allocated.allSatisfy({ $0 != nil }) else { return 127 }
    let pointers: [UnsafePointer<CChar>?] = allocated.map { $0.map { UnsafePointer($0) } }
    return pointers.withUnsafeBufferPointer { buffer in
        log.path.withCString { path in
            otc_frontend(Int32(buffer.count), buffer.baseAddress, path)
        }
    }
}

private func compileProbe(source: String, sdk: URL) -> String {
    let scoped = sdk.startAccessingSecurityScopedResource()
    defer { if scoped { sdk.stopAccessingSecurityScopedResource() } }
    let fm = FileManager.default
    let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let work = docs.appendingPathComponent("SwiftProbe", isDirectory: true)
    let input = work.appendingPathComponent("Demo.swift")
    let output = work.appendingPathComponent("Demo.o")
    let log = work.appendingPathComponent("frontend.log")
    guard let resources = Bundle.main.url(forResource: "SwiftResources", withExtension: nil),
          fm.fileExists(atPath: sdk.appendingPathComponent("usr/lib/swift").path) else {
        return "FAIL: Select a complete iPhoneOS SDK with Swift modules. Use the SDK matching Swift 6.4.2 (Xcode 27.2)."
    }
    do {
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        for url in [output, log] where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try source.write(to: input, atomically: true, encoding: .utf8)
        let cache = work.appendingPathComponent("ModuleCache", isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let args = [
            "-emit-object", "-parse-as-library", "-module-name", "Demo",
            "-target", "arm64-apple-ios17.0", "-sdk", sdk.path,
            "-resource-dir", resources.path, "-module-cache-path", cache.path,
            input.path, "-o", output.path
        ]
        let rc = runNativeFrontend(args, log: log)
        let diagnostic = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        guard rc == 0, let data = try? Data(contentsOf: output), data.count >= 32 else {
            return "FAIL: Swift frontend exit \(rc)\n\(diagnostic)"
        }
        let bytes = [UInt8](data.prefix(16))
        func word(_ index: Int) -> UInt32 {
            UInt32(bytes[index]) | UInt32(bytes[index+1]) << 8 | UInt32(bytes[index+2]) << 16 | UInt32(bytes[index+3]) << 24
        }
        guard word(0) == 0xfeedfacf, word(4) == 0x0100000c, word(12) == 1 else {
            return "FAIL: output is not an ARM64 Mach-O object.\n\(diagnostic)"
        }
        return "PASS: native Swift frontend -> ARM64 object (\(data.count) bytes)\n\(output.path)\n\(diagnostic)"
    } catch {
        return "FAIL: \(error.localizedDescription)"
    }
}

@main struct SwiftProbeApp: App {
    var body: some Scene { WindowGroup { ProbeView() } }
}
struct ProbeView: View {
    @State private var source = basicSource
    @State private var sdk: URL?
    @State private var importing = false
    @State private var busy = false
    @State private var log = "Select an iPhoneOS SDK folder. This experiment compiles source to an object; it does not yet link or package the generated application."
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Button(sdk?.lastPathComponent ?? "Import SDK folder") { importing = true }
                    .disabled(busy)
                HStack {
                    Button("Swift") { source = basicSource }
                    Button("SwiftUI") { source = uiSource }
                    Spacer()
                    Button("Compile") {
                        guard let sdk else { return }
                        let snapshot = source
                        busy = true; log = "Compiling locally…"
                        DispatchQueue.global(qos: .userInitiated).async {
                            let result = compileProbe(source: snapshot, sdk: sdk)
                            DispatchQueue.main.async { log = result; busy = false }
                        }
                    }.disabled(sdk == nil || busy)
                }.disabled(busy)
                TextEditor(text: $source).font(.system(.body, design: .monospaced)).disabled(busy)
                ScrollView {
                    Text(log).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 110, maxHeight: 210)
                if busy { ProgressView() }
            }.padding().navigationTitle("ipmlxd Swift Lab")
        }.fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): sdk = url; log = "SDK selected: \(url.lastPathComponent)"
            case .failure(let error): log = error.localizedDescription
            }
        }
    }
}
