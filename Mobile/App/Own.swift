import SwiftUI

/// What a view remembers for itself. The same as `@State`, which needs a plug-in that only comes with Xcode.
@propertyWrapper struct Own<T>: DynamicProperty {
    final class Box: ObservableObject { @Published var value: T; init(_ v: T) { value = v } }
    @StateObject private var box: Box
    init(wrappedValue: @autoclosure @escaping () -> T) { _box = StateObject(wrappedValue: Box(wrappedValue())) }
    init() where T: ExpressibleByNilLiteral { _box = StateObject(wrappedValue: Box(nil)) }
    var wrappedValue: T { get { box.value } nonmutating set { box.value = newValue } }
    var projectedValue: Binding<T> { $box.value }
}
