import Cocoa
import Carbon
import CoreText
import Vision

enum SelfTest {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST"] == "1"
    }

    private static var failures: [String] = []

    /// 记录一条可判定的断言。strict 模式下失败会让进程以非 0 退出，
    /// 门禁脚本才能不依赖 grep 日志判断通过与否。
    static func check(_ name: String, _ ok: Bool, detail: @autoclosure () -> String = "") {
        if ok {
            NSLog("PinSnap self-test check: \(name) PASS")
        } else {
            failures.append(name)
            NSLog("PinSnap self-test check: \(name) FAIL \(detail())")
        }
    }

    /// 统一的收尾入口：替换原先散落的 NSApp.terminate(nil)。
    static func finish() {
        let strict = ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_STRICT"] == "1"
        NSLog("PinSnap self-test verdict failures=\(failures.count) strict=\(strict)")
        if strict && !failures.isEmpty {
            fflush(stderr)
            exit(2)
        }
        NSApp.terminate(nil)
    }

    static func run(coordinator: CaptureCoordinator, service: ScreenCaptureService) {
        guard isEnabled else { return }
        // 门禁自证：故意失败，strict 下必须以退出码 2 结束。
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SELFTEST_NEGATIVE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                check("negative-control", false, detail: "故意失败")
                finish()
            }
            return
        }
        // 设置底座：偏好往返、默认值、变更通知、设置窗口分区。
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                settingsProbe()
                finish()
            }
            return
        }
        // 中文识别率自证：生成一张中文测试卡，跑真实 OCR，按命中条数打分。
        // 不依赖屏幕内容，换机器也能得到同一个基准。
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_OCRACCURACY"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NSLog("PinSnap ocr accuracy: \(ocrAccuracyProbe())")
                finish()
            }
            return
        }
        // 1.4.2 放大镜/像素映射纯逻辑回归：不创建遮罩、不抓屏，只验证 Retina 坐标换算。
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_142"] == "1" {
            DispatchQueue.main.async {
                let result = pixelMappingProbe()
                NSLog("PinSnap 1.4.2 pixel mapping: \(result)")
                check("1.4.2.pixel-mapping", result.hasSuffix("ok=true"), detail: result)
                finish()
            }
            return
        }
        // 抓图耗时基准：BENCH=1 直接截图（冷启动），BENCH=2 先预热再截图。
        // 两者对比的就是「预热到底省了多少」这个数，不靠猜。
        if let bench = ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_BENCH"] {
            Task { @MainActor in
                guard let screen = NSScreen.screens.first else { finish(); return }
                if bench == "2" {
                    let start = CACurrentMediaTime()
                    await service.prewarm()
                    NSLog("PinSnap bench: prewarm \(ScreenCaptureService.ms(since: start))ms")
                }
                for run in 1...3 {
                    let start = CACurrentMediaTime()
                    _ = try? await service.snapshot(screen: screen)
                    NSLog("PinSnap bench: run\(run) \(ScreenCaptureService.ms(since: start))ms cache=\(service.hasWarmCache)")
                }
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SCREENS"] == "1" {
            Task { @MainActor in
                for screen in NSScreen.screens {
                    _ = try? await service.snapshot(screen: screen)
                }
                finish()
            }
            return
        }
        NSLog("PinSnap self-test: starting capture")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let index = Int(ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SCREEN_INDEX"] ?? "0") ?? 0
            if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_FASTDRAG"] == "1"
                || ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_CANCELDURINGCAPTURE"] == "1" {
                // 关键：不能用预设选区，否则直接进 editing，测不到 selecting 拖拽路径。
                coordinator.beginRegionCapture()
            } else if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_REGION"] == "1" {
                coordinator.beginRegionCaptureForTest(NSRect(x: 240, y: 220, width: 900, height: 560),
                                                      screenIndex: index)
            } else if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_PLACEHOLDER"] == "1" {
                // 走 selecting 阶段：没有工具栏挡住，转储出来的 alpha 才能直接反映遮罩本身。
                coordinator.beginRegionCapture()
            } else {
                // 全屏模式也支持指定屏幕，方便逐屏回归。
                let screens = NSScreen.screens
                coordinator.beginFullScreenCapture(on: screens.indices.contains(index) ? screens[index] : nil)
            }
        }
        // 占位期 vs 落位后：占位时窗口必须接近全透明（透出实时桌面，不能是黑屏）。
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_PLACEHOLDER"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.03) {
                NSLog("PinSnap placeholder frame: \(coordinator.autotestDumpWhole(to: "/tmp/pinsnap-placeholder.png"))")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.60) {
                NSLog("PinSnap loaded frame: \(coordinator.autotestDumpWhole(to: "/tmp/pinsnap-loaded.png"))")
                finish()
            }
            return
        }
        // 几何自证必须在打标注之前跑，保证比的是纯底图。
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.3) {
            NSLog("PinSnap self-test geometry: \(coordinator.autotestVerifyGeometry())")
            NSLog("PinSnap self-test selection resize: \(coordinator.autotestVerifySelectionResize())")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            coordinator.autotestSeedAnnotations()
            let result = coordinator.autotestExport(to: "/tmp/pinsnap-selftest.png")
            NSLog("PinSnap self-test export: \(result)")
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_DUMP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) {
                let result = coordinator.autotestDumpView(to: "/tmp/pinsnap-view.png")
                NSLog("PinSnap self-test view dump: \(result)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.3) {
                let result = coordinator.autotestDumpBase(to: "/tmp/pinsnap-base.png")
                NSLog("PinSnap self-test base dump: \(result)")
            }
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_TOOLBAR"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                coordinator.autotestSeedAnnotations()
                NSLog("PinSnap toolbar dump: \(coordinator.autotestDumpToolbar(to: "/tmp/pinsnap-toolbar-render.png"))")
                NSLog("PinSnap palette shape: \(coordinator.autotestDumpPalette(text: false, to: "/tmp/pinsnap-palette-shape.png"))")
                NSLog("PinSnap palette text: \(coordinator.autotestDumpPalette(text: true, to: "/tmp/pinsnap-palette-text.png"))")
                NSLog("PinSnap editor dump: \(coordinator.autotestDumpEditorRegion(to: "/tmp/pinsnap-editor-render.png"))")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_LINE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                let result = coordinator.autotestLineGeometry()
                NSLog("PinSnap line geometry: \(result)")
                check("line.geometry", result.hasSuffix("ok=true"), detail: result)
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SHAPE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                NSLog("PinSnap shape geometry: \(coordinator.autotestShapeGeometry())")
                NSLog("PinSnap shape toolbar: \(coordinator.autotestShapeToolbar())")
                coordinator.autotestSeedAnnotations()
                NSLog("PinSnap shape export: \(coordinator.autotestExport(to: "/tmp/pinsnap-shape-export.png"))")
                NSLog("PinSnap shape palette: \(coordinator.autotestDumpPalette(text: false, to: "/tmp/pinsnap-shape-palette.png"))")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_PALETTE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
                NSLog("PinSnap palette stability: \(coordinator.autotestPaletteStability())")
                NSLog("PinSnap palette shape: \(coordinator.autotestDumpPalette(text: false, to: "/tmp/pinsnap-palette-shape.png"))")
                NSLog("PinSnap palette text: \(coordinator.autotestDumpPalette(text: true, to: "/tmp/pinsnap-palette-text.png"))")
                NSLog("PinSnap toolbar dump: \(coordinator.autotestDumpToolbar(to: "/tmp/pinsnap-toolbar-render.png"))")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_CANCELDURINGCAPTURE"] == "1" {
            // 1.0s 触发截图，1.15s 底图还没回来就按 Esc；3.0s 底图回来时不能凭空复活编辑器。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                NSLog("PinSnap cancel-mid-capture: \(coordinator.autotestCancel())")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                NSLog("PinSnap cancel-mid-capture result: editorPresent=\(coordinator.hasEditor)")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_FASTDRAG"] == "1" {
            // 1.0s 触发区域截图；1.15s —— 抓图还没完成（冷启动 ~1.3s）——
            // 立刻模拟拖拽。修复后遮罩应已就绪并能直接画出选区。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                NSLog("PinSnap fastdrag: phase=\(coordinator.autotestPhaseName) editorPresent=\(coordinator.hasEditor)")
                NSLog("PinSnap fastdrag: \(coordinator.autotestSimulateDrag())")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                NSLog("PinSnap fastdrag after snapshot: phase=\(coordinator.autotestPhaseName) editorPresent=\(coordinator.hasEditor)")
                NSLog("PinSnap fastdrag dump: \(coordinator.autotestDumpEditorRegion(to: "/tmp/pinsnap-fastdrag.png"))")
                NSLog("PinSnap fastdrag export: \(coordinator.autotestExport(to: "/tmp/pinsnap-fastdrag-export.png"))")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_CANCEL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                NSLog("PinSnap self-test cancel: \(coordinator.autotestCancel())")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                NSLog("PinSnap self-test alive after cancel, editorPresent=\(coordinator.hasEditor)")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_PIN"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                NSLog("PinSnap self-test pin: \(coordinator.autotestPin())")
            }
            if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_ZOOM"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.4) {
                    // 锚点取窗口内 27%,63% 处，确保确实落在窗口内
                    NSLog("PinSnap self-test zoom x2: \(coordinator.autotestZoom(factor: 2, atRelative: 0.27, 0.63))")
                    NSLog("PinSnap self-test zoom x0.25: \(coordinator.autotestZoom(factor: 0.25, atRelative: 0.27, 0.63))")
                    NSLog("PinSnap self-test zoom reset: \(coordinator.autotestZoom(factor: 4, atRelative: 0.27, 0.63))")
                }
            }
            if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_CLOSE_ALL_PINS"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
                    NSLog("PinSnap self-test close-all: \(coordinator.autotestCloseAllPins())")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.8) {
                NSLog("PinSnap self-test alive after pin, pinned=\(coordinator.pinnedCount) memory=\(coordinator.pinnedMemoryBytes) editorPresent=\(coordinator.hasEditor)")
                if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_HOLD"] != "1" {
                    finish()
                }
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_CLOSE_ALL_PINS"] == "1"
            && ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_PIN"] != "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
                NSLog("PinSnap self-test close-all: \(coordinator.autotestCloseAllPins())")
                NSLog("PinSnap self-test after close-all: pinned=\(coordinator.pinnedCount) memory=\(coordinator.pinnedMemoryBytes)")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_OCREMPTY"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
                coordinator.autotestSeedAnnotations()
                NSLog("PinSnap ocr empty open: \(coordinator.autotestShowEmptyOCRResult())")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    NSLog("PinSnap ocr empty dump: \(coordinator.autotestDumpOCRWindow(to: "/tmp/pinsnap-ocr-empty.png"))")
                    NSLog("PinSnap ocr empty copy: \(coordinator.autotestOCRWindowCopy())")
                    NSLog("PinSnap ocr empty close: \(coordinator.autotestCloseOCRWindow())")
                    finish()
                }
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_OCRWINDOW"] == "1" {
            // 真实路径：点 OCR → 识别 → 开结果窗 → 落盘窗口截图 → 关窗回到编辑器。
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
                coordinator.autotestSeedAnnotations()
                NSLog("PinSnap ocr window open: \(coordinator.autotestToolbarOCR())")
                // 识别是同步的会占住主线程，后续检查必须相对“开窗完成”再排，
                // 否则窗口还没被窗口服务器提交就取样，会误判成没上屏。
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    NSLog("PinSnap ocr window dump: \(coordinator.autotestDumpOCRWindow(to: "/tmp/pinsnap-ocr-window.png"))")
                    NSLog("PinSnap ocr window copy: \(coordinator.autotestOCRWindowCopy())")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        NSLog("PinSnap ocr window close: \(coordinator.autotestCloseOCRWindow())")
                        finish()
                    }
                }
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_OCR"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                NSLog("PinSnap self-test toolbar OCR: \(coordinator.autotestToolbarOCR())")
                NSLog("PinSnap self-test local OCR: \(coordinator.autotestHistoryOCR())")
                NSLog("PinSnap self-test OCR index/search: \(coordinator.autotestHistoryOCRIndex())")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_HISTORY"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                NSLog("PinSnap self-test history write: \(coordinator.autotestHistoryWrite())")
                NSLog("PinSnap self-test history clear: \(coordinator.autotestHistoryClear())")
                finish()
            }
            return
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_COPY"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                NSLog("PinSnap self-test copy: \(coordinator.autotestCopy())")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
                let pasted = NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
                NSLog("PinSnap self-test alive after copy, clipboardImage=\(pasted) editorPresent=\(coordinator.hasEditor)")
                NSLog("PinSnap self-test history after copy: \(coordinator.autotestHistoryClear())")
                finish()
            }
            return
        }
        // 基础路径收尾：导出/转储完成后必须退出，
        // 否则自动化脚本会一直等（截图器本体是常驻的菜单栏程序，不会自己结束）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) {
            if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_HOLD"] == "1" {
                NSLog("PinSnap self-test holding, editorPresent=\(coordinator.hasEditor)")
                return
            }
            NSLog("PinSnap self-test done, editorPresent=\(coordinator.hasEditor)")
            finish()
        }
    }

    // MARK: - 1.4.2 像素映射纯逻辑

    /// 用虚拟 Retina 底图验证 point → pixel 的坐标和尺寸换算，不调用 ScreenCaptureKit。
    private static func pixelMappingProbe() -> String {
        let pointRect = NSRect(x: 100, y: 50, width: 800, height: 500)
        let pixelWidth = 2400
        let pixelHeight = 1500
        let pointPerPixelX = CGFloat(pixelWidth) / pointRect.width
        let pointPerPixelY = CGFloat(pixelHeight) / pointRect.height
        let point = NSPoint(x: 350.5, y: 275.25)
        let px = Int(((point.x - pointRect.minX) * pointPerPixelX).rounded())
        let py = Int(((point.y - pointRect.minY) * pointPerPixelY).rounded())
        let selection = NSRect(x: 180.25, y: 95.5, width: 320.5, height: 210.25)
        let width = Int((selection.width * pointPerPixelX).rounded())
        let height = Int((selection.height * pointPerPixelY).rounded())
        let colorOK: Bool
        if let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            if let image = context.makeImage(), let sampler = PixelSampler(image: image) {
                let color = sampler.color(at: 0, pixelY: 0)
                NSLog("PinSnap 1.4.2 sampler probe: r=\(color.redComponent) g=\(color.greenComponent) b=\(color.blueComponent)")
                colorOK = color.redComponent > 0.98
                    && color.greenComponent > 0.98
                    && color.blueComponent > 0.98
            } else {
                colorOK = false
            }
        } else {
            colorOK = false
        }
        let ok = px == 752 && py == 676 && width == 962 && height == 631 && colorOK
        return "point=\(px),\(py) selection=\(width)x\(height) scale=\(pointPerPixelX)x\(pointPerPixelY) colorSampler=\(colorOK) ok=\(ok)"
    }

    // MARK: - 设置底座

    private static func settingsProbe() {
        let prefs = Preferences.shared
        prefs.resetToDefaults()

        check("defaults.delay", prefs.delaySeconds == 0, detail: "delay=\(prefs.delaySeconds)")
        check("defaults.autoCopy", prefs.autoCopy == false)
        check("defaults.autoSave", prefs.autoSave == false)
        check("defaults.retentionDays", prefs.retentionPolicy.days == 30,
              detail: "days=\(prefs.retentionPolicy.days)")
        check("defaults.maxItems", prefs.retentionPolicy.maxItems == 120,
              detail: "items=\(prefs.retentionPolicy.maxItems)")
        check("defaults.maxBytes", prefs.retentionPolicy.maxBytes == 512 * 1024 * 1024,
              detail: "bytes=\(prefs.retentionPolicy.maxBytes)")
        check("defaults.regionShortcut", prefs.regionShortcut == .regionDefault)

        let spec = ShortcutSpec(keyCode: UInt32(kVK_ANSI_K),
                                carbonModifiers: UInt32(cmdKey | optionKey))
        prefs.regionShortcut = spec
        check("roundtrip.shortcut", prefs.regionShortcut == spec,
              detail: "got=\(prefs.regionShortcut.displayString)")

        let region = SavedRegion(displayID: 1, x: 12.5, y: 34, width: 200, height: 100)
        prefs.lastRegion = region
        check("roundtrip.region", prefs.lastRegion == region)

        var received: String?
        let token = NotificationCenter.default.addObserver(forName: .pinSnapPreferencesDidChange,
                                                           object: nil,
                                                           queue: nil) { note in
            received = note.object as? String
        }
        prefs.delaySeconds = 3
        NotificationCenter.default.removeObserver(token)
        check("notification", received == Preferences.Key.delaySeconds.rawValue,
              detail: "got=\(received ?? "nil")")

        let settings = SettingsWindowController.shared
        settings.showAndActivate()
        check("window.tabs", settings.autotestTabCount == 3, detail: "tabs=\(settings.autotestTabCount)")
        check("window.visible", settings.autotestIsVisible())

        // 先恢复默认再转储，截图才代表用户首次打开设置看到的样子。
        prefs.resetToDefaults()
        settings.reload()
        if let path = ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SETTINGS_DUMP"] {
            NSLog("PinSnap settings dump: \(settings.autotestDump(to: path))")
        }
        if ProcessInfo.processInfo.environment["PINSNAP_AUTOTEST_SETTINGS_PAGES"] == "1" {
            for page in 0..<settings.autotestTabCount {
                let path = "/tmp/pinsnap-settings-page-\(page).png"
                NSLog("PinSnap settings page \(page): \(settings.autotestDump(page: page, to: path))")
            }
        }
        settings.window?.orderOut(nil)

        check("reset.delay", prefs.delaySeconds == 0, detail: "delay=\(prefs.delaySeconds)")
        NSLog("PinSnap settings probe done")
    }

    // MARK: - 中文识别率基准

    /// 跑一张固定的中文测试卡，返回命中条数、中文字符数和耗时。
    private static func ocrAccuracyProbe() -> String {
        guard let image = chineseTestCard() else { return "card-failed" }
        let started = CACurrentMediaTime()
        let text = TextRecognitionService.recognizeText(in: image)
        let elapsed = Int((CACurrentMediaTime() - started) * 1000)

        let expected = ["截图文字识别测试", "今天下午三点开会", "请准时参加", "中文识别", "文件保存失败"]
        let hits = expected.filter { text.contains($0) }
        let cjk = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let flat = text.replacingOccurrences(of: "\n", with: " / ")
        let revisions = VNRecognizeTextRequest.supportedRevisions.sorted().map(String.init).joined(separator: ",")
        return "hits=\(hits.count)/\(expected.count) cjk=\(cjk) chars=\(text.count) ms=\(elapsed) "
            + "revs=\(revisions) text=\(flat)"
    }

    /// 白底中文测试卡：四行字，字号从 40 到 18，覆盖标题、正文和提示语。
    private static func chineseTestCard() -> CGImage? {
        let width = 1040
        let height = 460
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let lines: [(text: String, size: CGFloat, y: CGFloat)] = [
            ("截图文字识别测试", 40, 360),
            ("今天下午三点开会，请准时参加。", 30, 280),
            ("PinSnap OCR 中文识别 2026", 28, 210),
            ("错误提示：文件保存失败，请重试。", 18, 140)
        ]
        for line in lines {
            let font = CTFontCreateWithName("PingFang SC" as CFString, line.size, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: CGColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1)
            ]
            let attributed = NSAttributedString(string: line.text, attributes: attributes)
            let ctLine = CTLineCreateWithAttributedString(attributed)
            context.textPosition = CGPoint(x: 40, y: line.y)
            CTLineDraw(ctLine, context)
        }
        return context.makeImage()
    }
}
