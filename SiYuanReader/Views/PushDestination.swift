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
/// 而 `ReaderView.onAppear` 会写阅读进度 → 书架重绘。
/// 所以只要 push 的瞬间书架重绘，就有一部分书会闪退（哪些书取决于
/// 那一行当时是否在 `LazyVGrid` 的可视区/缓存区里，所以是「部分」）。
///
/// 解法：格子里只放 `Button`，点击时改一个 `@State`；
/// 真正的 `NavigationLink` 挂在根视图的 `background` 上——它不参与懒回收，
/// 身份恒定，重绘也不会被销毁。搜索入口（`showSearch`）一直是这么做的，
/// 所以它从来没闪回；这里把同一套做法抽成可复用组件。
///
/// 关于 `lastItem`：出栈时 `item` 变 nil，但转场还没结束。
/// 如果此时把 destination 换成 `EmptyView`，iOS 15 会再弹一次（白闪一下）。
/// 所以留一份「最近一次推入的目标」，让 destination 在出栈动画期间保持有内容。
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
        // `item ?? lastItem`：正常 push 时有 item；出栈动画期间 item 已 nil，
        // 用 lastItem 兜住，避免 destination 塌成 EmptyView。
        if let target = item ?? lastItem {
          destination(target)
        } else {
          EmptyView()
        }
      },
      label: { EmptyView() }
    )
    .onChange(of: item) { newValue in
      if let newValue { lastItem = newValue }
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
