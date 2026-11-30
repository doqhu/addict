KeyboardShortcuts 3.1.0, upstream revision `772133d`.
The package includes the upstream MIT license.

Addict owns the recorder views and the package owns its hot keys and event
monitors on the main actor. Their deinitializers run the same cleanup via
`MainActor.assumeIsolated` to avoid the isolated-deinit executor trampoline
on the macOS 15 runtime. The SwiftUI coordinator also opts out of its
implicit isolated deinitializer because it has no cleanup body. See [Swift PR 85204](https://github.com/swiftlang/swift/pull/85204).
