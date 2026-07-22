import AppKit
import ApplicationServices
import Carbon

private let defaultHotKeyCode = UInt32(kVK_ANSI_Y)
private let defaultHotKeyModifiers = UInt32(cmdKey | shiftKey)
private let draftSourceKey = "translatorPopupDraftSource"
private let draftResultKey = "translatorPopupDraftResult"
private let historyKey = "translatorPopupHistory"
private let providerKey = "translatorPopupProvider"
private let baseURLKey = "translatorPopupBaseURL"
private let modelKey = "translatorPopupModel"
private let apiKeyKey = "translatorPopupAPIKey"
private let triggerModeKey = "translatorPopupTriggerMode"
private let triggerModeDoubleSpace = "Double Space"
private let shortcutKeyCodeKey = "translatorPopupShortcutKeyCode"
private let shortcutModifiersKey = "translatorPopupShortcutModifiers"
private let doubleSpaceEnabledKey = "translatorPopupDoubleSpaceEnabled"
private let historySavingEnabledKey = "translatorPopupHistorySavingEnabled"
private let historyContentModeKey = "translatorPopupHistoryContentMode"
private let historyRetentionKey = "translatorPopupHistoryRetention"
private let historyBlurOnOpenKey = "translatorPopupHistoryBlurOnOpen"
private let historyContentEnglishOnly = "English only"
private let historyContentChineseAndEnglish = "Chinese + English"
private let historyRetentionToday = "Today only"
private let historyRetentionSevenDays = "7 days"
private let historyRetentionThirtyDays = "30 days"
private let historyRetentionForever = "Forever"

private func fourCharCode(_ string: String) -> OSType {
    string.utf8.reduce(0) { result, byte in
        (result << 8) + OSType(byte)
    }
}

private final class HotkeyTextView: NSTextView {
    var onShiftEnter: (() -> Void)?
    var onCommandEnter: (() -> Void)?
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Return), event.modifierFlags.contains(.shift) {
            onShiftEnter?()
            return
        }

        if event.keyCode == UInt16(kVK_Return), event.modifierFlags.contains(.command) {
            onCommandEnter?()
            return
        }

        if event.keyCode == UInt16(kVK_Return), let onReturn, !event.modifierFlags.contains(.option) {
            onReturn()
            return
        }

        if event.keyCode == UInt16(kVK_Escape) {
            onEscape?()
            return
        }

        super.keyDown(with: event)
    }
}

private final class FloatingPanel: NSPanel {
    var onBecomeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        onBecomeKey?()
    }
}

