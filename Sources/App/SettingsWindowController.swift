import Cocoa

/// 独立设置窗口。主窗口只有 680×440 且没有滚动容器，设置项一多必然溢出，
/// 所以设置永远放在独立窗口里，主窗口与菜单栏只保留入口。
///
/// 顶部分段控件 + 内容区切换，而不是 NSTabView：后者在离屏渲染与不同系统版本下
/// 标签栏样式不稳定，曾出现“标签栏看不见、用户找不到其它分区”的问题。
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private let segmented = NSSegmentedControl(labels: ["通用", "截图", "历史"],
                                               trackingMode: .selectOne,
                                               target: nil,
                                               action: nil)
    private let contentHost = NSView()
    private var pages: [NSView] = []

    private let shortcutValue = NSTextField(labelWithString: "")
    private let repeatValue = NSTextField(labelWithString: "")
    private let delayValue = NSTextField(labelWithString: "")
    private let delayControl = NSSegmentedControl(labels: ["关闭", "3 秒", "5 秒", "10 秒"], trackingMode: .selectOne, target: nil, action: nil)
    private let outputValue = NSTextField(labelWithString: "")
    private let retentionValue = NSTextField(labelWithString: "")
    private let footerHint = NSTextField(labelWithString: "")

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "PinSnap 设置"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 380)
        window.center()
        super.init(window: window)
        buildUI()
        reload()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(preferencesChanged(_:)),
                                               name: .pinSnapPreferencesDidChange,
                                               object: nil)
    }

    required init?(coder: NSCoder) { nil }

    func showAndActivate() {
        reload()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        // 菜单栏应用不占 Dock，不显式激活会被其他应用盖住，看起来像"点了没反应"。
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自测探针：确认三个分区都已建好。
    var autotestTabCount: Int { segmented.segmentCount }

    func autotestIsVisible() -> Bool { window?.isVisible ?? false }

    /// 自测：把设置窗口离屏渲染成 PNG，便于无人工介入时做视觉回归。
    func autotestDump(page: Int? = nil, to path: String) -> String {
        guard let view = window?.contentView else { return "no-window" }
        if let page, page >= 0, page < segmented.segmentCount {
            segmented.selectedSegment = page
            switchPage(segmented)
        }
        view.layoutSubtreeIfNeeded()
        let rect = view.bounds
        guard rect.width > 1, rect.height > 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return "no-rep" }
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return "no-png" }
        try? data.write(to: URL(fileURLWithPath: path))
        return "settings=\(Int(rect.width))x\(Int(rect.height))"
    }

    func reload() {
        let prefs = Preferences.shared
        shortcutValue.stringValue = prefs.regionShortcut.displayString
        // 重复区域在 1.4.1 才上线，先别把未生效的组合画成"可用"。
        repeatValue.stringValue = Preferences.shared.repeatShortcut.displayString
        delayValue.stringValue = prefs.delaySeconds == 0 ? "关闭" : "\(prefs.delaySeconds) 秒"
        delayControl.selectedSegment = [0, 3, 5, 10].firstIndex(of: prefs.delaySeconds) ?? 0
        outputValue.stringValue = outputSummary(prefs)
        let policy = prefs.retentionPolicy
        let days = policy.days == 0 ? "永久" : "\(policy.days) 天"
        let mb = policy.maxBytes / (1024 * 1024)
        retentionValue.stringValue = "保留 \(days) · 最多 \(policy.maxItems) 张 · \(mb) MB"
    }

    private func outputSummary(_ prefs: Preferences) -> String {
        let copy = prefs.autoCopy ? "自动复制开" : "自动复制关"
        let save = prefs.autoSave ? "自动保存开" : "自动保存关"
        return "\(copy) · \(save)"
    }

    @objc private func preferencesChanged(_ note: Notification) {
        // 只刷新展示，不重建窗口，避免用户正在操作时焦点丢失。
        reload()
    }

    // MARK: - UI

    private func buildUI() {
        guard let content = window?.contentView else { return }

        segmented.target = self
        segmented.action = #selector(switchPage(_:))
        delayControl.target = self
        delayControl.action = #selector(delayChanged(_:))
        delayControl.segmentStyle = .rounded
        segmented.selectedSegment = 0
        segmented.segmentStyle = .rounded
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.setWidth(88, forSegment: 0)
        segmented.setWidth(88, forSegment: 1)
        segmented.setWidth(88, forSegment: 2)

        pages = [
            makePage(rows: [
                sectionTitle("快捷键"),
                row("区域截图", value: shortcutValue),
                row("重复上次区域", value: repeatValue),
                note("重复上次区域已启用，使用 ⌘⇧R；快捷键录制将在 1.4.6 提供。"),
                sectionDivider(),
                sectionTitle("关于"),
                note("PinSnap 常驻菜单栏，不占 Dock。设置项保存在本机，不会上传。")
            ]),
            makePage(rows: [
                sectionTitle("捕获"),
                row("延时截图", value: delayValue),
                delayControl,
                note("延时期间不显示 PinSnap 遮罩，倒计时结束后抓取当前屏幕；适合下拉菜单与悬浮提示。"),
                sectionDivider(),
                sectionTitle("输出"),
                row("自动复制 / 保存", value: outputValue),
                note("自动复制与自动保存将在 1.4.5 提供，默认关闭。")
            ]),
            makePage(rows: [
                sectionTitle("保留策略"),
                row("当前策略", value: retentionValue),
                note("保留天数、张数与容量上限将在 1.4.7 开放调整。"),
                sectionDivider(),
                note("历史仅保存在本机，识别与搜索都在设备上完成。")
            ])
        ]

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        for page in pages {
            page.translatesAutoresizingMaskIntoConstraints = false
            contentHost.addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: contentHost.topAnchor),
                page.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
                page.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
                page.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
            ])
            page.isHidden = page !== pages[0]
        }

        let restore = NSButton(title: "恢复默认设置", target: self, action: #selector(restoreDefaults(_:)))
        restore.bezelStyle = .rounded
        footerHint.font = .systemFont(ofSize: 11)
        footerHint.textColor = .tertiaryLabelColor
        let footer = NSStackView(views: [restore, footerHint])
        footer.orientation = .horizontal
        footer.spacing = 12
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(segmented)
        content.addSubview(contentHost)
        content.addSubview(footer)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            segmented.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),

            contentHost.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 12),
            contentHost.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            contentHost.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            contentHost.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
    }

    @objc private func delayChanged(_ sender: NSSegmentedControl) {
        let values = [0, 3, 5, 10]
        guard values.indices.contains(sender.selectedSegment) else { return }
        Preferences.shared.delaySeconds = values[sender.selectedSegment]
        reload()
    }

    @objc private func switchPage(_ sender: NSSegmentedControl) {
        for (index, page) in pages.enumerated() {
            page.isHidden = index != sender.selectedSegment
        }
    }

    private func makePage(rows: [NSView]) -> NSView {
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let document = FlippedDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = document

        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10)
        ])
        return scroll
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func row(_ title: String, value: NSTextField) -> NSView {
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 12)
        name.textColor = .secondaryLabelColor
        name.alignment = .left
        name.translatesAutoresizingMaskIntoConstraints = false
        name.widthAnchor.constraint(equalToConstant: 120).isActive = true

        value.font = .systemFont(ofSize: 12)
        value.lineBreakMode = .byTruncatingTail
        value.maximumNumberOfLines = 1

        let stack = NSStackView(views: [name, value])
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.alignment = .firstBaseline
        return stack
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .tertiaryLabelColor
        label.preferredMaxLayoutWidth = 500
        return label
    }

    private func sectionDivider() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 500).isActive = true
        return box
    }

    @objc private func restoreDefaults(_ sender: Any?) {
        Preferences.shared.resetToDefaults()
        reload()
        footerHint.stringValue = "已恢复默认设置"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.footerHint.stringValue = ""
        }
    }
}

/// NSScrollView 的 documentView 需要左上原点，否则内容会贴着底部。
private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}
