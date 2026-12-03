//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The cells of a table in a message, each with its own formatting.
nonisolated struct LeveragersTable: Hashable, Sendable {
    /// The first row when it is made of header cells.
    let header: [AttributedString]?
    let rows: [[AttributedString]]
}

/// The look of formatted messages (code, titles, separators and quotes), matching the message styles of our Element Web `config.json`.
///
/// Next to the HTML parser as the notification extension builds messages too.
nonisolated enum LeveragersMessageFormatting {
    /// Whether formatted messages look like on Element Web rather than like in Element X.
    static let isEnabled = true
    
    // Navy ink at the web's opacities in light appearance, Element's colours otherwise.
    static var codeBlockBackground: UIColor {
        lightOnly(0xFFFFFF, otherwise: UIColor.compound._bgCodeBlock)
    }
    
    static var codeBlockBorder: UIColor {
        lightOnly(0x0F1627, opacity: 0.1, otherwise: UIColor.compound.borderInteractiveSecondary)
    }
    
    static var codeBlockLabel: UIColor {
        lightOnly(0x0F1627, opacity: 0.5, otherwise: UIColor.compound.textSecondary)
    }
    
    static var inlineCodeBackground: UIColor {
        lightOnly(0x0F1627, opacity: 0.07, otherwise: UIColor.compound._bgCodeBlock)
    }
    
    static var horizontalRule: UIColor {
        lightOnly(0x0F1627, opacity: 0.12, otherwise: UIColor.compound.borderInteractiveSecondary)
    }
    
    static var blockquoteText: UIColor {
        lightOnly(0x4A5468, otherwise: UIColor.compound.textSecondary)
    }
    
    static var tableHeaderBackground: UIColor {
        lightOnly(0x0F1627, opacity: 0.035, otherwise: UIColor.compound.bgSubtleSecondary)
    }
    
    static var tableHeaderText: UIColor {
        lightOnly(0x0F1627, opacity: 0.62, otherwise: UIColor.compound.textSecondary)
    }
    
    static var tableRowSeparator: UIColor {
        lightOnly(0x0F1627, opacity: 0.07, otherwise: UIColor.compound.borderInteractiveSecondary)
    }
    
    static var linkUnderline: UIColor {
        lightOnly(0x0A0A0A, opacity: 0.4, otherwise: UIColor.compound.textLinkExternal)
    }
    
    static var blockquoteBar: UIColor {
        lightOnly(0x0F1627, opacity: 0.18, otherwise: UIColor.compound.textSecondary)
    }
    
    /// The size of a heading relative to the body text.
    static func headingScale(level: Int) -> CGFloat {
        switch level {
        case 1: 1.4
        case 2: 1.25
        case 3, 4: 1.08
        default: 1
        }
    }
    
    /// The name shown above a code block for the `language-…` class of its code, `nil` for a language the web doesn't name either.
    /// Whether a code block holds prose rather than code: a plain text language, or no language and text that reads
    /// like prose (an email, a message), without code's symbols or indented lines.
    static func isDraft(classNames: String, text: String) -> Bool {
        let languages = classNames.split(separator: " ").filter { $0.hasPrefix("language-") }.map { $0.dropFirst("language-".count).lowercased() }
        if let language = languages.first {
            return proseLanguages.contains(language)
        }
        
        let lines = text.split(separator: "\n")
        guard !lines.contains(where: { $0.hasPrefix("  ") || $0.hasPrefix("\t") }) else { return false }
        
        let characters = text.filter { !$0.isWhitespace }
        guard !characters.isEmpty else { return false }
        let symbols = characters.filter { codeSymbols.contains($0) }
        return Double(symbols.count) / Double(characters.count) < 0.02
    }
    
    static func languageName(forClassNames classNames: String) -> String? {
        classNames.split(separator: " ")
            .lazy
            .compactMap { $0.hasPrefix("language-") ? languageNames[String($0.dropFirst("language-".count))] : nil }
            .first
    }
    
    private static func lightOnly(_ hex: UInt32, opacity: CGFloat = 1, otherwise original: UIColor) -> UIColor {
        let light = UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                            green: CGFloat((hex >> 8) & 0xFF) / 255,
                            blue: CGFloat(hex & 0xFF) / 255,
                            alpha: opacity)
        return UIColor { $0.userInterfaceStyle == .dark ? original.resolvedColor(with: $0) : light }
    }
    
    private static let codeSymbols: Set<Character> = ["{", "}", "[", "]", "(", ")", "<", ">", "=", ";", "$", "|", "\\", "/", "_", "*", "#", "`", "~", "^", "&"]
    
    private static let proseLanguages: Set = ["text", "txt", "plain", "plaintext", "markdown", "md", "email", "mail"]
    
    private static let languageNames = ["bash": "Bash",
                                        "sh": "Shell",
                                        "shell": "Shell",
                                        "json": "JSON",
                                        "python": "Python",
                                        "javascript": "JavaScript",
                                        "js": "JavaScript",
                                        "typescript": "TypeScript",
                                        "ts": "TypeScript",
                                        "yaml": "YAML",
                                        "yml": "YAML",
                                        "sql": "SQL",
                                        "html": "HTML",
                                        "xml": "XML",
                                        "css": "CSS",
                                        "diff": "Diff"]
}
