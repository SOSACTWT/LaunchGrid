import AppKit

@MainActor
enum RestoreDialog {
    static func confirm(_ plan: Restoration) -> Bool {
        let alert = NSAlert()
        alert.messageText = "恢复旧版启动台布局？"
        alert.informativeText = plan.summary + "\n\n确认后会先备份当前布局，只更改 LaunchGrid。可在菜单栏恢复上次备份。"
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = CGRect(x: 0, y: 0, width: 442, height: 260)
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.textContainerInset = CGSize(width: 10, height: 8)
            text.setAccessibilityLabel("恢复预览")
            text.textStorage?.setAttributedString(contents(plan))
            text.scrollToBeginningOfDocument(nil)
        }
        alert.accessoryView = scroll
        alert.addButton(withTitle: "恢复布局")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.layout()
        alert.window.center()
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func contents(_ plan: Restoration) -> NSAttributedString {
        let result = NSMutableAttributedString()
        func line(_ string: String, heading: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            style.paragraphSpacing = heading ? 3 : 10
            result.append(NSAttributedString(string: string + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: heading ? .semibold : .regular),
                .foregroundColor: heading ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: style
            ]))
        }
        let layout = plan.preview.layout
        for (n, page) in layout.pages.enumerated() {
            line("第 \(n + 1) 页", heading: true)
            line(page.compactMap { layout.folders[$0]?.name ?? plan.names[$0] }.joined(separator: "  ·  "))
        }
        if !plan.preview.skipped.isEmpty {
            line("未匹配的旧记录", heading: true)
            line(plan.preview.skipped.joined(separator: "、"))
        }
        for id in layout.pages.joined() {
            guard let folder = layout.folders[id] else { continue }
            let pages = folder.pages
            line("\(folder.name)    \(pages.count) 页 · \(folder.appIDs.count) 个应用", heading: true)
            for (n, page) in pages.enumerated() {
                let label = pages.count > 1 ? "第 \(n + 1) 页（\(page.count) 个）  " : ""
                line(label + page.compactMap { plan.names[$0] }.joined(separator: "、"))
            }
        }
        return result
    }
}
