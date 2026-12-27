import Foundation
public func greeting() -> String {
    Bundle.module.localizedString(forKey: "hello", value: nil, table: nil)
}
