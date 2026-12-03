import SwiftUI

/// SwiftUI's `State` property wrapper, referenced as a type.
///
/// Recent SDKs declare `@State` as a macro whose implementation ships only with full Xcode,
/// so `@State` fails to build with the Command Line Tools alone. Using the struct through
/// this alias keeps the classic property-wrapper behaviour and builds with either toolchain.
typealias ViewState<Value> = SwiftUI.State<Value>
