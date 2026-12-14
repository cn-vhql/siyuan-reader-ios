import UIKit
import WebKit

/// 代理思源 `/assets/*` 图片。
///
/// 思源的静态资源必须带 `Authorization` 头（无 token 返回 401），而 `<img src>` 无法附加请求头，
/// 因此注册自定义 scheme `siyuan-asset://`，由原生侧转发并在 WebView 内替换相对图片路径。
final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {
  static let scheme = "siyuan-asset"

  /// 一个请求的状态盒子。
  ///
  /// 不用 `ObjectIdentifier(urlSchemeTask)` 直接当键并另存一个 `stopped` 集合：
  /// urlSchemeTask 释放后地址会被复用，`stopped` 里的陈旧条目会让**下一个**请求被误判为已停止。
  /// 每个请求持有一个独立盒子，生命周期与请求绑定，不存在复用歧义。
  private final class PendingRequest {
    var task: URLSessionDataTask?
    var cancelled = false
  }

  private let api: SiYuanAPI
  private var requests: [ObjectIdentifier: PendingRequest] = [:]
  private let lock = NSLock()

  init(api: SiYuanAPI) {
    self.api = api
  }

  func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
    guard let requested = urlSchemeTask.request.url else {
      urlSchemeTask.didFailWithError(APIError.badURL("asset url"))
      return
    }

    // siyuan-asset://assets/xxx.png → host="assets", percentEncodedPath="/xxx.png"
    // 拼回思源真实路径 /assets/xxx.png。
    //
    // 用 percentEncodedPath（而非 path）保持百分号编码原样：中文/空格文件名若先解码
    // 再拼 URL 会失败。注意 `URL.percentEncodedPath` 是 iOS 16 API；本项目最低 iOS 15，
    // 必须走 URLComponents（`percentEncodedPath`/`percentEncodedQuery` 自 iOS 7 起可用）。
    let components = URLComponents(url: requested, resolvingAgainstBaseURL: false)
    let encodedPath = components?.percentEncodedPath ?? ""
    var path = encodedPath.isEmpty ? "/" : encodedPath
    if !path.hasPrefix("/") { path = "/" + path }

    if let host = requested.host, !host.isEmpty, host != "assets" {
      path = "/" + host + path
    }
    if !path.hasPrefix("/assets/") && path != "/assets" {
      path = "/assets" + path
    }
    if let query = components?.percentEncodedQuery, !query.isEmpty {
      path += "?" + query
    }

    guard let url = URL(string: path, relativeTo: api.server.baseURL) else {
      urlSchemeTask.didFailWithError(APIError.badURL(path))
      return
    }

    var request = URLRequest(url: url, timeoutInterval: 25)
    request.setValue("Token \(api.server.token)", forHTTPHeaderField: "Authorization")

    let key = ObjectIdentifier(urlSchemeTask)
    let box = PendingRequest()
    // 先登记再建请求：否则 stop 可能发生在「已 start、尚未登记」的窗口里，
    // stop 查不到盒子就不会取消，回调仍会打到已停止的 task 上导致 WebKit 崩进程。
    lock.lock()
    requests[key] = box
    lock.unlock()

    let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
      // 一次性判定并摘除盒子：已 stop 则静默丢弃，绝不回调。
      // 停止后再回调 didReceive/didFinish/didFail 会让 WebKit 抛
      // NSInternalInconsistencyException 直接崩掉进程。
      guard let self, self.claim(key) else { return }

      if let error {
        urlSchemeTask.didFailWithError(error)
        return
      }
      guard let data, let http = response as? HTTPURLResponse else {
        urlSchemeTask.didFailWithError(APIError.decoding("asset 响应异常"))
        return
      }
      guard (200..<300).contains(http.statusCode) else {
        urlSchemeTask.didFailWithError(APIError.http(http.statusCode))
        return
      }

      let mime = http.mimeType ?? AssetSchemeHandler.mimeType(forPath: path)
      // 必须是 HTTPURLResponse：WebKit 对自定义 scheme 也会校验状态行，
      // 纯 URLResponse 在部分系统版本上会被判为失败。
      let httpResponse = HTTPURLResponse(
        url: requested,
        statusCode: 200,
        httpVersion: "HTTP/1.1",
        headerFields: [
          "Content-Type": mime,
          "Content-Length": String(data.count),
          "Cache-Control": "public, max-age=86400"
        ]
      )
      guard let httpResponse else {
        urlSchemeTask.didFailWithError(APIError.decoding("构造响应失败"))
        return
      }

      urlSchemeTask.didReceive(httpResponse)
      urlSchemeTask.didReceive(data)
      urlSchemeTask.didFinish()
    }

    // 拆箱赋值也要在锁内：stop 可能已在此刻把盒子摘走并置 cancelled，
    // 那时不能再 resume，直接丢掉任务即可（回调用 claim 也会拦住）。
    lock.lock()
    guard requests[key] === box, !box.cancelled else {
      lock.unlock()
      task.cancel()
      return
    }
    box.task = task
    lock.unlock()
    task.resume()
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
    let key = ObjectIdentifier(urlSchemeTask)
    lock.lock()
    let box = requests.removeValue(forKey: key)
    box?.cancelled = true
    lock.unlock()
    box?.task?.cancel()
  }

  /// 原子地【判定未取消 + 摘除盒子】。返回 false 表示该请求已被 stop，禁止再回调。
  private func claim(_ key: ObjectIdentifier) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard let box = requests.removeValue(forKey: key), !box.cancelled else { return false }
    return true
  }

  private static func mimeType(forPath path: String) -> String {
    let ext = (path as NSString).pathExtension.lowercased()
    switch ext {
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "gif": return "image/gif"
    case "webp": return "image/webp"
    case "svg": return "image/svg+xml"
    case "pdf": return "application/pdf"
    case "mp4": return "video/mp4"
    case "webm": return "video/webm"
    case "mp3": return "audio/mpeg"
    default: return "application/octet-stream"
    }
  }
}
