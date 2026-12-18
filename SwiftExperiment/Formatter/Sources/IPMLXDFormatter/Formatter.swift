import Foundation
import SwiftFormat
@_cdecl("ipmlxd_swift_format")
public func ipmlxdSwiftFormat(_ input: UnsafePointer<CChar>?, _ output: UnsafePointer<CChar>?) -> Int32 {
    guard let input, let output else { return 1 }
    do {
        let sourceURL = URL(fileURLWithPath: String(cString: input))
        let destination = URL(fileURLWithPath: String(cString: output))
        let formatter = SwiftFormatter(configuration: Configuration())
        var formatted = ""
        try formatter.format(contentsOf: sourceURL, to: &formatted)
        try formatted.write(to: destination, atomically: true, encoding: .utf8)
        return 0
    } catch { return 2 }
}
