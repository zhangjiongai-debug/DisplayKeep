import AppKit

/// "余额查询设置" window: one section per provider with the credentials its API needs.
final class BalanceSettingsWindowController: NSWindowController {
    private struct Row {
        let provider: BalanceProvider
        let field: CredentialField
        let textField: NSTextField
    }

    private var rows: [Row] = []
    private var qwenSitePopup: NSPopUpButton!
    private var glmCheckbox: NSButton!

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "模型余额设置"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Layout

    private func buildContent() {
        guard let window else { return }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let intro = label(
            "填入各家的密钥后，点开菜单栏的「模型余额」就能看到余额。密钥只保存在本机钥匙串里，只会发给对应厂商的官方接口。",
            size: 11, secondary: true
        )
        stack.addArrangedSubview(intro)

        for provider in BalanceProvider.allCases {
            stack.addArrangedSubview(section(for: provider))
        }

        let flipped = FlippedView()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: flipped.topAnchor),
            stack.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = flipped
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let save = NSButton(title: "保存并刷新", target: self, action: #selector(saveAndRefresh(_:)))
        save.keyEquivalent = "\r"
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancel, save])
        buttons.spacing = 10
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(scroll)
        content.addSubview(buttons)
        window.contentView = content

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            flipped.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
    }

    private func section(for provider: BalanceProvider) -> NSView {
        let box = NSStackView()
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 6

        let title = label(provider.displayName, size: 13, bold: true)
        let clear = NSButton(title: "清除", target: self, action: #selector(clearProvider(_:)))
        clear.controlSize = .small
        clear.bezelStyle = .rounded
        clear.identifier = NSUserInterfaceItemIdentifier(provider.rawValue)
        let header = NSStackView(views: [title, clear])
        header.spacing = 10
        box.addArrangedSubview(header)

        let hint = label(provider.hint, size: 11, secondary: true)
        box.addArrangedSubview(hint)

        for field in provider.fields {
            let name = label(field.label, size: 12)
            name.alignment = .right
            name.widthAnchor.constraint(equalToConstant: 120).isActive = true
            let input: NSTextField = field.secret ? NSSecureTextField() : NSTextField()
            input.widthAnchor.constraint(equalToConstant: 340).isActive = true
            input.lineBreakMode = .byTruncatingTail
            rows.append(Row(provider: provider, field: field, textField: input))
            let line = NSStackView(views: [name, input])
            line.spacing = 8
            box.addArrangedSubview(line)
        }

        if provider == .qwen {
            let name = label("站点", size: 12)
            name.alignment = .right
            name.widthAnchor.constraint(equalToConstant: 120).isActive = true
            qwenSitePopup = NSPopUpButton(frame: .zero, pullsDown: false)
            qwenSitePopup.addItems(withTitles: ["阿里云国内站", "阿里云国际站"])
            let line = NSStackView(views: [name, qwenSitePopup])
            line.spacing = 8
            box.addArrangedSubview(line)
        }
        if provider == .glm {
            glmCheckbox = NSButton(checkboxWithTitle: "使用非官方接口查询余额（实验性）", target: nil, action: nil)
            box.addArrangedSubview(glmCheckbox)
        }

        let separator = NSBox()
        separator.boxType = .separator
        separator.widthAnchor.constraint(equalToConstant: 484).isActive = true
        box.addArrangedSubview(separator)
        return box
    }

    private func label(_ text: String, size: CGFloat, bold: Bool = false, secondary: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
        l.textColor = secondary ? .secondaryLabelColor : .labelColor
        l.preferredMaxLayoutWidth = 484
        l.isSelectable = false
        return l
    }

    // MARK: State

    /// Fills the form from the stored configuration. Secrets are never shown back.
    private func reload() {
        for row in rows {
            row.textField.stringValue = ""
            if row.field.secret {
                row.textField.placeholderString = CredentialStore.hasValue(row.provider, row.field)
                    ? "已保存（留空则保持不变）" : "未设置"
            } else {
                row.textField.placeholderString = "未设置"
                row.textField.stringValue = CredentialStore.value(row.provider, row.field) ?? ""
            }
        }
        let options = BalanceOptions.current
        qwenSitePopup.selectItem(at: options.qwenInternational ? 1 : 0)
        glmCheckbox.state = options.glmUnofficialEnabled ? .on : .off
    }

    @objc private func saveAndRefresh(_ sender: Any?) {
        var failed = false
        for row in rows {
            let text = row.textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if row.field.secret {
                // Blank means "keep what is stored"; use 清除 to delete.
                if !text.isEmpty, !CredentialStore.set(text, row.provider, row.field) { failed = true }
            } else {
                CredentialStore.set(text, row.provider, row.field)
            }
        }
        BalanceOptions.save(BalanceOptions(
            qwenInternational: qwenSitePopup.indexOfSelectedItem == 1,
            glmUnofficialEnabled: glmCheckbox.state == .on
        ))
        if failed {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "无法写入钥匙串"
            alert.informativeText = "部分密钥没有保存成功，请检查钥匙串访问权限后重试。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }
        window?.orderOut(nil)
        BalanceService.shared.refresh(force: true)
    }

    @objc private func cancel(_ sender: Any?) {
        window?.orderOut(nil)
    }

    @objc private func clearProvider(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let provider = BalanceProvider(rawValue: raw) else { return }
        CredentialStore.clear(provider)
        reload()
        BalanceService.shared.refresh(force: true)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
