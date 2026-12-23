import AppKit
import Foundation
import Testing

@testable import MDViewerKit

private let repository = URL(filePath: #filePath)
    .deletingLastPathComponent()  // Themes
    .deletingLastPathComponent()  // MDViewerKitTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // MDViewerKit
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()

private let examples = repository.appending(path: "docs/design/examples")

private func json(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

/// Walks a tokens object and the typed value made from it, so a token nobody reads fails.
private func expectTokens(_ token: Any, _ value: Any, _ path: String) {
    // Prose that describes behaviour rather than giving a value.
    let prose: Set = ["gapRule", "rawLineHeightRule"]
    if let object = token as? [String: Any] {
        var fields: [String: Any] = [:]
        for child in Mirror(reflecting: value).children {
            guard let label = child.label else { continue }
            fields[label.hasPrefix("_") ? String(label.dropFirst()) : label] = child.value
        }
        for (key, sub) in object where !prose.contains(key) {
            guard let field = fields[key] else {
                Issue.record("\(path).\(key) has no typed value")
                continue
            }
            expectTokens(sub, field, "\(path).\(key)")
        }
    } else if let duration = value as? Milliseconds {
        #expect((token as? Double).map { $0 / 1000 } == duration.wrappedValue, "\(path)")
    } else if let number = value as? CGFloat {
        #expect(token as? Double == Double(number), "\(path)")
    } else if let number = value as? Int {
        #expect(token as? Int == number, "\(path)")
    } else if let flag = value as? Bool {
        #expect(token as? Bool == flag, "\(path)")
    } else if let array = token as? [Any] {
        #expect(Mirror(reflecting: value).children.count == array.count, "\(path)")
    } else if let string = token as? String {
        #expect("\(value)".contains(string) || value is NSColor, "\(path)")
    }
}

struct TokenTests {
    @Test func everyTokenResolvesForEveryThemeAndAppearance() throws {
        let raw = try json(DesignTokens.resource("tokens", "json"))
        let themes = try #require(raw["themes"] as? [[String: Any]])
        #expect(Theme.builtIn.map(\.id) == ["board", "galley", "pad", "plate"])
        #expect(Theme.standard.id == "board")
        let fonts = try #require(raw["fonts"] as? [String: [String: Any]])

        for (theme, tokens) in zip(Theme.builtIn, themes) {
            let appearances = try #require(tokens["appearances"] as? [String: [String: Any]])
            let typography = try #require(tokens["typography"] as? [String: [String: Any]])
            #expect(typography.count == TextRole.allCases.count)
            for appearance in Appearance.allCases {
                for increased in [false, true] {
                    let resolved = theme.resolved(appearance: appearance, increasedContrast: increased)
                    let set = try #require(appearances[appearance.rawValue])
                    var colors = try #require(set["colors"] as? [String: String])
                    #expect(colors.count == ColorRole.allCases.count)
                    if increased {
                        colors.merge(try #require(set["increaseContrast"] as? [String: String])) { $1 }
                    }
                    for (name, hex) in colors {
                        let role = try #require(ColorRole(name: name), "\(name)")
                        #expect(resolved.colors.rgb(role).hex == hex, "\(theme.id) \(appearance) \(name)")
                        #expect(resolved[role] == RGB(hex: hex)?.nsColor)
                    }
                }

                let resolved = theme.resolved(appearance: appearance)
                #expect(Double(resolved.columnWidth) == tokens["columnWidth"] as? Double)
                for role in TextRole.allCases {
                    let token = try #require(typography["\(role)"], "\(role)")
                    let style = resolved[role]
                    let label: Comment = "\(theme.id) \(role)"
                    #expect(Double(style.size) == token["size"] as? Double, label)
                    #expect(style.weight == token["weight"] as? Int, label)
                    #expect(Double(style.lineHeight) == token["lineHeight"] as? Double, label)
                    #expect(Double(style.letterSpacing) == token["letterSpacing"] as? Double, label)
                    #expect(Double(style.spaceBefore) == token["spaceBefore"] as? Double, label)
                    #expect(Double(style.spaceAfter) == token["spaceAfter"] as? Double, label)
                    #expect(style.isItalic == token["italic"] as? Bool, label)
                    if let color = token["color"] as? String { #expect("\(style.colorRole)" == color, label) }
                    #expect(style.font.pointSize == style.size, label)

                    // A named font that fell back to the system font would be a different face.
                    let fontName = try #require(token["font"] as? String)
                    let spec = try #require(fonts[fontName])
                    if spec["kind"] as? String == "named" {
                        let bold = style.weight >= 600
                        let key = style.isItalic ? (bold ? "boldItalic" : "italic") : (bold ? "bold" : "regular")
                        #expect(style.font.fontName == spec[key] as? String, label)
                    }
                    if spec["design"] as? String == "monospaced" {
                        #expect(style.font.isFixedPitch, label)
                    }
                    #expect(style.italicFont.fontDescriptor.symbolicTraits.contains(.italic) || spec["family"] as? String == "STIX Two Math", label)
                    #expect(style.markFont.pointSize == style.size)
                }
            }
        }
    }

    @Test func everySharedTokenHasATypedValue() throws {
        let raw = try json(DesignTokens.resource("tokens", "json"))
        let tokens = DesignTokens.shared
        let resolved = Theme.standard.resolved(appearance: .light)
        expectTokens(try #require(raw["blocks"]), resolved.blocks, "blocks")
        expectTokens(try #require(raw["page"]), resolved.page, "page")
        expectTokens(try #require(raw["focusMode"]), resolved.focusMode, "focusMode")
        expectTokens(try #require(raw["typewriterMode"]), resolved.typewriterMode, "typewriterMode")
        expectTokens(try #require(raw["quickLook"]), resolved.quickLook, "quickLook")
        expectTokens(try #require(raw["html"]), resolved.html, "html")
        #expect(tokens.textSize.steps == [13, 14, 15, 16, 17, 18, 20, 22, 24, 28])

        var window = try #require(raw["window"] as? [String: Any])
        var colors = try #require(window["colors"] as? [String: Any])
        colors["note"] = nil
        window["colors"] = colors
        expectTokens(window, resolved.window, "window")

        #expect(resolved.pdf.overrides.count == 6)
        #expect(resolved.pdf.overrides[.page] == .value(.white))
        #expect(resolved.pdf.overrides[.link] == .role(.text))
        #expect(resolved.pdf.columnWidth == 377)

        let motion = resolved.motion
        #expect(motion.sidebar.duration == 0.22)
        #expect(motion.sidebar.exit == 0.18)
        #expect(motion.sidebar.curve == motion.out)
        #expect(motion.bar.reduced == 0.1)
        #expect(motion.popover.duration == nil)
        #expect(motion.findStep.curve == motion.inOut)
        #expect(motion.findStep.maxDistanceViewports == 1)
        #expect(motion.copyConfirm.hold == 1.2)
        #expect(motion.reloadNotice.hold == 4)
    }
}

struct ContrastTests {
    @Test(arguments: Theme.builtIn, [false, true])
    func floorsHold(theme: Theme, increasedContrast: Bool) {
        for appearance in Appearance.allCases {
            let palette = theme.palette(appearance, increasedContrast: increasedContrast)
            for pair in DesignTokens.shared.customTheme.derivation.floors {
                // Increase Contrast takes text to 7:1.
                // contrast.md prints two decimals; "7.00" covers 6.995.
                let floor = increasedContrast && pair.ratio >= 4.5 ? 6.995 : pair.ratio
                let ratio = palette.rgb(pair.foreground).contrast(with: palette.rgb(pair.background))
                #expect(ratio >= floor, "\(theme.id) \(appearance) \(pair.foreground)/\(pair.background) \(ratio)")
            }
        }
    }
}

struct TextSizeTests {
    private struct Expected {
        let step: Int
        let body, bodyLine, bodyAfter, heading1, heading1Line, heading1Before, heading1Tracking: CGFloat
        let column, gutter, indent, hitArea, copyButton: CGFloat
    }

    @Test func scalesAtSmallestDefaultAndLargest() {
        let cases = [
            Expected(
                step: 13, body: 13, bodyLine: 21, bodyAfter: 12, heading1: 24.5, heading1Line: 31,
                heading1Before: 37, heading1Tracking: -0.3 * 13 / 17, column: 443.5, gutter: 55, indent: 21,
                hitArea: 28, copyButton: 24),
            Expected(
                step: 17, body: 17, bodyLine: 27, bodyAfter: 16, heading1: 32, heading1Line: 40,
                heading1Before: 48, heading1Tracking: -0.3, column: 580, gutter: 72, indent: 28,
                hitArea: 28, copyButton: 24),
            Expected(
                step: 28, body: 28, bodyLine: 44, bodyAfter: 26, heading1: 52.5, heading1Line: 66,
                heading1Before: 79, heading1Tracking: -0.3 * 28 / 17, column: 955.5, gutter: 119, indent: 46,
                hitArea: 46, copyButton: 39.5),
        ]
        for expected in cases {
            let theme = Theme.standard.resolved(appearance: .light, textSize: expected.step)
            let label: Comment = "\(expected.step)"
            #expect(theme.textSize == expected.step, label)
            #expect(theme[.body].size == expected.body, label)
            #expect(theme[.body].font.pointSize == expected.body, label)
            #expect(theme[.body].lineHeight == expected.bodyLine, label)
            #expect(theme[.body].spaceAfter == expected.bodyAfter, label)
            #expect(theme[.heading1].size == expected.heading1, label)
            #expect(theme[.heading1].lineHeight == expected.heading1Line, label)
            #expect(theme[.heading1].spaceBefore == expected.heading1Before, label)
            #expect(abs(theme[.heading1].letterSpacing - expected.heading1Tracking) < 0.0001, label)
            #expect(theme.columnWidth == expected.column, label)
            #expect(theme.page.gutterMin == expected.gutter, label)
            #expect(theme.page.paddingTop == 60, label)
            #expect(theme.blocks.list.textIndent == expected.indent, label)
            #expect(theme.blocks.checkbox.hitArea == expected.hitArea, label)
            #expect(theme.blocks.codeBlock.copyButtonSize == expected.copyButton, label)
            #expect(theme.blocks.codeBlock.wrapIndentColumns == 2, label)
            #expect(theme.window.bar.height == 44, label)
        }
    }

    @Test func unlistedSizeSnapsToTheNearestStep() {
        #expect(Theme.standard.resolved(appearance: .dark, textSize: 19).textSize == 18)
        #expect(Theme.standard.resolved(appearance: .dark, textSize: 99).textSize == 28)
    }
}

struct CustomThemeTests {
    @Test func harbourResolvesExactly() throws {
        let theme = try Theme(contentsOf: examples.appending(path: "harbour.mdtheme"))
        #expect(theme.name == "Harbour")
        #expect(theme.warnings == [])
        let expected = try json(Data(contentsOf: examples.appending(path: "harbour.resolved.json")))
        for appearance in Appearance.allCases {
            let colors = try #require(expected[appearance.rawValue] as? [String: String])
            #expect(colors.count == ColorRole.allCases.count)
            for (name, hex) in colors {
                let role = try #require(ColorRole(name: name))
                #expect(theme.palette(appearance).rgb(role).hex == hex, "\(appearance) \(name)")
            }
        }
        let resolved = theme.resolved(appearance: .light)
        #expect(resolved.columnWidth == 580)
        #expect(resolved[.body].font.familyName == "Avenir Next")
        #expect(resolved[.body].size == 17)
        #expect(resolved[.body].lineHeight == 28)
        #expect(resolved[.heading1].size == 32)
        #expect(resolved[.heading1].lineHeight == 40)
        #expect(resolved[.heading1].font.fontName == "AvenirNext-Bold")
        #expect(resolved[.strong].font.fontName == "AvenirNext-DemiBold")
        #expect(resolved[.codeBlock].font.familyName == "Menlo")
        #expect(resolved[.codeLabel].font.familyName != "Avenir Next")
    }

    @Test func bundledSampleIsTheDocumentedExample() throws {
        #expect(
            try DesignTokens.resource("Harbour", "mdtheme")
                == Data(contentsOf: examples.appending(path: "harbour.mdtheme")))
    }

    @Test(arguments: [
        // Poor contrast everywhere, no dark section.
        ##"{name:"Faint", light:{page:"#FFFFFF", text:"#DDDDDD", accent:"#EEEEEE"}}"##,
        // A "dark" page that is light, against Board's dark colours, and hostile overrides.
        ##"{name:"Odd", light:{page:"#777777", text:"#777777", accent:"#777777", codeBackground:"#000000", findCurrentText:"#777777"}, dark:{page:"#FFFFFF", text:"#FAFAFA", accent:"#FFFFFF", diffAdded:"#FFFFFF"}}"##,
    ])
    func everyThemeIsReadable(source: String) throws {
        let theme = try Theme(data: Data(source.utf8), fileName: "t.mdtheme")
        for appearance in Appearance.allCases {
            let palette = theme.palette(appearance)
            for pair in DesignTokens.shared.customTheme.derivation.floors {
                let ratio = palette.rgb(pair.foreground).contrast(with: palette.rgb(pair.background))
                #expect(ratio >= pair.ratio, "\(appearance) \(pair.foreground)/\(pair.background) \(ratio)")
            }
        }
    }

    @Test func increaseContrastTakesCustomTextToSevenToOne() throws {
        let theme = try Theme(contentsOf: examples.appending(path: "harbour.mdtheme"))
        for appearance in Appearance.allCases {
            let palette = theme.palette(appearance, increasedContrast: true)
            for pair in DesignTokens.shared.customTheme.derivation.floors {
                let floor = pair.ratio >= 4.5 ? 7 : pair.ratio
                let ratio = palette.rgb(pair.foreground).contrast(with: palette.rgb(pair.background))
                #expect(ratio >= floor, "\(appearance) \(pair.foreground)/\(pair.background) \(ratio)")
            }
        }
    }

    @Test(arguments: [
        (##"{name:"A", light:{page:"#FFFFFF", accent:"#000000"}}"##, "light.text is missing"),
        (##"{name:"A", light:{page:"#FFFFFF", text:"#000000"}}"##, "light.accent is missing"),
        (##"{light:{page:"#FFFFFF", text:"#000000", accent:"#000000"}}"##, "name is missing"),
        (##"{name:"A"}"##, "light is missing"),
        (##"{name:"A", light:{page:"#12", text:"#000000", accent:"#000000"}}"##, "“#12” is not a colour"),
        (##"{name:"A", light:{page:5, text:"#000000", accent:"#000000"}}"##, "“5” is not a colour"),
        (##"{name:"A", columnWidth:"wide", light:{page:"#FFFFFF", text:"#000000", accent:"#000000"}}"##, "columnWidth is not a number"),
        ("// theme\n{\n  name: \"A\",\n  light: ,\n}", "line 4 can’t be read"),
        ("[1, 2]", "the file is not a theme"),
        ("", "the file is empty"),
    ])
    func brokenFileSaysWhatIsWrong(source: String, reason: String) {
        let error = #expect(throws: ThemeError.self) {
            try Theme(data: Data(source.utf8), fileName: "Broken.mdtheme")
        }
        #expect(error?.reason == reason)
        #expect(error?.localizedDescription == "Broken.mdtheme: \(reason)")
    }

    @Test func binaryFileIsRejected() {
        #expect(throws: ThemeError.self) {
            try Theme(data: Data((0...255).map { UInt8($0) }), fileName: "Noise.mdtheme")
        }
    }

    @Test func unknownFontWarnsAndUsesTheSystemFont() throws {
        let source = ##"{name:"A", font:"No Such Face", columnWidth: 2000, light:{page:"#FFFFFF", text:"#000000", accent:"#0000AA"}}"##
        let theme = try Theme(data: Data(source.utf8), fileName: "a.mdtheme")
        #expect(theme.warnings == ["columnWidth must be 420 to 860", "font “No Such Face” is not installed"])
        #expect(theme.columnWidth == 860)
        let resolved = theme.resolved(appearance: .light)
        #expect(resolved[.body].font == Theme.standard.resolved(appearance: .light)[.body].font)
        #expect(resolved[.body].lineHeight == 27)
    }
}

/// Serialised: each test waits on the main queue for file events.
@MainActor @Suite(.serialized)
final class ThemeStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "themes-\(UUID().uuidString)")
    private let suite = "ThemeStoreTests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func theme(_ name: String, page: String = "#FFFFFF") -> Data {
        Data(##"{name:"\##(name)", light:{page:"\##(page)", text:"#000000", accent:"#0000AA"}}"##.utf8)
    }

    private func wait(for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition())
    }

    @Test func savesInTheWatchedFolderArePickedUp() async throws {
        let store = ThemeStore(defaults: defaults, themesFolder: folder)
        #expect(store.entries.map(\.id) == ["board", "galley", "pad", "plate"])
        var changes = 0
        let observer = NotificationCenter.default.addObserver(
            forName: ThemeStore.didChangeNotification, object: store, queue: nil
        ) { _ in MainActor.assumeIsolated { changes += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }

        // A new file.
        let file = folder.appending(path: "Sea.mdtheme")
        try theme("Sea").write(to: file, options: .atomic)
        try await wait { store.entries.count == 5 }
        #expect(changes > 0)
        store.selectTheme("Sea.mdtheme")
        #expect(store.current.name == "Sea")

        // Written in place, as some editors do.
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: theme("Sea", page: "#EEEEFF"))
        try handle.close()
        try await wait { store.current.palette(.light).rgb(.page).hex == "#EEEEFF" }

        // Broken: listed as disabled with the reason, and the last good version stays.
        try Data(##"{name:"Sea", light:{page:"#12"}}"##.utf8).write(to: file, options: .atomic)
        try await wait { store.entries.last?.isEnabled == false }
        #expect(store.entries.last?.menuTitle == "Sea (“#12” is not a colour)")
        #expect(store.current.palette(.light).rgb(.page).hex == "#EEEEFF")
        #expect(store.resolved(system: .light, increasedContrast: false).name == "Sea")

        // Gone: back to the default, keeping the choice for if it returns.
        try FileManager.default.removeItem(at: file)
        try await wait { store.current.id == "board" }
        #expect(store.selectedThemeID == "Sea.mdtheme")
    }

    @Test func brokenFileNeverReplacesTheCurrentTheme() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: folder.appending(path: "Bad.mdtheme"))
        let store = ThemeStore(defaults: defaults, themesFolder: folder)
        store.selectTheme("galley")
        store.selectTheme("Bad.mdtheme")
        #expect(store.current.id == "galley")
        #expect(store.selectedThemeID == "galley")
        #expect(store.entries.last?.name == "Bad")
        #expect(store.entries.last?.isEnabled == false)
    }

    @Test func choicesPersist() {
        let store = ThemeStore(defaults: defaults)
        #expect(store.current.id == "board")
        #expect(store.textSize == 17)
        #expect(store.appearanceChoice == .system)
        store.selectTheme("pad")
        store.textSize = 23
        store.appearanceChoice = .dark

        let reopened = ThemeStore(defaults: defaults)
        #expect(reopened.current.id == "pad")
        #expect(reopened.textSize == 22)
        let resolved = reopened.resolved(system: .light, increasedContrast: false)
        #expect(resolved.appearance == .dark)
        #expect(resolved.textSize == 22)
        #expect(reopened.resolved(system: .light, increasedContrast: false) === resolved)
        reopened.textSize = 13
        #expect(reopened.resolved(system: .light, increasedContrast: false).textSize == 13)
    }

    @Test func followsTheViewsAppearanceUnlessTheUserChose() throws {
        let store = ThemeStore(defaults: defaults)
        let dark = try #require(NSAppearance(named: .darkAqua))
        #expect(store.resolved(for: dark).appearance == .dark)
        store.appearanceChoice = .light
        #expect(store.resolved(for: dark).appearance == .light)
    }

    @Test func sampleIsAddedOnlyToAnEmptyFolder() throws {
        let store = ThemeStore(defaults: defaults, themesFolder: folder)
        try Data().write(to: folder.appending(path: ".DS_Store"))
        let added = try store.addSampleThemeIfEmpty()
        #expect(added?.lastPathComponent == "Harbour.mdtheme")
        #expect(store.entries.last?.name == "Harbour")
        #expect(store.entries.last?.isEnabled == true)
        #expect(try store.addSampleThemeIfEmpty() == nil)
    }
}