private final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    private let horizontalInset: CGFloat = 12

    private func adjustedRect(_ rect: NSRect) -> NSRect {
        let textHeight = cellSize(forBounds: rect).height
        let y = rect.origin.y + max(0, (rect.height - textHeight) / 2)
        return NSRect(
            x: rect.origin.x + horizontalInset,
            y: y,
            width: rect.width - horizontalInset * 2,
            height: textHeight
        )
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        adjustedRect(super.drawingRect(forBounds: rect))
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(
            withFrame: adjustedRect(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }
}

private final class VerticallyCenteredSecureTextFieldCell: NSSecureTextFieldCell {
    private let horizontalInset: CGFloat = 12

    private func adjustedRect(_ rect: NSRect) -> NSRect {
        let textHeight = cellSize(forBounds: rect).height
        let y = rect.origin.y + max(0, (rect.height - textHeight) / 2)
        return NSRect(
            x: rect.origin.x + horizontalInset,
            y: y,
            width: rect.width - horizontalInset * 2,
            height: textHeight
        )
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        adjustedRect(super.drawingRect(forBounds: rect))
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(
            withFrame: adjustedRect(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }
}

private struct ChatMessage: Codable {
    let role: String
    let content: String
}

private struct ChatRequest: Codable {
    let model: String
    let messages: [ChatMessage]
    let temperature: Double
    let stream: Bool
}

private struct ChatResponse: Codable {
    struct Choice: Codable {
        let message: ChatMessage
    }

    let choices: [Choice]?
    let error: ChatError?
}

private struct ChatError: Codable {
    let message: String
}

private struct ProviderPreset {
    let name: String
    let baseURL: String
    let model: String
}

private struct HistoryEntry: Codable {
    let id: String
    let source: String
    let result: String
    let createdAt: TimeInterval
    let learningCard: String?

    init(id: String, source: String, result: String, createdAt: TimeInterval, learningCard: String? = nil) {
        self.id = id
        self.source = source
        self.result = result
        self.createdAt = createdAt
        self.learningCard = learningCard
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    private var panel: FloatingPanel!
    private var historyPanel: FloatingPanel?
    private var settingsWindow: NSWindow?
    private var learningWindow: NSWindow?
    private var learningTextView: NSTextView?
    private var historyStack: NSStackView?
    private var historyTitleLabel: NSTextField?
    private var historySubtitleLabel: NSTextField?
    private var historyListScrollView: NSScrollView?
    private var historyExplainScrollView: NSScrollView?
    private var historyExplainTextView: NSTextView?
    private var historyExplainLoadingIndicator: NSProgressIndicator?
    private var historyExplainStatusLabel: NSTextField?
    private var historyRailHistoryButton: NSButton?
    private var historyRailExplainButton: NSButton?
    private var shortcutButton: NSButton?
    private var doubleSpaceButton: NSButton?
    private var historySavingButton: NSButton?
    private var historyContentPopup: NSPopUpButton?
    private var historyRetentionPopup: NSPopUpButton?
    private var historyBlurOnOpenButton: NSButton?
    private var historyRevealButton: NSButton?
    private var historyClearButton: NSButton?
    private var historyBlurOverlay: NSView?
    private var providerPopup: NSPopUpButton?
    private var baseURLField: NSTextField?
    private var modelField: NSTextField?
    private var apiKeyField: NSSecureTextField?
    private var settingsStatusLabel: NSTextField?
    private var sourceTextView: HotkeyTextView!
    private var resultTextView: HotkeyTextView!
    private var targetLabel: NSTextField!
    private var toastLabel: NSTextField!
    private var loadingIndicator: NSProgressIndicator!
    private var sourcePlaceholderLabel: NSTextField?
    private var expandedContainerView: NSView?
    private var expandedContainerHeightConstraint: NSLayoutConstraint?
    private var expandedMainViews: [NSView] = []
    private var utilityControlsStack: NSStackView?
    private var utilityControlsExpanded = false
    private var controlsToggleButton: NSButton?
    private var sendButton: NSButton?
    private var targetApp: NSRunningApplication?
    private var lastExternalApp: NSRunningApplication?
    private var targetFocusedElement: AXUIElement?
    private var targetSelectedRange: CFRange?
    private var previousClipboardText = ""
    private var userEditedResult = false
    private var privateMode = false
    private var historyIsBlurred = false
    private var historySidebarTab = "history"
    private var privateModeButton: NSButton?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var globalKeyMonitor: Any?
    private var lastSpaceTime: TimeInterval = 0
    private var statusItem: NSStatusItem?
    private var hotkeyStatusMessage = ""
    private var pendingShortcutKeyCode = defaultHotKeyCode
    private var pendingShortcutModifiers = defaultHotKeyModifiers
    private var shortcutRecorderMonitor: Any?
    private var translationWorkItem: DispatchWorkItem?
    private var translationTask: URLSessionDataTask?
    private var translationSequence = 0
    private var isApplyingProgrammaticText = false
    private let providerPresets = [
        ProviderPreset(name: "DeepSeek", baseURL: "https://api.deepseek.com", model: "deepseek-v4-flash"),
        ProviderPreset(name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4.1-mini"),
        ProviderPreset(name: "Custom", baseURL: "https://your-server.example.com/v1", model: "your-model")
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        buildPanel()
        buildStatusItem()
        observeFrontmostAppChanges()
        applyTriggerSetting()
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func buildPanel() {
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 82),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onBecomeKey = { [weak self] in
            self?.closeHistoryForComposerActivation()
        }

        let root = glassRootView()
        installRootView(root, in: panel)

        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false

        targetLabel = label("Ready", size: 11, weight: .regular, alpha: 0.5)

        let historyButton = iconButton("clock.arrow.circlepath", tooltip: "History")
        historyButton.target = self
        historyButton.action = #selector(openHistory)

        let privateButton = iconButton("lock.shield", tooltip: "Private mode")
        privateButton.target = self
        privateButton.action = #selector(togglePrivateMode)
        privateModeButton = privateButton

        let settingsButton = iconButton("gearshape", tooltip: "Settings")
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)

        let closeButton = iconButton("xmark", tooltip: "Close")
        closeButton.target = self
        closeButton.action = #selector(closePanel)

        let resultLabel = label("English", size: 11, weight: .semibold, alpha: 0.62)

        sourceTextView = makeTextView()
        resultTextView = makeTextView()
        sourceTextView.font = .systemFont(ofSize: 18)
        sourceTextView.textColor = NSColor(calibratedWhite: 0.08, alpha: 0.96)
        sourceTextView.insertionPointColor = NSColor(calibratedWhite: 0.08, alpha: 1)
        sourceTextView.textContainerInset = NSSize(width: 12, height: 12)
        sourceTextView.delegate = self
        resultTextView.delegate = self

        sourceTextView.onShiftEnter = { [weak self] in self?.pasteBack() }
        resultTextView.onShiftEnter = { [weak self] in self?.pasteBack() }
        sourceTextView.onCommandEnter = { [weak self] in self?.polishResult() }
        resultTextView.onCommandEnter = { [weak self] in self?.polishResult() }
        sourceTextView.onReturn = { [weak self] in self?.translateNow() }
        sourceTextView.onEscape = { [weak self] in self?.closePanel() }
        resultTextView.onEscape = { [weak self] in self?.closePanel() }

        let sourceScroll = scrollView(for: sourceTextView)
        sourceScroll.hasVerticalScroller = false
        sourceScroll.layer?.borderWidth = 0
        sourceScroll.layer?.backgroundColor = NSColor.clear.cgColor
        let resultScroll = scrollView(for: resultTextView)

        loadingIndicator = NSProgressIndicator()
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false

        let polishButton = button("润色")
        polishButton.toolTip = "润色中文后翻译 · Cmd + Enter"
        polishButton.target = self
        polishButton.action = #selector(polishResult)

        let explainButton = button("讲解")
        explainButton.toolTip = "生成语法和词汇讲解"
        explainButton.target = self
        explainButton.action = #selector(explainCurrentTranslation)

        let replyButton = button("回复")
        replyButton.toolTip = "生成可直接发送的英文回复"
        replyButton.target = self
        replyButton.action = #selector(draftReply)

        let playfulButton = button("轻松梗")
        playfulButton.toolTip = "生成更轻松、有一点团队玩笑感的英文回复"
        playfulButton.target = self
        playfulButton.action = #selector(draftPlayfulReply)

        let directButton = button("Direct")
        directButton.target = self
        directButton.action = #selector(directInsert)

        let pasteButton = primaryButton("Paste")
        pasteButton.target = self
        pasteButton.action = #selector(pasteBack)

        let inputRow = NSView()
        inputRow.wantsLayer = true
        inputRow.layer?.cornerRadius = 18
        inputRow.layer?.cornerCurve = .continuous
        inputRow.layer?.borderWidth = 1
        inputRow.layer?.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
        inputRow.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.86).cgColor

        let brandMark = NSTextField(labelWithString: "✳")
        brandMark.font = .systemFont(ofSize: 27, weight: .medium)
        brandMark.textColor = NSColor(calibratedRed: 0.88, green: 0.4, blue: 0.26, alpha: 0.92)
        brandMark.alignment = .center

        let sourcePlaceholder = NSTextField(labelWithString: "What can I help you with today?")
        sourcePlaceholder.font = .systemFont(ofSize: 17, weight: .regular)
        sourcePlaceholder.textColor = NSColor(calibratedWhite: 0.36, alpha: 0.62)
        sourcePlaceholderLabel = sourcePlaceholder

        let submitButton = primaryButton("↑")
        submitButton.toolTip = "Translate current input"
        submitButton.font = .systemFont(ofSize: 20, weight: .bold)
        submitButton.target = self
        submitButton.action = #selector(submitFromInputBar)
        sendButton = submitButton

        let expandedContainer = NSView()
        expandedContainerView = expandedContainer
        expandedContainerHeightConstraint = expandedContainer.heightAnchor.constraint(equalToConstant: 0)

        let actionRow = NSStackView()
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 8

        let mainToolsStack = NSStackView()
        mainToolsStack.orientation = .horizontal
        mainToolsStack.alignment = .centerY
        mainToolsStack.spacing = 8

        let utilityStack = NSStackView()
        utilityStack.orientation = .horizontal
        utilityStack.alignment = .centerY
        utilityStack.spacing = 8
        utilityControlsStack = utilityStack

        let controlsToggle = iconButton("ellipsis", tooltip: "More")
        controlsToggle.target = self
        controlsToggle.action = #selector(toggleUtilityControls)
        controlsToggleButton = controlsToggle

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        toastLabel = label("", size: 12, weight: .regular, alpha: 0.62)
        toastLabel.lineBreakMode = .byTruncatingTail

        [content, inputRow, brandMark, sourceScroll, sourcePlaceholder, submitButton, expandedContainer, resultLabel, loadingIndicator,
         resultScroll, actionRow, mainToolsStack, utilityStack, controlsToggle, spacer, polishButton, explainButton,
         replyButton, playfulButton, directButton, pasteButton, historyButton, privateButton, settingsButton, closeButton, toastLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        root.addSubview(content)
        content.addSubview(inputRow)
        inputRow.addSubview(brandMark)
        inputRow.addSubview(sourceScroll)
        inputRow.addSubview(sourcePlaceholder)
        inputRow.addSubview(submitButton)
        content.addSubview(expandedContainer)
        [resultLabel, loadingIndicator, resultScroll, actionRow, toastLabel].forEach(expandedContainer.addSubview)
        [polishButton, explainButton, replyButton, playfulButton, directButton, controlsToggle].forEach(mainToolsStack.addArrangedSubview)
        [settingsButton, privateButton, historyButton, closeButton].forEach(utilityStack.addArrangedSubview)
        [mainToolsStack, utilityStack, spacer, pasteButton].forEach(actionRow.addArrangedSubview)

        expandedMainViews = [resultLabel, loadingIndicator, resultScroll, actionRow, toastLabel]
        utilityControlsExpanded = false
        utilityStack.isHidden = true

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),

            inputRow.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            inputRow.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            inputRow.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            inputRow.heightAnchor.constraint(equalToConstant: 58),

            brandMark.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor, constant: 16),
            brandMark.centerYAnchor.constraint(equalTo: inputRow.centerYAnchor),
            brandMark.widthAnchor.constraint(equalToConstant: 30),

            submitButton.trailingAnchor.constraint(equalTo: inputRow.trailingAnchor, constant: -12),
            submitButton.centerYAnchor.constraint(equalTo: inputRow.centerYAnchor),
            submitButton.widthAnchor.constraint(equalToConstant: 44),
            submitButton.heightAnchor.constraint(equalToConstant: 44),

            sourceScroll.leadingAnchor.constraint(equalTo: brandMark.trailingAnchor, constant: 10),
            sourceScroll.trailingAnchor.constraint(equalTo: submitButton.leadingAnchor, constant: -12),
            sourceScroll.topAnchor.constraint(equalTo: inputRow.topAnchor, constant: 6),
            sourceScroll.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor, constant: -6),

            sourcePlaceholder.leadingAnchor.constraint(equalTo: sourceScroll.leadingAnchor, constant: 12),
            sourcePlaceholder.centerYAnchor.constraint(equalTo: inputRow.centerYAnchor),
            sourcePlaceholder.trailingAnchor.constraint(lessThanOrEqualTo: sourceScroll.trailingAnchor, constant: -10),

            expandedContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            expandedContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            expandedContainer.bottomAnchor.constraint(equalTo: inputRow.topAnchor, constant: -14),
            expandedContainerHeightConstraint!,

            resultLabel.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            resultLabel.topAnchor.constraint(equalTo: expandedContainer.topAnchor),

            loadingIndicator.leadingAnchor.constraint(equalTo: resultLabel.trailingAnchor, constant: 8),
            loadingIndicator.centerYAnchor.constraint(equalTo: resultLabel.centerYAnchor),
            loadingIndicator.widthAnchor.constraint(equalToConstant: 14),
            loadingIndicator.heightAnchor.constraint(equalToConstant: 14),

            resultScroll.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            resultScroll.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            resultScroll.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 6),
            resultScroll.heightAnchor.constraint(equalToConstant: 128),

            actionRow.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            actionRow.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            actionRow.topAnchor.constraint(equalTo: resultScroll.bottomAnchor, constant: 14),
            actionRow.heightAnchor.constraint(equalToConstant: 34),

            polishButton.widthAnchor.constraint(equalToConstant: 72),
            polishButton.heightAnchor.constraint(equalToConstant: 32),

            explainButton.widthAnchor.constraint(equalToConstant: 64),
            explainButton.heightAnchor.constraint(equalToConstant: 32),

            replyButton.widthAnchor.constraint(equalToConstant: 64),
            replyButton.heightAnchor.constraint(equalToConstant: 32),

            playfulButton.widthAnchor.constraint(equalToConstant: 76),
            playfulButton.heightAnchor.constraint(equalToConstant: 32),

            directButton.widthAnchor.constraint(equalToConstant: 64),
            directButton.heightAnchor.constraint(equalToConstant: 32),

            controlsToggle.widthAnchor.constraint(equalToConstant: 34),
            controlsToggle.heightAnchor.constraint(equalToConstant: 32),

            settingsButton.widthAnchor.constraint(equalToConstant: 34),
            settingsButton.heightAnchor.constraint(equalToConstant: 32),

            privateButton.widthAnchor.constraint(equalToConstant: 34),
            privateButton.heightAnchor.constraint(equalToConstant: 32),

            historyButton.widthAnchor.constraint(equalToConstant: 30),
            historyButton.heightAnchor.constraint(equalToConstant: 32),

            closeButton.widthAnchor.constraint(equalToConstant: 34),
            closeButton.heightAnchor.constraint(equalToConstant: 32),

            pasteButton.widthAnchor.constraint(equalToConstant: 100),
            pasteButton.heightAnchor.constraint(equalToConstant: 32),

            toastLabel.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            toastLabel.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            toastLabel.topAnchor.constraint(equalTo: actionRow.bottomAnchor, constant: 8)
        ])

        refreshPrivateModeButton()
        updateMainPanelPresentation(reposition: false)
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "Saylo"
        item.button?.target = self
        item.button?.action = #selector(openFromStatusItem)
        statusItem = item
        refreshStatusMenu()
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "Open Composer", action: #selector(openFromStatusItem), keyEquivalent: "")
        openItem.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "Open Composer")
        menu.addItem(openItem)

        let historyItem = NSMenuItem(title: "History", action: #selector(openHistory), keyEquivalent: "")
        historyItem.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "History")
        menu.addItem(historyItem)

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let triggerInfo = NSMenuItem(title: "Shortcut: \(configuredShortcutDisplay())", action: nil, keyEquivalent: "")
        triggerInfo.isEnabled = false
        menu.addItem(triggerInfo)

        let doubleSpaceTitle = configuredDoubleSpaceEnabled()
            ? "Disable Double Space"
            : "Enable Double Space"
        let doubleSpaceItem = NSMenuItem(title: doubleSpaceTitle, action: #selector(toggleDoubleSpaceTrigger), keyEquivalent: "")
        doubleSpaceItem.image = NSImage(systemSymbolName: "space", accessibilityDescription: "Double Space")
        menu.addItem(doubleSpaceItem)

        menu.addItem(NSMenuItem(title: "Reset Shortcut to Cmd+Shift+Y", action: #selector(resetTriggerToShortcut), keyEquivalent: ""))

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Open Accessibility Settings", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        return menu
    }

    private func refreshStatusMenu() {
        statusItem?.button?.title = "Saylo"
        statusItem?.menu = buildStatusMenu()
    }

    private func observeFrontmostAppChanges() {
        if let currentApp = NSWorkspace.shared.frontmostApplication {
            rememberExternalApp(currentApp)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(frontmostAppDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func frontmostAppDidChange(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        rememberExternalApp(app)
    }

    private func rememberExternalApp(_ app: NSRunningApplication) {
        if app.processIdentifier == NSRunningApplication.current.processIdentifier {
            return
        }
        if app.bundleIdentifier == "com.apple.systemuiserver" {
            return
        }
        lastExternalApp = app
    }

    private func configuredProvider() -> String {
        UserDefaults.standard.string(forKey: providerKey) ?? providerPresets[0].name
    }

    private func configuredBaseURL() -> String {
        let saved = UserDefaults.standard.string(forKey: baseURLKey) ?? ""
        return saved.isEmpty ? providerPresets[0].baseURL : saved
    }

    private func configuredModel() -> String {
        let saved = UserDefaults.standard.string(forKey: modelKey) ?? ""
        return saved.isEmpty ? providerPresets[0].model : saved
    }

    private func configuredAPIKey() -> String {
        UserDefaults.standard.string(forKey: apiKeyKey) ?? ""
    }

    private func configuredHotKeyCode() -> UInt32 {
        guard UserDefaults.standard.object(forKey: shortcutKeyCodeKey) != nil else {
            return defaultHotKeyCode
        }
        return UInt32(UserDefaults.standard.integer(forKey: shortcutKeyCodeKey))
    }

    private func configuredHotKeyModifiers() -> UInt32 {
        guard UserDefaults.standard.object(forKey: shortcutModifiersKey) != nil else {
            return defaultHotKeyModifiers
        }
        return UInt32(UserDefaults.standard.integer(forKey: shortcutModifiersKey))
    }

    private func configuredDoubleSpaceEnabled() -> Bool {
        if UserDefaults.standard.object(forKey: doubleSpaceEnabledKey) != nil {
            return UserDefaults.standard.bool(forKey: doubleSpaceEnabledKey)
        }
        return UserDefaults.standard.string(forKey: triggerModeKey) == triggerModeDoubleSpace
    }

    private func configuredShortcutDisplay() -> String {
        shortcutDisplay(keyCode: configuredHotKeyCode(), modifiers: configuredHotKeyModifiers())
    }

    private func configuredTriggerSummary() -> String {
        configuredDoubleSpaceEnabled()
            ? "\(configuredShortcutDisplay()) + Double Space"
            : configuredShortcutDisplay()
    }

    private func configuredHistorySavingEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: historySavingEnabledKey)
    }

    private func configuredHistoryContentMode() -> String {
        let saved = UserDefaults.standard.string(forKey: historyContentModeKey) ?? ""
        return saved.isEmpty ? historyContentEnglishOnly : saved
    }

    private func configuredHistoryRetention() -> String {
        let saved = UserDefaults.standard.string(forKey: historyRetentionKey) ?? ""
        return saved.isEmpty ? historyRetentionSevenDays : saved
    }

    private func configuredHistoryBlurOnOpen() -> Bool {
        guard UserDefaults.standard.object(forKey: historyBlurOnOpenKey) != nil else {
            return true
        }
        return UserDefaults.standard.bool(forKey: historyBlurOnOpenKey)
    }

    private func historyRetentionCutoff() -> TimeInterval? {
        let now = Date()
        switch configuredHistoryRetention() {
        case historyRetentionToday:
            return Calendar.current.startOfDay(for: now).timeIntervalSince1970
        case historyRetentionSevenDays:
            return now.addingTimeInterval(-7 * 24 * 60 * 60).timeIntervalSince1970
        case historyRetentionThirtyDays:
            return now.addingTimeInterval(-30 * 24 * 60 * 60).timeIntervalSince1970
        default:
            return nil
        }
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) {
            modifiers |= UInt32(cmdKey)
        }
        if flags.contains(.shift) {
            modifiers |= UInt32(shiftKey)
        }
        if flags.contains(.option) {
            modifiers |= UInt32(optionKey)
        }
        if flags.contains(.control) {
            modifiers |= UInt32(controlKey)
        }
        return modifiers
    }

    private func shortcutDisplay(keyCode: UInt32, modifiers: UInt32) -> String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 {
            parts.append("⌃")
        }
        if modifiers & UInt32(optionKey) != 0 {
            parts.append("⌥")
        }
        if modifiers & UInt32(shiftKey) != 0 {
            parts.append("⇧")
        }
        if modifiers & UInt32(cmdKey) != 0 {
            parts.append("⌘")
        }
        parts.append(keyName(for: keyCode))
        return parts.joined()
    }

    private func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Escape: return "Esc"
        case kVK_Delete: return "Delete"
        case kVK_ForwardDelete: return "Forward Delete"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key \(keyCode)"
        }
    }

    private func chatCompletionsURL() -> String {
        let trimmed = configuredBaseURL().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let withoutTrailingSlash = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if withoutTrailingSlash.hasSuffix("/chat/completions") {
            return withoutTrailingSlash
        }
        return "\(withoutTrailingSlash)/chat/completions"
    }

    private func glassRootView() -> NSView {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 20
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.white.withAlphaComponent(0.38).cgColor
        root.layer?.backgroundColor = NSColor(calibratedRed: 0.88, green: 0.94, blue: 0.94, alpha: 0.1).cgColor

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.translatesAutoresizingMaskIntoConstraints = false

        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(calibratedRed: 0.86, green: 0.95, blue: 0.93, alpha: 0.18).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(effect)
        root.addSubview(tint)
        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            effect.topAnchor.constraint(equalTo: root.topAnchor),
            effect.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            tint.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: root.topAnchor),
            tint.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        return root
    }

    private func installRootView(_ root: NSView, in window: NSWindow) {
        root.translatesAutoresizingMaskIntoConstraints = true
        root.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        root.autoresizingMask = [.width, .height]
        window.contentView = root
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = NSColor.white.withAlphaComponent(alpha)
        return field
    }

    private func wrappingLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = NSColor.white.withAlphaComponent(alpha)
        field.lineBreakMode = .byWordWrapping
        return field
    }

    private func styleSettingField(_ field: NSTextField) {
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.white.withAlphaComponent(0.08)
        field.textColor = NSColor.white.withAlphaComponent(0.92)
        field.font = .systemFont(ofSize: 13)
        field.focusRingType = .none
        field.wantsLayer = true
        field.layer?.cornerRadius = 9
        field.layer?.borderWidth = 1
        field.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
    }

    private func settingTextField() -> NSTextField {
        let field = NSTextField(frame: .zero)
        field.cell = VerticallyCenteredTextFieldCell(textCell: "")
        styleSettingField(field)
        return field
    }

    private func settingSecureField() -> NSSecureTextField {
        let field = NSSecureTextField(frame: .zero)
        field.cell = VerticallyCenteredSecureTextFieldCell(textCell: "")
        styleSettingField(field)
        return field
    }

    private func button(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        button.contentTintColor = NSColor(calibratedWhite: 0.12, alpha: 0.9)
        button.wantsLayer = true
        button.layer?.cornerRadius = 9
        button.layer?.cornerCurve = .continuous
        button.layer?.borderWidth = 1
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.36).cgColor
        button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.58).cgColor
        return button
    }

    private func primaryButton(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.font = .systemFont(ofSize: 13, weight: .bold)
        button.contentTintColor = NSColor(calibratedWhite: 0.03, alpha: 1)
        button.wantsLayer = true
        button.layer?.cornerRadius = 9
        button.layer?.cornerCurve = .continuous
        button.layer?.borderWidth = 1
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.4).cgColor
        button.layer?.backgroundColor = NSColor(calibratedRed: 0.53, green: 0.95, blue: 0.8, alpha: 0.94).cgColor
        return button
    }

    private func iconButton(_ symbolName: String, tooltip: String) -> NSButton {
        let button = NSButton()
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.toolTip = tooltip
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.contentTintColor = NSColor.white.withAlphaComponent(0.78)
        button.wantsLayer = true
        button.layer?.cornerRadius = 9
        button.layer?.cornerCurve = .continuous
        button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        return button
    }

    private func makeTextView() -> HotkeyTextView {
        let textView = HotkeyTextView()
        textView.font = .systemFont(ofSize: 15)
        textView.textColor = NSColor.white.withAlphaComponent(0.94)
        textView.insertionPointColor = NSColor.white
        textView.backgroundColor = .clear
        textView.drawsBackground = true
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 10, height: 8)
        return textView
    }

    private func scrollView(for textView: NSTextView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 12
        scroll.layer?.borderWidth = 1
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.borderColor = NSColor.white.withAlphaComponent(0.13).cgColor
        scroll.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        return scroll
    }

    private func applyTriggerSetting() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }

        installHotKeyHandlerIfNeeded()
        registerShortcutTrigger()

        if configuredDoubleSpaceEnabled() {
            registerDoubleSpaceTrigger()
        }
    }

    private func installHotKeyHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData else { return noErr }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            delegate.openPanelFromHotKey()
            return noErr
        }

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            &eventHandlerRef
        )

        if handlerStatus != noErr {
            hotkeyStatusMessage = "Hotkey handler failed. Use the Saylo menu bar item."
        }
    }

    private func registerShortcutTrigger() {
        let hotKeyID = EventHotKeyID(signature: fourCharCode("TPDY"), id: 1)
        let keyCode = configuredHotKeyCode()
        let modifiers = configuredHotKeyModifiers()
        let hotKeyStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if hotKeyStatus != noErr {
            hotkeyStatusMessage = "Hotkey registration failed. Use the Saylo menu bar item."
        } else {
            hotkeyStatusMessage = "Ready · \(shortcutDisplay(keyCode: keyCode, modifiers: modifiers))"
        }
    }

    private func registerDoubleSpaceTrigger() {
        lastSpaceTime = 0
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleGlobalKeyDown(event)
        }
        hotkeyStatusMessage = "Ready · \(configuredShortcutDisplay()) · Double Space"
    }

    private func handleGlobalKeyDown(_ event: NSEvent) {
        guard configuredDoubleSpaceEnabled() else { return }
        guard !NSApp.isActive else { return }

        let cleanModifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard event.keyCode == UInt16(kVK_Space), cleanModifiers.isEmpty else {
            lastSpaceTime = 0
            return
        }

        let now = event.timestamp
        if now - lastSpaceTime <= 0.42 {
            lastSpaceTime = 0
            if let currentApp = NSWorkspace.shared.frontmostApplication {
                rememberExternalApp(currentApp)
            }
            targetApp = lastExternalApp
            captureFocusedTextElement()
            sendDeleteKey(times: 2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.showPanel()
            }
        } else {
            lastSpaceTime = now
        }
    }

    private func openPanelFromHotKey() {
        showPanel()
    }

    private func showPanel() {
        closeHistoryForComposerActivation()
        captureFocusedTextElement()

        if let currentApp = NSWorkspace.shared.frontmostApplication {
            rememberExternalApp(currentApp)
        }
        targetApp = lastExternalApp

        loadDraftIntoEditor()
        let directStatus = targetFocusedElement == nil ? "direct: no" : "direct: maybe"
        targetLabel.stringValue = "\(targetApp?.localizedName ?? "unknown") · \(directStatus) · \(configuredTriggerSummary())"
        toastLabel.stringValue = privateMode
            ? "Private mode on. History will not be saved."
            : hotkeyStatusMessage
        updateMainPanelPresentation(reposition: false)

        let hasSource = !sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasResult = !resultTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasSource && !hasResult {
            scheduleTranslation(delay: 0.2, force: true)
        }
        updateMainPanelPresentation(reposition: false)

        let mouse = NSEvent.mouseLocation
        let screenFrame = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame ?? NSScreen.main!.visibleFrame
        let size = panel.frame.size
        let inputBarHeight: CGFloat = 82
        let x = min(max(mouse.x - size.width / 2, screenFrame.minX + 16), screenFrame.maxX - size.width - 16)
        let preferredY = mouse.y - inputBarHeight - 18
        let y = min(max(preferredY, screenFrame.minY + 16), screenFrame.maxY - size.height - 16)

        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(sourceTextView)
    }

    private func closeHistoryForComposerActivation() {
        guard historyPanel?.isVisible == true else {
            return
        }
        historyPanel?.orderOut(nil)
    }

    @objc private func submitFromInputBar() {
        let source = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        translateNow()
    }

    @objc private func toggleUtilityControls() {
        utilityControlsExpanded.toggle()
        updateMainPanelPresentation()
    }

    private func updateMainPanelPresentation(reposition: Bool = true) {
        guard panel != nil else { return }

        let source = sourceTextView?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let result = resultTextView?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expanded = !source.isEmpty || !result.isEmpty

        sourcePlaceholderLabel?.isHidden = !source.isEmpty
        expandedContainerView?.isHidden = !expanded
        expandedContainerHeightConstraint?.constant = expanded ? 232 : 0
        expandedMainViews.forEach { $0.isHidden = !expanded }
        utilityControlsStack?.isHidden = !utilityControlsExpanded
        controlsToggleButton?.contentTintColor = utilityControlsExpanded
            ? NSColor(calibratedWhite: 0.08, alpha: 0.94)
            : NSColor.white.withAlphaComponent(0.78)
        controlsToggleButton?.layer?.backgroundColor = utilityControlsExpanded
            ? NSColor.white.withAlphaComponent(0.58).cgColor
            : NSColor.white.withAlphaComponent(0.12).cgColor

        let targetWidth: CGFloat = 780
        let targetHeight: CGFloat = expanded ? 328 : 82
        let frame = panel.frame
        guard abs(frame.width - targetWidth) > 0.5 || abs(frame.height - targetHeight) > 0.5 else {
            return
        }

        let screenFrame = NSScreen.screens.first(where: { $0.frame.intersects(frame) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let anchoredY = frame.minY
        let clampedY = min(max(anchoredY, screenFrame.minY + 16), screenFrame.maxY - targetHeight - 16)
        let newY = reposition ? clampedY : frame.minY
        panel.setFrame(
            NSRect(x: frame.minX, y: newY, width: targetWidth, height: targetHeight),
            display: true,
            animate: false
        )
    }

    @objc private func closePanel() {
        panel.orderOut(nil)
    }

    @objc private func togglePrivateMode() {
        privateMode.toggle()
        refreshPrivateModeButton()
        toastLabel.stringValue = privateMode
            ? "Private mode on. History will not be saved."
            : "Private mode off."
        closePanel()
    }

    private func refreshPrivateModeButton() {
        privateModeButton?.contentTintColor = privateMode
            ? NSColor(calibratedRed: 0.42, green: 0.96, blue: 0.79, alpha: 0.95)
            : NSColor.white.withAlphaComponent(0.78)
        privateModeButton?.layer?.backgroundColor = privateMode
            ? NSColor(calibratedRed: 0.42, green: 0.96, blue: 0.79, alpha: 0.18).cgColor
            : NSColor.white.withAlphaComponent(0.12).cgColor
    }

    @objc private func openFromStatusItem() {
        showPanel()
    }

    @objc private func resetTriggerToShortcut() {
        UserDefaults.standard.set(Int(defaultHotKeyCode), forKey: shortcutKeyCodeKey)
        UserDefaults.standard.set(Int(defaultHotKeyModifiers), forKey: shortcutModifiersKey)
        pendingShortcutKeyCode = defaultHotKeyCode
        pendingShortcutModifiers = defaultHotKeyModifiers
        shortcutButton?.title = configuredShortcutDisplay()
        applyTriggerSetting()
        refreshStatusMenu()
        toastLabel.stringValue = "Shortcut reset to Cmd+Shift+Y."
    }

    @objc private func toggleDoubleSpaceTrigger() {
        let enabled = !configuredDoubleSpaceEnabled()
        UserDefaults.standard.set(enabled, forKey: doubleSpaceEnabledKey)
        doubleSpaceButton?.state = enabled ? .on : .off
        applyTriggerSetting()
        refreshStatusMenu()
        toastLabel.stringValue = enabled ? "Double Space enabled." : "Double Space disabled."
    }

    @objc private func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func openSettings() {
        closePanel()

        if settingsWindow == nil {
            buildSettingsPanel()
        }

        loadSettingsIntoFields()
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if configuredAPIKey().isEmpty {
            settingsWindow?.makeFirstResponder(apiKeyField)
        }
    }

    private func buildSettingsPanel() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.hasShadow = true
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.minSize = NSSize(width: 680, height: 580)

        func settingsLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor = .labelColor) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = color
            return field
        }

        func settingsWrappingLabel(_ text: String, size: CGFloat, color: NSColor) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: size)
            field.textColor = color
            field.lineBreakMode = .byWordWrapping
            return field
        }

        func settingsTextField() -> NSTextField {
            let field = NSTextField(frame: .zero)
            field.font = .systemFont(ofSize: 13)
            field.bezelStyle = .roundedBezel
            field.focusRingType = .default
            field.lineBreakMode = .byTruncatingMiddle
            return field
        }

        func settingsSecureField() -> NSSecureTextField {
            let field = NSSecureTextField(frame: .zero)
            field.font = .systemFont(ofSize: 13)
            field.bezelStyle = .roundedBezel
            field.focusRingType = .default
            return field
        }

        func sidebarItem(_ title: String, symbol: String, selected: Bool = false) -> NSButton {
            let button = NSButton(title: title, target: nil, action: nil)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            button.imagePosition = .imageLeft
            button.alignment = .left
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
            button.contentTintColor = .labelColor
            button.wantsLayer = true
            button.layer?.cornerRadius = 7
            button.layer?.cornerCurve = .continuous
            if selected {
                button.layer?.backgroundColor = NSColor.selectedContentBackgroundColor.withAlphaComponent(0.24).cgColor
            }
            return button
        }

        func formLabel(_ text: String) -> NSTextField {
            let label = settingsLabel(text, size: 13, weight: .regular, color: .secondaryLabelColor)
            label.alignment = .right
            return label
        }

        func separator() -> NSBox {
            let box = NSBox()
            box.boxType = .separator
            return box
        }

        let root = NSView()
        installRootView(root, in: window)

        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .withinWindow
        sidebar.state = .active

        let contentBackground = NSVisualEffectView()
        contentBackground.material = .contentBackground
        contentBackground.blendingMode = .withinWindow
        contentBackground.state = .active

        let content = NSView()
        let sidebarTitle = settingsLabel("Translator", size: 13, weight: .semibold, color: .secondaryLabelColor)
        let sidebarGeneral = sidebarItem("General", symbol: "gearshape", selected: true)
        let sidebarProvider = sidebarItem("AI Provider", symbol: "sparkles")
        let sidebarLearning = sidebarItem("Learning", symbol: "graduationcap")
        let sidebarHistory = sidebarItem("History", symbol: "clock.arrow.circlepath")

        let title = settingsLabel("General", size: 21, weight: .semibold)
        let subtitle = settingsLabel("Control how the composer opens and which model handles translation.", size: 13, weight: .regular, color: .secondaryLabelColor)

        let shortcutsHeader = settingsLabel("Shortcuts", size: 13, weight: .semibold)
        let shortcutLabel = formLabel("Open composer")
        let shortcutButton = NSButton(title: configuredShortcutDisplay(), target: self, action: #selector(startShortcutRecording))
        shortcutButton.bezelStyle = .rounded
        shortcutButton.alignment = .center
        self.shortcutButton = shortcutButton

        let resetShortcutButton = NSButton(title: "Restore Default", target: self, action: #selector(resetTriggerToShortcut))
        resetShortcutButton.bezelStyle = .rounded

        let doubleSpaceLabel = formLabel("Typing trigger")
        let doubleSpaceButton = NSButton(checkboxWithTitle: "Also open with Double Space", target: nil, action: nil)
        doubleSpaceButton.font = .systemFont(ofSize: 13)
        self.doubleSpaceButton = doubleSpaceButton

        let doubleSpaceHint = settingsWrappingLabel(
            "Double Space is useful in text fields, but it may conflict with normal typing. Keep a keyboard shortcut registered as the reliable trigger.",
            size: 12,
            color: .tertiaryLabelColor
        )

        let separatorOne = separator()
        let providerHeader = settingsLabel("AI Provider", size: 13, weight: .semibold)
        let providerLabel = formLabel("Provider")
        let providerPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        providerPopup.addItems(withTitles: providerPresets.map(\.name))
        providerPopup.target = self
        providerPopup.action = #selector(providerChanged)
        self.providerPopup = providerPopup

        let baseLabel = formLabel("Base URL")
        let baseURLField = settingsTextField()
        self.baseURLField = baseURLField

        let modelLabel = formLabel("Model")
        let modelField = settingsTextField()
        self.modelField = modelField

        let keyLabel = formLabel("API Key")
        let apiKeyField = settingsSecureField()
        self.apiKeyField = apiKeyField

        let pasteKeyButton = NSButton(title: "Paste", target: self, action: #selector(pasteAPIKeyFromClipboard))
        pasteKeyButton.bezelStyle = .rounded

        let separatorTwo = separator()
        let storageHeader = settingsLabel("Storage", size: 13, weight: .semibold)
        let saveHistoryLabel = formLabel("History")
        let historySavingButton = NSButton(checkboxWithTitle: "Save translation history", target: nil, action: nil)
        historySavingButton.font = .systemFont(ofSize: 13)
        historySavingButton.target = self
        historySavingButton.action = #selector(historySavingChanged)
        self.historySavingButton = historySavingButton

        let historyBlurLabel = formLabel("Privacy")
        let historyBlurButton = NSButton(checkboxWithTitle: "Blur history on open", target: nil, action: nil)
        historyBlurButton.font = .systemFont(ofSize: 13)
        self.historyBlurOnOpenButton = historyBlurButton

        let historyContentLabel = formLabel("Save")
        let historyContentPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        historyContentPopup.addItems(withTitles: [historyContentEnglishOnly, historyContentChineseAndEnglish])
        self.historyContentPopup = historyContentPopup

        let historyRetentionLabel = formLabel("Retention")
        let historyRetentionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        historyRetentionPopup.addItems(withTitles: [
            historyRetentionToday,
            historyRetentionSevenDays,
            historyRetentionThirtyDays,
            historyRetentionForever
        ])
        self.historyRetentionPopup = historyRetentionPopup

        let clearHistoryButton = NSButton(title: "Clear History", target: self, action: #selector(clearHistoryFromSettings))
        clearHistoryButton.bezelStyle = .rounded

        let privacyText = settingsWrappingLabel(
            "History stays local on this Mac. Private mode always skips history, even when saving is enabled.",
            size: 12,
            color: .tertiaryLabelColor
        )

        let bottomSeparator = separator()

        let testButton = NSButton(title: "Test Connection", target: self, action: #selector(testSettings))
        testButton.bezelStyle = .rounded
        testButton.controlSize = .regular

        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveSettings))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let statusLabel = settingsLabel("", size: 12, weight: .regular, color: .secondaryLabelColor)
        statusLabel.lineBreakMode = .byTruncatingTail
        self.settingsStatusLabel = statusLabel

        [sidebar, contentBackground, content].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        [sidebarTitle, sidebarGeneral, sidebarProvider, sidebarLearning, sidebarHistory].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview($0)
        }
        [
            title, subtitle, shortcutsHeader, shortcutLabel, shortcutButton, resetShortcutButton,
            doubleSpaceLabel, doubleSpaceButton, doubleSpaceHint, separatorOne, providerHeader,
            providerLabel, providerPopup, baseLabel, baseURLField, modelLabel, modelField,
            keyLabel, apiKeyField, pasteKeyButton, separatorTwo, storageHeader, saveHistoryLabel,
            historySavingButton, historyBlurLabel, historyBlurButton, historyContentLabel, historyContentPopup, historyRetentionLabel,
            historyRetentionPopup, clearHistoryButton, privacyText,
            bottomSeparator, testButton, saveButton, statusLabel
        ].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview($0)
        }

        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 166),

            contentBackground.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            contentBackground.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentBackground.topAnchor.constraint(equalTo: root.topAnchor),
            contentBackground.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            content.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            sidebarTitle.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            sidebarTitle.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
            sidebarTitle.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 22),

            sidebarGeneral.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
            sidebarGeneral.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
            sidebarGeneral.topAnchor.constraint(equalTo: sidebarTitle.bottomAnchor, constant: 16),
            sidebarGeneral.heightAnchor.constraint(equalToConstant: 30),

            sidebarProvider.leadingAnchor.constraint(equalTo: sidebarGeneral.leadingAnchor),
            sidebarProvider.trailingAnchor.constraint(equalTo: sidebarGeneral.trailingAnchor),
            sidebarProvider.topAnchor.constraint(equalTo: sidebarGeneral.bottomAnchor, constant: 4),
            sidebarProvider.heightAnchor.constraint(equalToConstant: 30),

            sidebarLearning.leadingAnchor.constraint(equalTo: sidebarGeneral.leadingAnchor),
            sidebarLearning.trailingAnchor.constraint(equalTo: sidebarGeneral.trailingAnchor),
            sidebarLearning.topAnchor.constraint(equalTo: sidebarProvider.bottomAnchor, constant: 4),
            sidebarLearning.heightAnchor.constraint(equalToConstant: 30),

            sidebarHistory.leadingAnchor.constraint(equalTo: sidebarGeneral.leadingAnchor),
            sidebarHistory.trailingAnchor.constraint(equalTo: sidebarGeneral.trailingAnchor),
            sidebarHistory.topAnchor.constraint(equalTo: sidebarLearning.bottomAnchor, constant: 4),
            sidebarHistory.heightAnchor.constraint(equalToConstant: 30),

            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 32),
            title.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -32),
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 26),

            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),

            shortcutsHeader.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            shortcutsHeader.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 26),

            shortcutLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            shortcutLabel.topAnchor.constraint(equalTo: shortcutsHeader.bottomAnchor, constant: 18),
            shortcutLabel.widthAnchor.constraint(equalToConstant: 118),

            shortcutButton.leadingAnchor.constraint(equalTo: shortcutLabel.trailingAnchor, constant: 16),
            shortcutButton.centerYAnchor.constraint(equalTo: shortcutLabel.centerYAnchor),
            shortcutButton.widthAnchor.constraint(equalToConstant: 164),

            resetShortcutButton.leadingAnchor.constraint(equalTo: shortcutButton.trailingAnchor, constant: 8),
            resetShortcutButton.centerYAnchor.constraint(equalTo: shortcutButton.centerYAnchor),
            resetShortcutButton.widthAnchor.constraint(equalToConstant: 124),

            doubleSpaceLabel.leadingAnchor.constraint(equalTo: shortcutLabel.leadingAnchor),
            doubleSpaceLabel.topAnchor.constraint(equalTo: shortcutLabel.bottomAnchor, constant: 18),
            doubleSpaceLabel.widthAnchor.constraint(equalTo: shortcutLabel.widthAnchor),

            doubleSpaceButton.leadingAnchor.constraint(equalTo: shortcutButton.leadingAnchor),
            doubleSpaceButton.centerYAnchor.constraint(equalTo: doubleSpaceLabel.centerYAnchor),

            doubleSpaceHint.leadingAnchor.constraint(equalTo: shortcutButton.leadingAnchor),
            doubleSpaceHint.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            doubleSpaceHint.topAnchor.constraint(equalTo: doubleSpaceButton.bottomAnchor, constant: 5),

            separatorOne.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            separatorOne.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            separatorOne.topAnchor.constraint(equalTo: doubleSpaceHint.bottomAnchor, constant: 18),

            providerHeader.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            providerHeader.topAnchor.constraint(equalTo: separatorOne.bottomAnchor, constant: 18),

            providerLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            providerLabel.topAnchor.constraint(equalTo: providerHeader.bottomAnchor, constant: 18),
            providerLabel.widthAnchor.constraint(equalToConstant: 118),

            providerPopup.leadingAnchor.constraint(equalTo: providerLabel.trailingAnchor, constant: 16),
            providerPopup.centerYAnchor.constraint(equalTo: providerLabel.centerYAnchor),
            providerPopup.widthAnchor.constraint(equalToConstant: 208),

            baseLabel.leadingAnchor.constraint(equalTo: providerLabel.leadingAnchor),
            baseLabel.topAnchor.constraint(equalTo: providerLabel.bottomAnchor, constant: 24),
            baseLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            baseURLField.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            baseURLField.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            baseURLField.centerYAnchor.constraint(equalTo: baseLabel.centerYAnchor),

            modelLabel.leadingAnchor.constraint(equalTo: providerLabel.leadingAnchor),
            modelLabel.topAnchor.constraint(equalTo: baseLabel.bottomAnchor, constant: 24),
            modelLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            modelField.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            modelField.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            modelField.centerYAnchor.constraint(equalTo: modelLabel.centerYAnchor),

            keyLabel.leadingAnchor.constraint(equalTo: providerLabel.leadingAnchor),
            keyLabel.topAnchor.constraint(equalTo: modelLabel.bottomAnchor, constant: 24),
            keyLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            apiKeyField.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            apiKeyField.trailingAnchor.constraint(equalTo: pasteKeyButton.leadingAnchor, constant: -8),
            apiKeyField.centerYAnchor.constraint(equalTo: keyLabel.centerYAnchor),

            pasteKeyButton.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            pasteKeyButton.centerYAnchor.constraint(equalTo: keyLabel.centerYAnchor),
            pasteKeyButton.widthAnchor.constraint(equalToConstant: 72),

            separatorTwo.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            separatorTwo.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            separatorTwo.topAnchor.constraint(equalTo: keyLabel.bottomAnchor, constant: 20),

            storageHeader.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            storageHeader.topAnchor.constraint(equalTo: separatorTwo.bottomAnchor, constant: 18),

            saveHistoryLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            saveHistoryLabel.topAnchor.constraint(equalTo: storageHeader.bottomAnchor, constant: 18),
            saveHistoryLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            historySavingButton.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            historySavingButton.centerYAnchor.constraint(equalTo: saveHistoryLabel.centerYAnchor),

            historyBlurLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            historyBlurLabel.topAnchor.constraint(equalTo: saveHistoryLabel.bottomAnchor, constant: 22),
            historyBlurLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            historyBlurButton.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            historyBlurButton.centerYAnchor.constraint(equalTo: historyBlurLabel.centerYAnchor),

            historyContentLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            historyContentLabel.topAnchor.constraint(equalTo: historyBlurLabel.bottomAnchor, constant: 22),
            historyContentLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            historyContentPopup.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            historyContentPopup.centerYAnchor.constraint(equalTo: historyContentLabel.centerYAnchor),
            historyContentPopup.widthAnchor.constraint(equalToConstant: 208),

            historyRetentionLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            historyRetentionLabel.topAnchor.constraint(equalTo: historyContentLabel.bottomAnchor, constant: 22),
            historyRetentionLabel.widthAnchor.constraint(equalTo: providerLabel.widthAnchor),

            historyRetentionPopup.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            historyRetentionPopup.centerYAnchor.constraint(equalTo: historyRetentionLabel.centerYAnchor),
            historyRetentionPopup.widthAnchor.constraint(equalToConstant: 208),

            clearHistoryButton.leadingAnchor.constraint(equalTo: historyRetentionPopup.trailingAnchor, constant: 8),
            clearHistoryButton.centerYAnchor.constraint(equalTo: historyRetentionPopup.centerYAnchor),
            clearHistoryButton.widthAnchor.constraint(equalToConstant: 106),

            privacyText.leadingAnchor.constraint(equalTo: providerPopup.leadingAnchor),
            privacyText.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            privacyText.topAnchor.constraint(equalTo: historyRetentionPopup.bottomAnchor, constant: 8),
            privacyText.bottomAnchor.constraint(lessThanOrEqualTo: bottomSeparator.topAnchor, constant: -12),

            bottomSeparator.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomSeparator.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -54),

            testButton.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            testButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),

            saveButton.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            saveButton.bottomAnchor.constraint(equalTo: testButton.bottomAnchor),
            saveButton.widthAnchor.constraint(equalToConstant: 74),

            statusLabel.leadingAnchor.constraint(equalTo: testButton.trailingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -12),
            statusLabel.centerYAnchor.constraint(equalTo: testButton.centerYAnchor)
        ])

        settingsWindow = window
    }

    private func loadSettingsIntoFields() {
        pendingShortcutKeyCode = configuredHotKeyCode()
        pendingShortcutModifiers = configuredHotKeyModifiers()
        shortcutButton?.title = configuredShortcutDisplay()
        doubleSpaceButton?.state = configuredDoubleSpaceEnabled() ? .on : .off
        providerPopup?.selectItem(withTitle: configuredProvider())
        baseURLField?.stringValue = configuredBaseURL()
        modelField?.stringValue = configuredModel()
        apiKeyField?.stringValue = configuredAPIKey()
        historySavingButton?.state = configuredHistorySavingEnabled() ? .on : .off
        historyBlurOnOpenButton?.state = configuredHistoryBlurOnOpen() ? .on : .off
        historyContentPopup?.selectItem(withTitle: configuredHistoryContentMode())
        historyRetentionPopup?.selectItem(withTitle: configuredHistoryRetention())
        refreshHistorySettingsControls()
        settingsStatusLabel?.stringValue = configuredAPIKey().isEmpty ? "Add an API key to enable translation." : ""
    }

    @objc private func historySavingChanged() {
        refreshHistorySettingsControls()
    }

    private func refreshHistorySettingsControls() {
        let enabled = historySavingButton?.state == .on
        historyContentPopup?.isEnabled = enabled
        historyRetentionPopup?.isEnabled = enabled
    }

    @objc private func providerChanged() {
        guard let selected = providerPopup?.titleOfSelectedItem,
              let preset = providerPresets.first(where: { $0.name == selected })
        else { return }

        baseURLField?.stringValue = preset.baseURL
        modelField?.stringValue = preset.model
        settingsStatusLabel?.stringValue = "Preset loaded. Save to apply."
    }

    @objc private func pasteAPIKeyFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            settingsStatusLabel?.stringValue = "Clipboard is empty."
            return
        }

        apiKeyField?.stringValue = text
        settingsStatusLabel?.stringValue = "API key pasted. Save to apply."
    }

    @objc private func saveSettings() {
        persistSettings(closeWindow: true)
    }

    @objc private func clearHistoryFromSettings() {
        clearHistory()
        settingsStatusLabel?.stringValue = "History cleared."
    }

    @objc private func startShortcutRecording() {
        shortcutRecorderMonitor.map(NSEvent.removeMonitor)
        shortcutButton?.title = "Type shortcut..."
        settingsStatusLabel?.stringValue = "Press a key combination. Esc cancels."
        settingsWindow?.makeFirstResponder(shortcutButton)

        shortcutRecorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.captureShortcut(event)
            return nil
        }
    }

    private func stopShortcutRecording() {
        if let shortcutRecorderMonitor {
            NSEvent.removeMonitor(shortcutRecorderMonitor)
            self.shortcutRecorderMonitor = nil
        }
    }

    private func captureShortcut(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            stopShortcutRecording()
            shortcutButton?.title = shortcutDisplay(keyCode: pendingShortcutKeyCode, modifiers: pendingShortcutModifiers)
            settingsStatusLabel?.stringValue = "Shortcut recording cancelled."
            return
        }

        let cleanFlags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let modifiers = carbonModifiers(from: cleanFlags)
        guard modifiers != 0 else {
            settingsStatusLabel?.stringValue = "Use at least one modifier key, or enable Double Space below."
            return
        }

        pendingShortcutKeyCode = UInt32(event.keyCode)
        pendingShortcutModifiers = modifiers
        shortcutButton?.title = shortcutDisplay(keyCode: pendingShortcutKeyCode, modifiers: pendingShortcutModifiers)
        settingsStatusLabel?.stringValue = "Shortcut captured. Save to apply."
        stopShortcutRecording()
    }

    private func persistSettings(closeWindow: Bool) {
        let provider = providerPopup?.titleOfSelectedItem ?? "Custom"
        let baseURL = baseURLField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let model = modelField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let apiKey = apiKeyField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let doubleSpaceEnabled = doubleSpaceButton?.state == .on
        let historySavingEnabled = historySavingButton?.state == .on
        let historyBlurOnOpen = historyBlurOnOpenButton?.state == .on
        let historyContentMode = historyContentPopup?.titleOfSelectedItem ?? historyContentEnglishOnly
        let historyRetention = historyRetentionPopup?.titleOfSelectedItem ?? historyRetentionSevenDays

        stopShortcutRecording()
        UserDefaults.standard.set(Int(pendingShortcutKeyCode), forKey: shortcutKeyCodeKey)
        UserDefaults.standard.set(Int(pendingShortcutModifiers), forKey: shortcutModifiersKey)
        UserDefaults.standard.set(doubleSpaceEnabled, forKey: doubleSpaceEnabledKey)
        UserDefaults.standard.set(historySavingEnabled, forKey: historySavingEnabledKey)
        UserDefaults.standard.set(historyBlurOnOpen, forKey: historyBlurOnOpenKey)
        UserDefaults.standard.set(historyContentMode, forKey: historyContentModeKey)
        UserDefaults.standard.set(historyRetention, forKey: historyRetentionKey)
        UserDefaults.standard.set(provider, forKey: providerKey)
        UserDefaults.standard.set(baseURL, forKey: baseURLKey)
        UserDefaults.standard.set(model, forKey: modelKey)
        UserDefaults.standard.set(apiKey, forKey: apiKeyKey)
        applyTriggerSetting()
        refreshStatusMenu()
        settingsStatusLabel?.stringValue = "Saved."
        toastLabel.stringValue = "Settings saved."
        if closeWindow {
            closeSettings()
        }
    }

    @objc private func testSettings() {
        persistSettings(closeWindow: false)
        settingsStatusLabel?.stringValue = "Testing..."
        requestChatCompletion(
            messages: [
                ChatMessage(role: "system", content: "Reply with exactly: OK"),
                ChatMessage(role: "user", content: "test")
            ],
            temperature: 0
        ) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self?.settingsStatusLabel?.stringValue = "Connected."
                case .failure(let error):
                    self?.settingsStatusLabel?.stringValue = "Error: \(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func closeSettings() {
        stopShortcutRecording()
        settingsWindow?.orderOut(nil)
    }

    private func openLearningWindow(text: String) {
        if learningWindow == nil {
            buildLearningWindow()
        }

        learningTextView?.string = text
        learningWindow?.center()
        learningWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildLearningWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "English Learning"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 560, height: 420)

        let root = glassRootView()
        let content = NSView()
        let title = label("讲解", size: 17, weight: .semibold, alpha: 0.94)
        let closeButton = iconButton("xmark", tooltip: "Close")
        closeButton.target = self
        closeButton.action = #selector(closeLearningWindow)

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = NSColor.white.withAlphaComponent(0.92)
        textView.font = .systemFont(ofSize: 14)
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.textContainer?.widthTracksTextView = true
        learningTextView = textView

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 12
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor

        [content, title, closeButton, scroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        installRootView(root, in: window)
        root.addSubview(content)
        [title, closeButton, scroll].forEach(content.addSubview)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -22),

            title.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            title.topAnchor.constraint(equalTo: content.topAnchor),

            closeButton.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            closeButton.topAnchor.constraint(equalTo: content.topAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 30),
            closeButton.heightAnchor.constraint(equalToConstant: 30),

            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        learningWindow = window
    }

    @objc private func closeLearningWindow() {
        learningWindow?.orderOut(nil)
    }

    @objc private func openHistory() {
        closePanel()

        if historyPanel == nil {
            buildHistoryPanel()
        }

        refreshHistoryList()
        historyIsBlurred = configuredHistoryBlurOnOpen()
        selectHistorySidebarTab("history")
        showHistoryPanel()
    }

    private func showHistoryPanel() {
        let screenFrame = historyScreenFrame()
        let panelWidth = min(max(screenFrame.width * 0.34, 420), 540)
        let panelHeight = max(520, screenFrame.height)
        let frame = NSRect(
            x: screenFrame.maxX - panelWidth,
            y: screenFrame.minY,
            width: panelWidth,
            height: panelHeight
        )

        historyPanel?.setFrame(frame, display: true)
        historyPanel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func historyScreenFrame() -> NSRect {
        if panel.isVisible {
            let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return screen.visibleFrame
            }
        }

        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func buildHistoryPanel() {
        let panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 720),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 24
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.2).cgColor

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)

        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(calibratedRed: 0.8, green: 0.75, blue: 0.9, alpha: 0.13).cgColor

        let rail = NSVisualEffectView()
        rail.material = .sidebar
        rail.blendingMode = .withinWindow
        rail.state = .active
        rail.appearance = NSAppearance(named: .darkAqua)
        rail.wantsLayer = true
        rail.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor

        func railButton(_ symbol: String, tooltip: String, selected: Bool = false) -> NSButton {
            let button = NSButton()
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.toolTip = tooltip
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.contentTintColor = selected
                ? NSColor(calibratedWhite: 0.04, alpha: 0.95)
                : NSColor.white.withAlphaComponent(0.76)
            button.wantsLayer = true
            button.layer?.cornerRadius = 10
            button.layer?.cornerCurve = .continuous
            button.layer?.backgroundColor = selected
                ? NSColor.white.withAlphaComponent(0.72).cgColor
                : NSColor.clear.cgColor
            return button
        }

        let topRailStack = NSStackView()
        topRailStack.orientation = .vertical
        topRailStack.alignment = .centerX
        topRailStack.spacing = 10

        let bottomRailStack = NSStackView()
        bottomRailStack.orientation = .vertical
        bottomRailStack.alignment = .centerX
        bottomRailStack.spacing = 10

        let content = NSView()
        let title = label("History", size: 18, weight: .semibold, alpha: 0.94)
        historyTitleLabel = title
        let subtitle = label("Saved translations", size: 11, weight: .regular, alpha: 0.46)
        historySubtitleLabel = subtitle
        let revealButton = button("Reveal")
        revealButton.target = self
        revealButton.action = #selector(toggleHistoryBlur)
        historyRevealButton = revealButton

        let clearButton = button("Clear")
        clearButton.target = self
        clearButton.action = #selector(clearHistory)
        historyClearButton = clearButton

        let closeButton = iconButton("xmark", tooltip: "Close")
        closeButton.target = self
        closeButton.action = #selector(closeHistory)

        let historyActionsStack = NSStackView()
        historyActionsStack.orientation = .horizontal
        historyActionsStack.alignment = .centerY
        historyActionsStack.spacing = 8

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 14, right: 0)
        historyStack = stack

        let scroll = NSScrollView()
        scroll.documentView = stack
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        historyListScrollView = scroll

        let explainTextView = NSTextView()
        explainTextView.isEditable = false
        explainTextView.isSelectable = true
        explainTextView.drawsBackground = false
        explainTextView.textColor = NSColor.white.withAlphaComponent(0.92)
        explainTextView.font = .systemFont(ofSize: 13)
        explainTextView.textContainerInset = NSSize(width: 14, height: 14)
        explainTextView.minSize = NSSize(width: 0, height: 0)
        explainTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        explainTextView.isVerticallyResizable = true
        explainTextView.isHorizontallyResizable = false
        explainTextView.autoresizingMask = [.width]
        explainTextView.textContainer?.widthTracksTextView = true
        explainTextView.textContainer?.heightTracksTextView = false
        explainTextView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        explainTextView.frame = NSRect(x: 0, y: 0, width: 360, height: 560)
        explainTextView.string = "Select a translation and click 讲解."
        historyExplainTextView = explainTextView

        let explainScroll = NSScrollView()
        explainScroll.documentView = explainTextView
        explainScroll.hasVerticalScroller = true
        explainScroll.drawsBackground = false
        explainScroll.borderType = .noBorder
        explainScroll.autohidesScrollers = true
        explainScroll.scrollerStyle = .overlay
        explainScroll.wantsLayer = true
        explainScroll.layer?.cornerRadius = 14
        explainScroll.layer?.cornerCurve = .continuous
        explainScroll.layer?.borderWidth = 1
        explainScroll.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        explainScroll.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        historyExplainScrollView = explainScroll

        let explainLoading = NSProgressIndicator()
        explainLoading.style = .spinning
        explainLoading.controlSize = .regular
        explainLoading.isDisplayedWhenStopped = false
        historyExplainLoadingIndicator = explainLoading

        let explainStatus = label("", size: 12, weight: .regular, alpha: 0.58)
        explainStatus.alignment = .center
        historyExplainStatusLabel = explainStatus

        let blurOverlay = NSVisualEffectView()
        blurOverlay.material = .hudWindow
        blurOverlay.blendingMode = .withinWindow
        blurOverlay.state = .active
        blurOverlay.appearance = NSAppearance(named: .darkAqua)
        blurOverlay.wantsLayer = true
        blurOverlay.layer?.cornerRadius = 14
        blurOverlay.layer?.cornerCurve = .continuous
        blurOverlay.layer?.masksToBounds = true
        blurOverlay.layer?.borderWidth = 1
        blurOverlay.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        historyBlurOverlay = blurOverlay

        let hiddenTitle = label("History hidden", size: 15, weight: .semibold, alpha: 0.88)
        let hiddenHint = label("Use Reveal to show saved text.", size: 12, weight: .regular, alpha: 0.52)

        [root, effect, tint, rail, topRailStack, bottomRailStack, content, title, subtitle, historyActionsStack, revealButton, clearButton,
         closeButton, scroll, stack, explainScroll, explainLoading, explainStatus, blurOverlay, hiddenTitle, hiddenHint].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        installRootView(root, in: panel)
        root.addSubview(effect)
        root.addSubview(tint)
        root.addSubview(rail)
        root.addSubview(content)
        rail.addSubview(topRailStack)
        rail.addSubview(bottomRailStack)
        let historyRailButton = railButton("clock.arrow.circlepath", tooltip: "History", selected: true)
        historyRailButton.target = self
        historyRailButton.action = #selector(showHistorySidebarTab)
        historyRailHistoryButton = historyRailButton

        let explainRailButton = railButton("graduationcap", tooltip: "讲解")
        explainRailButton.target = self
        explainRailButton.action = #selector(showExplainSidebarTab)
        historyRailExplainButton = explainRailButton

        [
            historyRailButton,
            railButton("calendar", tooltip: "Retention"),
            railButton("doc.text", tooltip: "Saved text"),
            railButton("slider.horizontal.3", tooltip: "Filters"),
            railButton("globe", tooltip: "Language"),
            explainRailButton,
            railButton("lock.shield", tooltip: "Privacy")
        ].forEach { button in
            button.translatesAutoresizingMaskIntoConstraints = false
            topRailStack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalToConstant: 34).isActive = true
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        }
        [
            railButton("crown", tooltip: "Pro"),
            railButton("questionmark.circle", tooltip: "Help")
        ].forEach { button in
            button.translatesAutoresizingMaskIntoConstraints = false
            bottomRailStack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalToConstant: 34).isActive = true
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        }
        [revealButton, clearButton, closeButton].forEach(historyActionsStack.addArrangedSubview)
        [title, subtitle, historyActionsStack, scroll, explainScroll, explainLoading, explainStatus, blurOverlay].forEach(content.addSubview)
        [hiddenTitle, hiddenHint].forEach(blurOverlay.addSubview)

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            effect.topAnchor.constraint(equalTo: root.topAnchor),
            effect.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            tint.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: root.topAnchor),
            tint.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            rail.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            rail.topAnchor.constraint(equalTo: root.topAnchor),
            rail.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            rail.widthAnchor.constraint(equalToConstant: 62),

            topRailStack.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            topRailStack.topAnchor.constraint(equalTo: rail.topAnchor, constant: 18),

            bottomRailStack.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            bottomRailStack.bottomAnchor.constraint(equalTo: rail.bottomAnchor, constant: -18),

            content.leadingAnchor.constraint(equalTo: rail.trailingAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),

            title.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            title.topAnchor.constraint(equalTo: content.topAnchor),

            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),

            historyActionsStack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            historyActionsStack.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            historyActionsStack.heightAnchor.constraint(equalToConstant: 28),

            revealButton.widthAnchor.constraint(equalToConstant: 72),
            revealButton.heightAnchor.constraint(equalToConstant: 28),

            clearButton.widthAnchor.constraint(equalToConstant: 64),
            clearButton.heightAnchor.constraint(equalToConstant: 28),

            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 28),

            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 18),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            explainScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            explainScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            explainScroll.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 18),
            explainScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            explainLoading.centerXAnchor.constraint(equalTo: explainScroll.centerXAnchor),
            explainLoading.centerYAnchor.constraint(equalTo: explainScroll.centerYAnchor, constant: -18),

            explainStatus.leadingAnchor.constraint(equalTo: explainScroll.leadingAnchor, constant: 20),
            explainStatus.trailingAnchor.constraint(equalTo: explainScroll.trailingAnchor, constant: -20),
            explainStatus.topAnchor.constraint(equalTo: explainLoading.bottomAnchor, constant: 12),

            blurOverlay.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            blurOverlay.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            blurOverlay.topAnchor.constraint(equalTo: scroll.topAnchor),
            blurOverlay.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),

            hiddenTitle.centerXAnchor.constraint(equalTo: blurOverlay.centerXAnchor),
            hiddenTitle.centerYAnchor.constraint(equalTo: blurOverlay.centerYAnchor, constant: -12),

            hiddenHint.centerXAnchor.constraint(equalTo: blurOverlay.centerXAnchor),
            hiddenHint.topAnchor.constraint(equalTo: hiddenTitle.bottomAnchor, constant: 6),

            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor, constant: -12),
            stack.bottomAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.bottomAnchor)
        ])

        historyPanel = panel
        selectHistorySidebarTab("history")
    }

    @objc private func showHistorySidebarTab() {
        selectHistorySidebarTab("history")
    }

    @objc private func showExplainSidebarTab() {
        selectHistorySidebarTab("explain")
    }

    private func selectHistorySidebarTab(_ tab: String) {
        historySidebarTab = tab
        let isHistory = tab == "history"

        historyTitleLabel?.stringValue = isHistory ? "History" : "讲解"
        historySubtitleLabel?.stringValue = isHistory ? "Saved translations" : "Grammar, vocabulary, and reusable patterns"
        historyListScrollView?.isHidden = !isHistory
        historyExplainScrollView?.isHidden = isHistory
        historyExplainLoadingIndicator?.isHidden = isHistory
        historyExplainStatusLabel?.isHidden = isHistory
        historyBlurOverlay?.isHidden = !isHistory || !historyIsBlurred
        historyRevealButton?.isHidden = !isHistory
        historyClearButton?.isHidden = !isHistory

        styleHistoryRailButton(historyRailHistoryButton, selected: isHistory)
        styleHistoryRailButton(historyRailExplainButton, selected: !isHistory)
        applyHistoryBlurState()
    }

    private func styleHistoryRailButton(_ button: NSButton?, selected: Bool) {
        button?.contentTintColor = selected
            ? NSColor(calibratedWhite: 0.04, alpha: 0.95)
            : NSColor.white.withAlphaComponent(0.76)
        button?.layer?.backgroundColor = selected
            ? NSColor.white.withAlphaComponent(0.72).cgColor
            : NSColor.clear.cgColor
    }

    private func showHistoryExplanationLoading(_ message: String) {
        if historyPanel == nil {
            buildHistoryPanel()
        }
        selectHistorySidebarTab("explain")
        historyExplainTextView?.string = ""
        historyExplainStatusLabel?.stringValue = message
        historyExplainLoadingIndicator?.isHidden = false
        historyExplainLoadingIndicator?.startAnimation(nil)
        showHistoryPanel()
    }

    private func showHistoryExplanationCard(_ card: String) {
        selectHistorySidebarTab("explain")
        historyExplainLoadingIndicator?.stopAnimation(nil)
        historyExplainStatusLabel?.stringValue = ""
        if let textView = historyExplainTextView {
            textView.string = card
            textView.needsLayout = true
            if let container = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: container)
            }
            textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        showHistoryPanel()
    }

    private func showHistoryExplanationError(_ message: String) {
        selectHistorySidebarTab("explain")
        historyExplainLoadingIndicator?.stopAnimation(nil)
        historyExplainStatusLabel?.stringValue = message
        historyExplainTextView?.string = ""
        showHistoryPanel()
    }

    @objc private func toggleHistoryBlur() {
        historyIsBlurred.toggle()
        applyHistoryBlurState()
    }

    private func applyHistoryBlurState() {
        historyBlurOverlay?.isHidden = historySidebarTab != "history" || !historyIsBlurred
        historyRevealButton?.title = historyIsBlurred ? "Reveal" : "Hide"
        historyRevealButton?.toolTip = historyIsBlurred
            ? "Reveal saved history"
            : "Hide saved history"
    }

    private func refreshHistoryList() {
        guard let historyStack else { return }

        historyStack.arrangedSubviews.forEach {
            historyStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let entries = historyEntries()
        if entries.isEmpty {
            let empty = label("No history yet.", size: 13, weight: .regular, alpha: 0.64)
            historyStack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: historyStack.widthAnchor).isActive = true
            return
        }

        for (index, entry) in entries.enumerated() {
            let row = historyRow(entry: entry, index: index)
            historyStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: historyStack.widthAnchor).isActive = true
        }
    }

    private func historyRow(entry: HistoryEntry, index: Int) -> NSView {
        let row = NSView()
        row.wantsLayer = true
        row.layer?.cornerRadius = 10
        row.layer?.borderWidth = 1
        row.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        row.layer?.cornerCurve = .continuous
        row.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor

        let timeLabel = label(formatHistoryDate(entry.createdAt), size: 11, weight: .regular, alpha: 0.48)
        let sourceText = entry.source.isEmpty ? "Source not saved" : entry.source
        let sourceLabel = wrappingLabel(sourceText, size: 12, weight: .regular, alpha: entry.source.isEmpty ? 0.46 : 0.72)
        let resultLabel = wrappingLabel(entry.result, size: 13, weight: .semibold, alpha: 0.94)

        let rowActionsStack = NSStackView()
        rowActionsStack.orientation = .horizontal
        rowActionsStack.alignment = .centerY
        rowActionsStack.spacing = 8

        let hasLearningCard = !(entry.learningCard?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let explainButton = button(hasLearningCard ? "查看" : "讲解")
        explainButton.tag = index
        explainButton.target = self
        explainButton.action = #selector(explainHistoryEntry(_:))

        let useButton = button("Use")
        useButton.tag = index
        useButton.target = self
        useButton.action = #selector(useHistoryEntry(_:))

        let copyButton = button("Copy")
        copyButton.tag = index
        copyButton.target = self
        copyButton.action = #selector(copyHistoryEntry(_:))

        let deleteButton = iconButton("trash", tooltip: "Delete")
        deleteButton.tag = index
        deleteButton.target = self
        deleteButton.action = #selector(deleteHistoryEntry(_:))

        [timeLabel, sourceLabel, resultLabel, rowActionsStack, explainButton, useButton, copyButton, deleteButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        [explainButton, useButton, copyButton, deleteButton].forEach(rowActionsStack.addArrangedSubview)
        [timeLabel, sourceLabel, resultLabel, rowActionsStack].forEach {
            row.addSubview($0)
        }

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 116),

            timeLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            timeLabel.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),

            rowActionsStack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -10),
            rowActionsStack.centerYAnchor.constraint(equalTo: timeLabel.centerYAnchor),
            rowActionsStack.heightAnchor.constraint(equalToConstant: 28),

            explainButton.widthAnchor.constraint(equalToConstant: 58),
            explainButton.heightAnchor.constraint(equalToConstant: 28),

            useButton.widthAnchor.constraint(equalToConstant: 52),
            useButton.heightAnchor.constraint(equalToConstant: 28),

            copyButton.widthAnchor.constraint(equalToConstant: 58),
            copyButton.heightAnchor.constraint(equalToConstant: 28),

            deleteButton.widthAnchor.constraint(equalToConstant: 30),
            deleteButton.heightAnchor.constraint(equalToConstant: 28),

            sourceLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            sourceLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            sourceLabel.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 8),

            resultLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            resultLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            resultLabel.topAnchor.constraint(equalTo: sourceLabel.bottomAnchor, constant: 8),
            resultLabel.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -12)
        ])

        return row
    }

    @objc private func useHistoryEntry(_ sender: NSButton) {
        let entries = historyEntries()
        guard sender.tag >= 0, sender.tag < entries.count else { return }
        let entry = entries[sender.tag]

        isApplyingProgrammaticText = true
        sourceTextView.string = entry.source
        resultTextView.string = entry.result
        isApplyingProgrammaticText = false
        userEditedResult = true
        saveDraft()

        historyPanel?.orderOut(nil)
        showPanel()
    }

    @objc private func copyHistoryEntry(_ sender: NSButton) {
        let entries = historyEntries()
        guard sender.tag >= 0, sender.tag < entries.count else { return }
        _ = writeClipboardText(entries[sender.tag].result)
    }

    @objc private func explainHistoryEntry(_ sender: NSButton) {
        let entries = historyEntries()
        guard sender.tag >= 0, sender.tag < entries.count else { return }
        let entry = entries[sender.tag]
        generateLearningCard(source: entry.source, result: entry.result, historyEntryID: entry.id)
    }

    @objc private func deleteHistoryEntry(_ sender: NSButton) {
        var entries = historyEntries()
        guard sender.tag >= 0, sender.tag < entries.count else { return }
        entries.remove(at: sender.tag)
        saveHistoryEntries(entries)
        refreshHistoryList()
        applyHistoryBlurState()
    }

    @objc private func clearHistory() {
        UserDefaults.standard.removeObject(forKey: historyKey)
        refreshHistoryList()
        applyHistoryBlurState()
    }

    @objc private func closeHistory() {
        historyPanel?.orderOut(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    func textDidChange(_ notification: Notification) {
        if isApplyingProgrammaticText {
            return
        }

        guard let textView = notification.object as? NSTextView else { return }
        if textView === resultTextView {
            userEditedResult = true
            saveDraft()
            updateMainPanelPresentation()
            return
        }
        if textView === sourceTextView {
            userEditedResult = false
            saveDraft()
            updateMainPanelPresentation()
            scheduleTranslation()
        }
    }

    private func loadDraftIntoEditor() {
        let defaults = UserDefaults.standard
        let savedSource = defaults.string(forKey: draftSourceKey) ?? ""
        let savedResult = defaults.string(forKey: draftResultKey) ?? ""

        isApplyingProgrammaticText = true
        sourceTextView.string = savedSource
        resultTextView.string = savedResult
        isApplyingProgrammaticText = false

        userEditedResult = false
        updateMainPanelPresentation(reposition: false)
    }

    private func saveDraft() {
        let defaults = UserDefaults.standard
        defaults.set(sourceTextView.string, forKey: draftSourceKey)
        defaults.set(resultTextView.string, forKey: draftResultKey)
    }

    private func historyEntries() -> [HistoryEntry] {
        guard
            let data = UserDefaults.standard.data(forKey: historyKey),
            let entries = try? JSONDecoder().decode([HistoryEntry].self, from: data)
        else {
            return []
        }

        return prunedHistoryEntries(entries)
    }

    private func saveHistoryEntries(_ entries: [HistoryEntry]) {
        let prunedEntries = Array(prunedHistoryEntries(entries).prefix(50))
        guard let data = try? JSONEncoder().encode(prunedEntries) else {
            return
        }
        UserDefaults.standard.set(data, forKey: historyKey)
    }

    private func prunedHistoryEntries(_ entries: [HistoryEntry]) -> [HistoryEntry] {
        guard let cutoff = historyRetentionCutoff() else {
            return entries
        }
        return entries.filter { $0.createdAt >= cutoff }
    }

    private func recordHistory(source: String, result: String) {
        guard configuredHistorySavingEnabled(), !privateMode else {
            return
        }

        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResult = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanResult.isEmpty else {
            return
        }

        let savedSource = configuredHistoryContentMode() == historyContentChineseAndEnglish
            ? cleanSource
            : ""
        if configuredHistoryContentMode() == historyContentChineseAndEnglish, savedSource.isEmpty {
            return
        }

        let existingEntry = historyEntries().first {
            $0.source == savedSource && $0.result == cleanResult
        }
        let entry = HistoryEntry(
            id: existingEntry?.id ?? UUID().uuidString,
            source: savedSource,
            result: cleanResult,
            createdAt: Date().timeIntervalSince1970,
            learningCard: existingEntry?.learningCard
        )

        var entries = historyEntries().filter {
            !($0.source == savedSource && $0.result == cleanResult)
        }
        entries.insert(entry, at: 0)
        saveHistoryEntries(entries)
    }

    private func historyEntryMatches(_ entry: HistoryEntry, source: String, result: String) -> Bool {
        entry.result == result && (entry.source == source || entry.source.isEmpty)
    }

    private func cachedLearningCard(source: String, result: String, historyEntryID: String?) -> String? {
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResult = result.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = historyEntries()

        if let historyEntryID, let entry = entries.first(where: { $0.id == historyEntryID }) {
            let card = entry.learningCard?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !card.isEmpty {
                return card
            }
        }

        if let entry = entries.first(where: { historyEntryMatches($0, source: cleanSource, result: cleanResult) }) {
            let card = entry.learningCard?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !card.isEmpty {
                return card
            }
        }

        return nil
    }

    private func matchingHistoryEntryID(source: String, result: String) -> String? {
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResult = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return historyEntries().first {
            historyEntryMatches($0, source: cleanSource, result: cleanResult)
        }?.id
    }

    private func saveLearningCard(_ card: String, source: String, result: String, historyEntryID: String?) {
        let cleanCard = card.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResult = result.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanCard.isEmpty, !cleanResult.isEmpty else {
            return
        }

        var entries = historyEntries()
        if let historyEntryID, let index = entries.firstIndex(where: { $0.id == historyEntryID }) {
            let entry = entries[index]
            entries[index] = HistoryEntry(
                id: entry.id,
                source: entry.source,
                result: entry.result,
                createdAt: entry.createdAt,
                learningCard: cleanCard
            )
            saveHistoryEntries(entries)
            refreshHistoryList()
            return
        }

        if let index = entries.firstIndex(where: { historyEntryMatches($0, source: cleanSource, result: cleanResult) }) {
            let entry = entries[index]
            entries[index] = HistoryEntry(
                id: entry.id,
                source: entry.source,
                result: entry.result,
                createdAt: entry.createdAt,
                learningCard: cleanCard
            )
            saveHistoryEntries(entries)
            refreshHistoryList()
            return
        }

        guard configuredHistorySavingEnabled(), !privateMode else {
            return
        }

        let savedSource = configuredHistoryContentMode() == historyContentChineseAndEnglish
            ? cleanSource
            : ""
        if configuredHistoryContentMode() == historyContentChineseAndEnglish, savedSource.isEmpty {
            return
        }

        entries.insert(
            HistoryEntry(
                id: UUID().uuidString,
                source: savedSource,
                result: cleanResult,
                createdAt: Date().timeIntervalSince1970,
                learningCard: cleanCard
            ),
            at: 0
        )
        saveHistoryEntries(entries)
        refreshHistoryList()
    }

    private func formatHistoryDate(_ timeInterval: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: timeInterval)
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd HH:mm"
        return formatter.string(from: date)
    }

    private func clearDraft() {
        translationWorkItem?.cancel()
        translationTask?.cancel()
        setLoading(false, message: "")
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: draftSourceKey)
        defaults.removeObject(forKey: draftResultKey)

        isApplyingProgrammaticText = true
        sourceTextView.string = ""
        resultTextView.string = ""
        isApplyingProgrammaticText = false
        userEditedResult = false
        updateMainPanelPresentation()
    }

    private func setLoading(_ isLoading: Bool, message: String? = nil) {
        if isLoading {
            loadingIndicator.startAnimation(nil)
        } else {
            loadingIndicator.stopAnimation(nil)
        }

        if let message {
            toastLabel.stringValue = message
        }
        updateMainPanelPresentation()
    }

    private func translateNow() {
        saveDraft()
        scheduleTranslation(delay: 0.0, force: true)
    }

    private func scheduleTranslation(delay: TimeInterval = 1.2, force: Bool = false) {
        translationWorkItem?.cancel()
        translationTask?.cancel()

        let source = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            setLoading(false, message: "")
            isApplyingProgrammaticText = true
            resultTextView.string = ""
            isApplyingProgrammaticText = false
            saveDraft()
            updateMainPanelPresentation()
            return
        }

        if !force, source.count < 4 {
            setLoading(false, message: "Press Enter to translate.")
            return
        }

        if configuredAPIKey().isEmpty {
            setLoading(false, message: "Open Settings to configure API.")
            return
        }

        let sequence = translationSequence + 1
        translationSequence = sequence
        if delay == 0 {
            setLoading(true, message: "Translating...")
        } else {
            setLoading(false, message: "Waiting...")
        }

        let workItem = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                self?.setLoading(true, message: "Translating...")
            }
            self?.translate(source, sequence: sequence)
        }
        translationWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func translate(_ source: String, sequence: Int) {
        let systemPrompt = """
        Translate the user's Chinese text into English as directly and faithfully as possible. Preserve the original meaning, order, and tone. Do not add extra politeness, explanations, or rewriting unless required for basic English grammar. Return only the English translation.
        """
        requestChatCompletion(
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: source)
            ],
            temperature: 0.2
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, sequence == self.translationSequence else {
                    return
                }

                switch result {
                case .success(let text):
                    if self.userEditedResult {
                        self.setLoading(false, message: "Edited result kept.")
                        return
                    }
                    self.setLoading(false, message: "Translated.")
                    self.isApplyingProgrammaticText = true
                    self.resultTextView.string = text
                    self.isApplyingProgrammaticText = false
                    self.userEditedResult = false
                    self.saveDraft()
                    self.updateMainPanelPresentation()
                case .failure(let error):
                    self.setLoading(false, message: "API error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func requestChatCompletion(
        messages: [ChatMessage],
        temperature: Double,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let apiKey = configuredAPIKey()
        guard !apiKey.isEmpty else {
            completion(.failure(NSError(
                domain: "TranslatorPopupDemo",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Open Settings and add an API key."]
            )))
            return
        }

        guard let url = URL(string: chatCompletionsURL()) else {
            completion(.failure(NSError(
                domain: "TranslatorPopupDemo",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Invalid Base URL in Settings."]
            )))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let body = ChatRequest(
            model: configuredModel(),
            messages: messages,
            temperature: temperature,
            stream: false
        )

        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            completion(.failure(error))
            return
        }

        translationTask = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(error))
                return
            }

            guard let data else {
                completion(.failure(NSError(
                    domain: "TranslatorPopupDemo",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "No response data."]
                )))
                return
            }

            do {
                let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
                if let message = decoded.error?.message {
                    completion(.failure(NSError(
                        domain: "API",
                        code: (response as? HTTPURLResponse)?.statusCode ?? 0,
                        userInfo: [NSLocalizedDescriptionKey: message]
                    )))
                    return
                }

                let text = decoded.choices?.first?.message.content
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if text.isEmpty {
                    completion(.failure(NSError(
                        domain: "API",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Empty translation."]
                    )))
                    return
                }

                completion(.success(text))
            } catch {
                completion(.failure(error))
            }
        }
        translationTask?.resume()
    }

    private func mockTranslate(_ input: String) -> String {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }

        var output = clean
        let replacements = [
            "你好": "Hi",
            "谢谢": "Thanks",
            "麻烦": "Could you please",
            "帮我": "help me",
            "看一下": "take a look",
            "确认": "confirm",
            "今天": "today",
            "明天": "tomorrow",
            "这个问题": "this issue",
            "我觉得": "I think",
            "会议": "meeting",
            "文档": "document",
            "同事": "teammate"
        ]

        for (source, target) in replacements {
            output = output.replacingOccurrences(of: source, with: target)
        }

        if output.range(of: "\\p{Han}", options: .regularExpression) != nil {
            return """
            Draft: \(clean)

            [Mock translation] Edit this English result, then press Shift + Enter.
            """
        }

        return output
    }

    @objc private func polishResult() {
        let base = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !base.isEmpty else { return }
        guard !configuredAPIKey().isEmpty else {
            setLoading(false, message: "Open Settings to configure API.")
            return
        }
        translationWorkItem?.cancel()
        translationTask?.cancel()
        setLoading(true, message: "润色中文...")

        requestChatCompletion(
            messages: [
                ChatMessage(
                    role: "system",
                    content: "你是中文写作助手。请把用户的中文表达润色得更清晰、自然、适合职场沟通，但不要改变原意，不要添加额外信息。只返回润色后的中文。"
                ),
                ChatMessage(role: "user", content: base)
            ],
            temperature: 0.25
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }

                switch result {
                case .success(let polishedChinese):
                    self.isApplyingProgrammaticText = true
                    self.sourceTextView.string = polishedChinese
                    self.isApplyingProgrammaticText = false
                    self.saveDraft()
                    self.updateMainPanelPresentation()
                    self.translatePolishedChinese(polishedChinese)
                case .failure(let error):
                    self.setLoading(false, message: "API error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func translatePolishedChinese(_ source: String) {
        setLoading(true, message: "翻译润色结果...")
        requestChatCompletion(
            messages: [
                ChatMessage(
                    role: "system",
                    content: "Translate the user's polished Chinese text into natural, concise workplace English. Preserve meaning and tone. Return only the English translation."
                ),
                ChatMessage(role: "user", content: source)
            ],
            temperature: 0.2
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }

                switch result {
                case .success(let text):
                    self.setLoading(false, message: "润色并翻译完成.")
                    self.isApplyingProgrammaticText = true
                    self.resultTextView.string = text
                    self.isApplyingProgrammaticText = false
                    self.userEditedResult = false
                    self.saveDraft()
                    self.updateMainPanelPresentation()
                    self.panel.makeFirstResponder(self.sourceTextView)
                case .failure(let error):
                    self.setLoading(false, message: "API error: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func draftReply() {
        generateReplyDraft(playful: false)
    }

    @objc private func draftPlayfulReply() {
        generateReplyDraft(playful: true)
    }

    private func generateReplyDraft(playful: Bool) {
        let input = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !input.isEmpty else { return }
        guard !configuredAPIKey().isEmpty else {
            setLoading(false, message: "Open Settings to configure API.")
            return
        }

        translationWorkItem?.cancel()
        translationTask?.cancel()
        translationSequence += 1
        setLoading(true, message: playful ? "生成轻松回复..." : "生成回复...")

        let styleRule = playful
            ? """
            风格：适合 Slack/飞书的轻松职场英文。可以带一点非常轻的团队玩笑感，但必须克制：不阴阳怪气、不冒犯个人、不使用需要解释的中文梗、不让句子显得油腻。像“release dance / scope gravity / classic timeline physics”这类轻微办公室玩笑可以酌情使用。
            """
            : """
            风格：自然、专业、礼貌，适合直接发给同事。语气要像真实同事，不要像模板邮件。
            """

        requestChatCompletion(
            messages: [
                ChatMessage(
                    role: "system",
                    content: """
                    你是英文职场沟通助手。用户会输入一段中文或中英混合内容，里面可能包含：对方说的话、背景、自己的真实意图、想达到的效果。你的任务不是翻译，而是帮用户写出合适的英文回复。

                    \(styleRule)

                    要求：
                    - 只输出英文。
                    - 给 3 个可选回复，每个回复独立成段。
                    - 每个选项前用 "1.", "2.", "3." 标号。
                    - 不要解释，不要输出中文，不要添加标题。
                    - 如果用户只是写了一个模糊意图，也要给出可发送的回复草稿。
                    - 默认适合发给同事，除非用户明确说客户、老板或更正式场景。
                    """
                ),
                ChatMessage(role: "user", content: input)
            ],
            temperature: playful ? 0.55 : 0.35
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }

                switch result {
                case .success(let text):
                    self.setLoading(false, message: playful ? "轻松回复已生成." : "回复已生成.")
                    self.isApplyingProgrammaticText = true
                    self.resultTextView.string = text
                    self.isApplyingProgrammaticText = false
                    self.userEditedResult = false
                    self.saveDraft()
                    self.updateMainPanelPresentation()
                    self.panel.makeFirstResponder(self.resultTextView)
                case .failure(let error):
                    self.setLoading(false, message: "API error: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func explainCurrentTranslation() {
        let source = sourceTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = resultTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)

        generateLearningCard(
            source: source,
            result: result,
            historyEntryID: matchingHistoryEntryID(source: source, result: result)
        )
    }

    private func generateLearningCard(source: String, result: String, historyEntryID: String? = nil) {
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResult = result.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanResult.isEmpty else {
            setLoading(false, message: "先翻译，再讲解。")
            return
        }

        if let cachedCard = cachedLearningCard(source: cleanSource, result: cleanResult, historyEntryID: historyEntryID) {
            setLoading(false, message: "已显示缓存讲解.")
            showHistoryExplanationCard(cachedCard)
            return
        }

        showHistoryExplanationLoading("生成讲解中...")

        guard !configuredAPIKey().isEmpty else {
            setLoading(false, message: "Open Settings to configure API.")
            showHistoryExplanationError("Open Settings to configure API.")
            return
        }

        setLoading(true, message: "生成讲解...")
        requestChatCompletion(
            messages: [
                ChatMessage(
                    role: "system",
                    content: """
                    你是一个面向中文母语者的英语老师。请根据用户给出的中文原文和英文译文，生成一张简短、实用的英语学习卡片。

                    要求：
                    - 直接输出学习卡片，不要寒暄、不要开场白、不要总结性废话。
                    - 用中文讲解。
                    - 不要长篇大论。
                    - 重点解释这句话里最值得学的语法、词汇和表达。
                    - 如果中文原文为空，就只根据英文译文讲解，不要编造中文原文。
                    - 如果没有明显语法点，也要说明句型结构。
                    - 必须完整输出以下 5 个固定栏目，栏目标题必须保留：
                      1. 句型结构
                      2. 语法点
                      3. 重点词汇/表达
                      4. 常见误区
                      5. 可复用句型
                    - 每个栏目 1-3 条即可，但不能省略任何栏目。
                    """
                ),
                ChatMessage(
                    role: "user",
                    content: """
                    中文原文：
                    \(cleanSource.isEmpty ? "未保存" : cleanSource)

                    英文译文：
                    \(cleanResult)

                    请直接按固定栏目输出完整学习卡片，不要只回复一句介绍。
                    """
                )
            ],
            temperature: 0.25
        ) { [weak self] response in
            DispatchQueue.main.async {
                guard let self else { return }

                switch response {
                case .success(let card):
                    self.setLoading(false, message: "讲解已生成.")
                    self.saveLearningCard(card, source: cleanSource, result: cleanResult, historyEntryID: historyEntryID)
                    self.showHistoryExplanationCard(card)
                case .failure(let error):
                    self.setLoading(false, message: "API error: \(error.localizedDescription)")
                    self.showHistoryExplanationError("API error: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func pasteBack() {
        let text = resultTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return
        }

        closePanel()

        guard let targetApp else {
            return
        }

        previousClipboardText = NSPasteboard.general.string(forType: .string) ?? ""
        guard writeClipboardText(text) else {
            return
        }
        recordHistory(source: sourceTextView.string, result: text)
        clearDraft()

        targetApp.activate()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            _ = self.writeClipboardText(text)
            self.sendCommandV()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                if NSPasteboard.general.string(forType: .string) == text {
                    _ = self.writeClipboardText(self.previousClipboardText)
                }
            }
        }
    }

    @objc private func directInsert() {
        let text = resultTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return
        }

        closePanel()

        guard let targetApp else {
            return
        }

        targetApp.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if self.insertTextWithAccessibility(text) {
                self.recordHistory(source: self.sourceTextView.string, result: text)
                self.clearDraft()
            }
        }
    }

    private func captureFocusedTextElement() {
        targetFocusedElement = nil
        targetSelectedRange = nil

        let systemWideElement = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusedError = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )

        guard focusedError == .success, let focusedRef else {
            return
        }

        targetFocusedElement = (focusedRef as! AXUIElement)

        var rangeRef: CFTypeRef?
        let rangeError = AXUIElementCopyAttributeValue(
            targetFocusedElement!,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        )

        guard
            rangeError == .success,
            let rangeRef,
            CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else {
            return
        }

        var range = CFRange(location: 0, length: 0)
        if AXValueGetValue((rangeRef as! AXValue), .cfRange, &range) {
            targetSelectedRange = range
        }
    }

    private func insertTextWithAccessibility(_ text: String) -> Bool {
        guard let element = targetFocusedElement else {
            return false
        }

        var valueRef: CFTypeRef?
        let valueError = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef)
        guard valueError == .success, let currentValue = valueRef as? String else {
            return false
        }

        let current = currentValue as NSString
        var range = targetSelectedRange ?? CFRange(location: current.length, length: 0)

        guard range.location >= 0, range.location <= current.length else {
            return false
        }

        if range.length < 0 || range.location + range.length > current.length {
            range.length = 0
        }

        let nextValue = NSMutableString(string: currentValue)
        nextValue.replaceCharacters(in: NSRange(location: range.location, length: range.length), with: text)

        let setError = AXUIElementSetAttributeValue(
            element,
            kAXValueAttribute as CFString,
            nextValue.copy() as! CFString
        )

        guard setError == .success else {
            return false
        }

        var newRange = CFRange(location: range.location + (text as NSString).length, length: 0)
        if let rangeValue = AXValueCreate(.cfRange, &newRange) {
            AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue)
        }

        return true
    }

    private func writeClipboardText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(text, forType: .string)
        return pasteboard.string(forType: .string) == text
    }

    private func sendCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }

    private func sendDeleteKey(times: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        for index in 0..<times {
            let delay = DispatchTime.now() + .milliseconds(index * 18)
            DispatchQueue.main.asyncAfter(deadline: delay) {
                let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true)
                let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: false)
                keyDown?.post(tap: .cghidEventTap)
                keyUp?.post(tap: .cghidEventTap)
            }
        }
    }

    private func showToast(_ message: String) {
        toastLabel.stringValue = message
    }
}

private let app = NSApplication.shared
private let delegate = AppDelegate()
app.delegate = delegate
app.run()
