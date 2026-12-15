// SwiftUI 宏的属性包装器替身（见 scripts/typecheck.sh）。
//
// `@State` / `@Binding` / `@EnvironmentObject` 等在真 Xcode 里是宏，编译它们需要
// SwiftUIMacros 插件。这里用签名兼容的 propertyWrapper 顶替，让 `swiftc -typecheck`
// 不必加载宏插件也能通过——被检查代码本身一个字都不改。
//
// 唯一差异在运行时行为（这些桩从不被执行），类型层面完全对齐：
// - `projectedValue` 仍然产出 `Binding<Value>`，所以 `$foo` 写法照常检查
// - `@FocusState` 的 `projectedValue` 产出 `FocusState<Value>.Binding`，
//   因为它要喂给 `.focused(_:equals:)`，那里的参数类型就是它
// - `@Environment(\.keyPath)` 用 keyPath 初始化，求值刻意写成 `fatalError`：
//   `EnvironmentValues` 没有公开的 KeyPath 下标，而类型检查不需要真值

import SwiftUI

/// `@State` 的替身。
///
/// **必须用引用盒子 + `nonmutating set`**：真 SwiftUI 的 `@State` 允许在
/// 非 `mutating` 的 `func body(content:)` 里赋值（`isActive = true`）。
/// 若桩写成 `public var wrappedValue: Value`，Swift 会按值语义要求
/// `mutating`，于是每个 `ViewModifier` 里的 `@State` 赋值都误报
/// “cannot assign to property: 'self' is immutable”。
final class StubBox<Value> {
  var value: Value
  init(_ value: Value) { self.value = value }
}

@propertyWrapper
public struct StubState<Value> {
  private let box: StubBox<Value>
  public var wrappedValue: Value {
    get { box.value }
    nonmutating set { box.value = newValue }
  }
  public var projectedValue: Binding<Value> { fatalError("typecheck-only shim") }
  public init(wrappedValue: Value) { box = StubBox(wrappedValue) }
}

@propertyWrapper
public struct StubObserved<Value> {
  public var wrappedValue: Value {
    get { fatalError("typecheck-only shim") }
  }
  public var projectedValue: Binding<Value> { fatalError("typecheck-only shim") }
  public init(wrappedValue: Value) { _ = wrappedValue }
}

/// `@EnvironmentObject` 的替身。
///
/// 必须与 `StubObserved` 分开：`@EnvironmentObject` 不写初始值（由
/// `.environmentObject(_:)` 注入），所以只要 `init()`；若两者共用一个类型，
/// 它的成员初始化器会退化成「收 propertyWrapper 实例」，
/// 于是 `ChapterListView(root:notebookName:store:)` 这类真实调用会报假错。
@propertyWrapper
public struct StubEnvObject<Value> {
  public var wrappedValue: Value {
    get { fatalError("typecheck-only shim") }
  }
  public var projectedValue: Binding<Value> { fatalError("typecheck-only shim") }
  public init() {}
}

@propertyWrapper
public struct StubEnv<Value> {
  public var wrappedValue: Value {
    get { fatalError("typecheck-only shim") }
  }
  public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
    // 不求值：`EnvironmentValues` 只提供 `EnvironmentKey` 类型下标，没有 KeyPath 下标。
    _ = keyPath
  }
}

/// `FocusState` 在真 SwiftUI 里要求 `Value: Hashable`（`.focused(_:equals:)` 要比较值），
/// 所以桩也带上同样的约束——否则桩会比真实现宽松，检查就不严格了。
@propertyWrapper
public struct StubFocus<Value: Hashable> {
  public var wrappedValue: Value {
    get { fatalError("typecheck-only shim") }
    nonmutating set { fatalError("typecheck-only shim") }
  }
  public var projectedValue: FocusState<Value>.Binding { fatalError("typecheck-only shim") }
  public init() {}
}

@propertyWrapper
public struct StubAppStorage<Value> {
  public var wrappedValue: Value
  public var projectedValue: Binding<Value> { fatalError("typecheck-only shim") }
  public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}

// MARK: - 关于 iOS-only API

// `navigationBarHidden` / `navigationBarTrailing` / `textInputAutocapitalization` /
// `UIViewRepresentable` 等在 macOS SDK 里要么标 unavailable、要么不存在。
//
// **不要在这里给它们加替身。** 正确的做法是 `scripts/typecheck.sh` 里的
// `-Xfrontend -disable-availability-checking`：它让可用性诊断根本不产生，
// 于是检查能跑完全部文件。逐个加替身是打地鼠——每出现一个新符号就漏一次，
// 而漏一次的表现是「本地通过、CI 报错」（见 typecheck.sh 头部第 3 条）。
