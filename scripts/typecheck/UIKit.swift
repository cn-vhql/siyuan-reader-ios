// UIKit 最小桩模块 —— 只用于在「只有 Command Line Tools、没有 Xcode」的 macOS 上
// 对工程做 `swiftc -typecheck`（见 scripts/typecheck.sh）。
//
// 这里只声明本项目实际用到的符号，签名与真 UIKit 一致，所以类型检查结论有效。
// **不要**在这里扩展出真正的运行时能力：它只参与类型检查，不参与打包。

@_exported import Foundation
@_exported import AppKit
@_exported import CoreGraphics

public typealias UIColor = NSColor

/// UIKit/CoreGraphics 里叫 `UIEdgeInsets`（UIKit 自己的定义），本项目只读 `.bottom`。
public struct UIEdgeInsets {
  public var top: CGFloat = 0
  public var left: CGFloat = 0
  public var bottom: CGFloat = 0
  public var right: CGFloat = 0
  public init() {}
}

public struct UITraitCollection {
  public enum UserInterfaceStyle { case unspecified, light, dark }
  public var userInterfaceStyle: UserInterfaceStyle { .light }
}

public extension NSColor {
  convenience init(rgb: UInt32) { self.init() }
  convenience init(dynamicProvider: @escaping (UITraitCollection) -> NSColor) {
    self.init()
  }

  /// `Color(.systemBackground)` 需要 `UIColor.systemBackground`。
  /// 桩里 `UIColor` 就是 `NSColor`，而 macOS 没有这个成员——
  /// 补一个只为让那个调用点通过类型检查（不通会连带挡住后面整个文件的检查）。
  static var systemBackground: NSColor { .white }
}

open class UITabBarAppearance: NSObject {
  public func configureWithOpaqueBackground() {}
  public var backgroundColor: NSColor?
  public var shadowColor: NSColor?
}

open class UINavigationBarAppearance: UITabBarAppearance {}

/// 仅用于 typecheck：真实 UIKit 里 `UIView` 是 `UIResponder` 子类，
/// 这里只需要声明本项目用到的少量成员（`performWithoutAnimation`、transform 等）。
/// 与 `UITraitCollection.UserInterfaceStyle` 同形的独立类型。
/// 真 UIKit 里这两个是**不同的**类型（`UIUserInterfaceStyle` 是 NS_ENUM，
/// 用在 `overrideUserInterfaceStyle` 上），混用会编译不过，所以桩里也分开声明。
public enum UIUserInterfaceStyle { case unspecified, light, dark }

open class UIResponder: NSObject {
  public var next: UIResponder? { nil }
}

open class UIView: UIResponder {
  public static func performWithoutAnimation(_ actionsWithoutAnimation: () -> Void) {
    actionsWithoutAnimation()
  }
  public var overrideUserInterfaceStyle: UIUserInterfaceStyle = .unspecified
  public var backgroundColor: UIColor?
  public var transform: CGAffineTransform = .identity
  public var isUserInteractionEnabled: Bool = true
  public var bounds: CGRect = .zero
  public var frame: CGRect = .zero
  public var superview: UIView?
  /// `SwipeBackEnabler` 靠 `didMoveToWindow` 判断自己是否已上屏。
  public var window: UIWindow? { nil }
  open func didMoveToWindow() {}
  /// 真实签名：`UIEdgeInsets`（CoreGraphics 里没有，这里声明一个同形同名的）
  public var safeAreaInsets: UIEdgeInsets { UIEdgeInsets() }
}

open class UITabBar: UIView {
  public static func appearance() -> UITabBar { UITabBar() }
  public var standardAppearance: UITabBarAppearance?
  public var scrollEdgeAppearance: UITabBarAppearance?
  public var isHidden: Bool = false
}

/// `UITableView` 只用到外观代理那一条（清掉 `List` 的系统分组底色），
/// 所以只声明 `appearance()` 与 `backgroundColor`。
open class UITableView: UIView {
  public static func appearance() -> UITableView { UITableView() }
}

open class UINavigationBar: NSObject {
  public static func appearance() -> UINavigationBar { UINavigationBar() }
  public var standardAppearance: UINavigationBarAppearance?
  public var scrollEdgeAppearance: UINavigationBarAppearance?
}

open class UIApplication: NSObject {
  public static let shared = UIApplication()
  public func open(_ url: URL) {}
  public var connectedScenes: Set<UIScene> { [] }
}

open class UIScene: NSObject {
  public enum ActivationState { case unattached, foregroundInactive, foregroundActive, background }
  public var activationState: ActivationState { .foregroundActive }
}

open class UIWindowScene: UIScene {
  public var windows: [UIWindow] { [] }
}

open class UIWindow: UIView {
  public var isKeyWindow: Bool { false }
  public var rootViewController: UIViewController?
}

open class UIViewController: UIResponder {
  public var children: [UIViewController] { [] }
  public var presentedViewController: UIViewController?
  /// 生命周期回调。`SwipeBackEnabler` 在 `viewDidAppear` 里接手势。
  open func viewDidAppear(_ animated: Bool) {}
  /// 沿响应链由 UIKit 填好。桩里恒为 nil，只参与类型检查。
  public var navigationController: UINavigationController? { nil }
}

open class UINavigationController: UIViewController {
  public var viewControllers: [UIViewController] { [] }
  public var interactivePopGestureRecognizer: UIGestureRecognizer? { nil }
}

open class UIGestureRecognizer: NSObject {
  public weak var delegate: UIGestureRecognizerDelegate?
  public var isEnabled: Bool = true
}

/// 真 UIKit 里这是 `@objc optional` 的代理协议；桩里用 extension 默认实现
/// 提供同名方法，效果等价（且允许实现方只覆写关心的方法）。
public protocol UIGestureRecognizerDelegate: NSObjectProtocol {}

public extension UIGestureRecognizerDelegate {
  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { true }
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool { false }
}

open class UITabBarController: UIViewController {
  public var tabBar: UITabBar { UITabBar() }
}

open class UIPasteboard: NSObject {
  public static let general = UIPasteboard()
  public var string: String?
}

// MARK: - WebKit 相关的最小声明

/// `WKWebViewConfiguration.dataDetectorTypes` 的类型。真 WebKit 里是
/// `OptionSet`；这里只需能写出 `[]` 与 `.all`。
public struct WKDataDetectorTypes: OptionSet {
  public let rawValue: UInt
  public init(rawValue: UInt) { self.rawValue = rawValue }
  public static let all = WKDataDetectorTypes(rawValue: 1)
}
