// macOS SDK 里**完全不存在**的 iOS-only SwiftUI 成员。
//
// 与「标了 unavailable」不同：`-Xfrontend -disable-availability-checking`
// 治不了这一类——符号根本不在 SDK 里，编译器报的是
// `value of type 'X' has no member 'y'`，而它同样会让后续检查中断。
//
// 实测（macOS 26 SDK）需要补的是这六个：
//   .textInputAutocapitalization(_:)  .keyboardType(_:)  .navigationViewStyle(_:)
//   .navigationBarTitleDisplayMode(_:)  .navigationBarHidden(_:)
//   ToolbarItem(placement: .navigationBarTrailing)
// 其余（`.autocorrectionDisabled` / `.listRowInsets` / `.listRowBackground` /
// `.submitLabel` / `.onSubmit` / `.listStyle`）在 macOS 上都有，不必补。
//
// 这些扩展只参与类型检查，从不被打包进 App（`typecheck.sh` 才带这个文件）。
// 签名往宽里写：`View` 上的修饰符一律返回 `self`，参数类型用泛型或已有桩类型，
// 这样任何调用点都能通过，而不必为每种参数再补一个重载。

import SwiftUI

/// 参数用小组举而不是 `Never`：`Never` 没有成员，`.never` / `.URL` 这类
/// 前导点写法会报「type 'Never' has no member ...」。枚举把可能用到的
/// case 都列出来即可——这些值从不被读取。
enum StubAutocapitalization { case never, words, sentences, characters }
enum StubNavigationViewStyle { case stack, columns }
enum StubTitleDisplayMode { case inline, large, automatic }
struct StubKeyboardType {
  static var URL: StubKeyboardType { .init() }
  static var asciiCapable: StubKeyboardType { .init() }
  static var defaultType: StubKeyboardType { .init() }
}

extension View {
  func textInputAutocapitalization(_ style: StubAutocapitalization?) -> some View { self }
  func keyboardType(_ type: StubKeyboardType) -> some View { self }
  func navigationViewStyle(_ style: StubNavigationViewStyle) -> some View { self }
  func navigationBarTitleDisplayMode(_ mode: StubTitleDisplayMode) -> some View { self }
  func navigationBarHidden(_ hidden: Bool) -> some View { self }
}

extension ToolbarItemPlacement {
  /// `.navigationBarTrailing` 是 iOS-only 别名（macOS 上是 `.primaryAction`）。
  static var navigationBarTrailing: ToolbarItemPlacement { .primaryAction }
}

// MARK: - UIViewRepresentable

// 与上面不同：`UIViewRepresentable` **在 macOS 的 SwiftUI 里没有替代品**，
// 不是「不存在某个成员」而是整个协议缺失，所以只能自己声明一份等价协议。
//
// 三个坑（全部实测）：
// 1. `Context` 必须能写出 `context.coordinator`——用泛型结构而不是
//    `typealias Context = Self.Context` 那种自引用写法。
// 2. 默认 `Coordinator = Never` 时不该强迫每个实现都写 `makeCoordinator()`，
//    所以 `makeCoordinator() -> Never` 放在 extension 里（`Never` 无值可返回）。
// 3. 必须补 `body`，否则 `associatedtype` 满足了、`View` 的 `body` 仍缺，
//    报「does not conform to protocol 'View'」。
//
// `typecheck.sh` 用 `sed` 把 `: UIViewRepresentable {` 改写成
// `: StubUIViewRepresentable {`（注意：**不用 `\b`**，BSD sed 不支持）。
public struct StubRepContext<R: StubUIViewRepresentable> {
  public var coordinator: R.Coordinator { fatalError("typecheck-only shim") }
  public init() {}
}

public struct StubRepUpdateContext<R: StubUIViewRepresentable> {
  public init() {}
}

public protocol StubUIViewRepresentable: View {
  associatedtype UIViewType
  associatedtype Coordinator = Never
  typealias Context = StubRepContext<Self>
  func makeCoordinator() -> Coordinator
  func makeUIView(context: Context) -> UIViewType
  func updateUIView(_ uiView: UIViewType, context: Context)
  func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator)
}

public extension StubUIViewRepresentable {
  func makeCoordinator() -> Never { fatalError("typecheck-only shim") }
  func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator) {}
  var body: EmptyView { EmptyView() }
}

// MARK: - WebKit 的 iOS-only 成员

// `WKWebView` / `WKWebViewConfiguration` 在 macOS 上存在，但少了几个 iOS-only
// 成员。`-disable-availability-checking` 治不了「成员不存在」，只能补扩展。

import WebKit

/// 真 WebKit 里 `dataDetectorTypes` 的类型是 `OptionSet`；这里只需能写出 `[]`。
struct WKDataDetectorTypes: OptionSet {
  let rawValue: UInt
  init(rawValue: UInt) { self.rawValue = rawValue }
}

extension WKWebViewConfiguration {
  var allowsInlineMediaPlayback: Bool {
    get { false }
    set { _ = newValue }
  }
  var dataDetectorTypes: WKDataDetectorTypes {
    get { [] }
    set { _ = newValue }
  }
}

extension WKWebView {
  /// macOS 上 `backgroundColor` 不在 `WKWebView` 上（`isOpaque` 也不是可写属性，
  /// 但 `-disable-availability-checking` 已让 `isOpaque = false` 那行通过）。
  var backgroundColor: NSColor? {
    get { nil }
    set { _ = newValue }
  }
}

/// `webView.scrollView` 在 macOS 上是 `NSScrollView`，没有
/// `contentInsetAdjustmentBehavior`（iOS 才有）。
extension NSScrollView {
  var contentInsetAdjustmentBehavior: StubInsetAdjustmentBehavior {
    get { .never }
    set { _ = newValue }
  }
}

enum StubInsetAdjustmentBehavior { case always, never, automatic, scrollableAxes }

// `isOpaque` 在 macOS 的 NSView 上只读，而 WKWebView 在 iOS 上可写。
extension WKWebView {
  /// `webView.isOpaque = false` 在 iOS 合法，macOS 的 NSView 上只读。
  /// `typecheck.sh` 把它改写成 `.setOpaque(false)`。
  func setOpaque(_ value: Bool) {}
}

/// macOS 的 `WKWebView` 没有 `scrollView`（iOS-only）。
extension WKWebView {
  var scrollView: NSScrollView { NSScrollView() }
}
