import Cocoa

// 必须先注册默认值：AppDelegate 的属性初始化会创建 ScreenshotHistoryStore，
// 而它在 init 阶段就会按保留策略裁剪历史。晚于这里注册就会用错误策略删用户数据。
Preferences.registerDefaults()

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
// .accessory：常驻菜单栏，不占 Dock。
application.setActivationPolicy(.accessory)
application.run()
