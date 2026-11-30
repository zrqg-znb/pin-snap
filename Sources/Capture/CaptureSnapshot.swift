import Cocoa

/// 截图来源元数据。仅保存本地应用/窗口/屏幕描述，不保存进程内容或网络信息。
struct CaptureSourceMetadata: Codable, Equatable {
    var applicationName: String?
    var bundleIdentifier: String?
    var windowTitle: String?
    var screenName: String?
    var displayID: UInt32?

    var summary: String {
        let app = applicationName?.isEmpty == false ? applicationName! : "未知应用"
        let window = windowTitle?.isEmpty == false ? " · \(windowTitle!)" : ""
        return app + window
    }
}

struct CaptureSnapshot {
    let image: CGImage
    let pixelSize: CGSize
    let screenFrame: NSRect
    let scale: CGFloat
    let source: CaptureSourceMetadata?

    init(image: CGImage, pixelSize: CGSize, screenFrame: NSRect, scale: CGFloat,
         source: CaptureSourceMetadata? = nil) {
        self.image = image
        self.pixelSize = pixelSize
        self.screenFrame = screenFrame
        self.scale = scale
        self.source = source
    }

    var pointSize: NSSize { NSSize(width: pixelSize.width / scale, height: pixelSize.height / scale) }
}
