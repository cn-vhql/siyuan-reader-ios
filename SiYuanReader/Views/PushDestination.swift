import SwiftUI

/// 把一次 push 的「触发」和「链接实体」分开。
///
/// **为什么需要这个东西**：iOS 15 的 `NavigationView` + `NavigationLink` 有一个
/// 反复被踩到的坑——链接一旦放在 `LazyVGrid` / `List` / `ForEach` 里，
/// 父视图只要重绘一次（`@Published` 变化、下拉刷新、阅读进度回调…），
/// 懒容器就可能重新构造这一行，`NavigationLink` 的身份随之改变，
/// 表现就是「点进去闪一下又弹回上一页」。
///
/// 本项目里这个重绘是**必然发生**的：`ShelfView` 观察 `ReadingProgress`，
/// 而 `ReaderView` 会写阅读进度 → 书架重绘。
/// 所以只要 push 的瞬间书架重绘，就有一部分书会闪退（哪些书取决于
/// 那一行当时是否在 `LazyVGrid` 的可视区/缓存区里，所以是「部分」）。
///
/// 解法：格子里只放 `Button`，点击时改一个 `@State`；
/// 真正的 `NavigationLink` 挂在根视图的 `background` 上——它不参与懒回收，
/// 身份恒定，重绘也不会被销毁。
///
/// ## 为什么 destination 要包一层 `PushContent`
///
/// 最初的写法是：
///
/// ```swift
/// destination: {
///   if let target = item ?? lastItem { destination(target) } else { EmptyView() }
/// }
/// ```
///
/// `@ViewBuilder` 会把这条 `if/else` 变成 `_ConditionalContent<Destination, EmptyView>`。
/// 出栈时 `item` 变 nil、`lastItem` 仍在，两个分支的**类型不同**，
/// SwiftUI 认为是「换了另一个目的地」，于是在转场动画未结束时重建导航栈——
/// iOS 15 上就表现为**已经推入的页面自己弹回上一层**（用户看到的是
/// 「点进正文闪一下又退回扉页」，比最初的问题更靠里一层）。
///
/// 现在 destination 恒定返回 `PushContent`（类型固定），分支只发生在它**内部**：
/// 类型不再切换，导航栈就不会被重建。
struct PushDestination<Item: Hashable, Destination: View>: View {
  @Binding var item: Item?
  let destination: (Item) -> Destination

  @State private var lastItem: Item?

  var body: some View {
    NavigationLink(
      isActive: Binding(
        get: { item != nil },
        set: { isActive in
          if !isActive { item = nil }
        }
      ),
      destination: {
        // 类型恒为 `PushContent`，`item`/`lastItem` 的取舍在它内部完成。
        // 出栈动画期间 item 已 nil，用 lastItem 撑住，避免内容塌成空白。
        PushContent(target: item ?? lastItem, destination: destination)
      },
      label: { EmptyView() }
    )
    .onChange(of: item) { newValue in
      if let newValue { lastItem = newValue }
    }
  }
}

/// `PushDestination` 的目的地容器。
///
/// 存在的唯一理由是**让 `NavigationLink` 的 destination 闭包返回一个类型稳定的视图**，
/// 见 `PushDestination` 的文档。这里出现的 `if/else` 只影响 `PushContent` 内部，
/// 不会改变 `NavigationLink` 看到的 destination 类型。
private struct PushContent<Item, Destination: View>: View {
  let target: Item?
  let destination: (Item) -> Destination

  var body: some View {
    Group {
      if let target {
        destination(target)
      } else {
        // 兜底：正常情况下不会走到（item 与 lastItem 不会同时为 nil，
        // 除非调用方在初始化后立刻把 item 置 nil）。给一个透明占位而不是
        // EmptyView，避免 SwiftUI 把整个 destination 判为空而重建栈。
        Color.clear
      }
    }
  }
}

extension View {
  /// 在 `background` 挂一个由 `item` 驱动的 push 目标。
  ///
  /// 用法：本页格子里写 `Button { push = .some(...) } label: { ... }`，
  /// 再对整个视图 `.pushDestination($push) { target in ... }`。
  func pushDestination<Item: Hashable, Destination: View>(
    _ item: Binding<Item?>,
    @ViewBuilder destination: @escaping (Item) -> Destination
  ) -> some View {
    background(PushDestination(item: item, destination: destination))
  }
}
