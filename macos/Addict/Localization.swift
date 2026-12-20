import AddictBridge
import Foundation

/// The text in the language of the interface, with each value in place of its
/// `{name}`. The key is the English text. Pass a literal: the Rust test
/// `catalogs` reads the keys from these sources and looks them up in
/// `crates/addict-core/locale`.
nonisolated func tr(_ key: String, _ values: [String: String] = [:]) -> String {
    translate(key: key, values: values)
}
