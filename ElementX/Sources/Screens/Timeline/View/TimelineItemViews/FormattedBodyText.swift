//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct FormattedBodyText: View {
    private let attributedString: AttributedString
    private let trailingReservedSize: CGSize
    private let boostFontSize: Bool
    
    private let defaultAttributesContainer: AttributeContainer = {
        var container = AttributeContainer()
        // Equivalent to compound's bodyLG
        container.font = UIFont.preferredFont(forTextStyle: .body)
        container.foregroundColor = UIColor.compound.textPrimary
        return container
    }()
    
    private var attributedComponents: [AttributedStringBuilderComponent] {
        var adjustedAttributedString = attributedString
        
        // Required to allow the underlying TextView to use  body font when no font is specified in the AttributedString.
        adjustedAttributedString.mergeAttributes(defaultAttributesContainer, mergePolicy: .keepCurrent)
        
        let string = String(attributedString.characters)
        
        if boostFontSize, let range = adjustedAttributedString.range(of: string) {
            adjustedAttributedString[range].font = UIFont.systemFont(ofSize: 48.0)
        }
        
        return adjustedAttributedString.formattedComponents
    }
    
    init(attributedString: AttributedString,
         trailingReservedSize: CGSize = .zero,
         boostFontSize: Bool = false) {
        self.attributedString = attributedString
        self.trailingReservedSize = trailingReservedSize
        self.boostFontSize = boostFontSize
    }
    
    init(text: String, trailingReservedSize: CGSize = .zero, boostFontSize: Bool = false) {
        self.init(attributedString: AttributedString(text),
                  trailingReservedSize: trailingReservedSize,
                  boostFontSize: boostFontSize)
    }
    
    /// Details components contain a control that VoiceOver needs to reach, so their children can't be merged away.
    private var containsDetails: Bool {
        attributedString.runs[\.details].contains { $0.0 != nil }
    }
    
    var body: some View {
        layout
            .tint(.compound.textLinkExternal)
            .accessibilityElement(children: containsDetails ? .contain : .ignore)
            .accessibilityLabel(Text(attributedString))
    }
    
    /// The attributed components laid out for the bubbles timeline style.
    var layout: some View {
        // The trailing reserved area must only be applied to the last plain text
        // component so that the bubble's natural size accommodates the overlaid
        // timestamp, and TextKit decides whether to keep the timestamp on the last
        // line or push it to a new one.
        var components = attributedComponents
        // When the body ends in a block component (blockquote/codeBlock) the overlaid
        // timestamp would land on top of it, so append an empty trailing plain-text
        // component that exists solely to reserve space for the timestamp underneath.
        if trailingReservedSize != .zero, let last = components.last, last.type != .plainText {
            components.append(AttributedStringBuilderComponent(id: "",
                                                               attributedString: AttributedString(),
                                                               type: .plainText))
        }
        let lastPlainTextIndex = components.lastIndex { $0.type == .plainText }
        
        return TimelineBubbleLayout(spacing: 8) {
            // The `ForEach` needs to iterate over the id of the element to allow
            // SwiftUI animations to work properly ater any edit.
            ForEach(Array(components.enumerated()), id: \.element.id) { index, component in
                switch component.type {
                case .blockquote:
                    BlockquoteView(attributedString: component.attributedString, mode: .rendering)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .rendering))
                case .codeBlock:
                    CodeBlockView(attributedString: component.attributedString, mode: .rendering)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .rendering))
                        .contextMenu {
                            Button(L10n.actionCopy) {
                                UIPasteboard.general.string = component.attributedString.string
                            }
                        }
                case .details(let summary):
                    DetailsView(summary: summary, attributedString: component.attributedString)
                        .padding(.horizontal, 4)
                        .timelineBubbleLayoutSize(.natural)
                case .horizontalRule:
                    HorizontalRuleView()
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .rendering))
                case .table:
                    TableView(attributedString: component.attributedString, mode: .rendering)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .rendering))
                case .plainText:
                    MessageText(attributedString: component.attributedString,
                                trailingReservedSize: index == lastPlainTextIndex ? trailingReservedSize : .zero)
                        .padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                        .timelineBubbleLayoutSize(.natural)
                }
            }
            
            // Make a second iteration through the components adding naturally sized versions of the
            // block quotes and code blocks which are used for layout calculations but won't be rendered.
            ForEach(components) { component in
                switch component.type {
                case .blockquote:
                    BlockquoteView(attributedString: component.attributedString, mode: .layout)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .layout))
                        .hidden()
                case .codeBlock:
                    CodeBlockView(attributedString: component.attributedString, mode: .layout)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .layout))
                        .hidden()
                case .horizontalRule:
                    // Gives the separator its height without widening the bubble.
                    HorizontalRuleView()
                        .frame(width: 0)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .layout))
                        .hidden()
                case .table:
                    TableView(attributedString: component.attributedString, mode: .layout)
                        .timelineBubbleLayoutSize(.bubbleWidth(mode: .layout))
                        .hidden()
                case .details, .plainText:
                    EmptyView()
                }
            }
        }
    }
    
    // MARK: - Component Views
    
    /// The view used to render a blockquote component. It can be configured in one of 2 modes:
    /// - `.layout`: The view is given it's natural size to be used for layout calculations.
    /// - `.rendering`: The view has a greedy width that, in combination with the custom layout,
    /// will fill any available space, whilst remaining constrained by the bubble's calculated width.
    struct BlockquoteView: View {
        let attributedString: AttributedString
        let mode: TimelineBubbleLayout.Size.BubbleWidthMode
        
        var body: some View {
            MessageText(attributedString: attributedString.mergingAttributes(blockquoteAttributes))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: mode == .rendering ? .infinity : nil, alignment: .leading)
                .padding(.leading, 12.0)
                .overlay(alignment: .leading) {
                    // Use an overlay here so that the rectangle's infinite height doesn't take priority
                    if mode == .rendering {
                        Capsule()
                            .frame(width: 2.0)
                            .padding(.leading, 5.0)
                            .foregroundColor(LeveragersMessageFormatting.isEnabled ? Color(uiColor: LeveragersMessageFormatting.blockquoteBar) : .compound.textSecondary)
                            .padding(.vertical, 2)
                    }
                }
        }
        
        private var blockquoteAttributes: AttributeContainer {
            // The paragraph style removes the block style paragraph that the parser adds by default
            // Set directly in the constructor to avoid `Conformance to 'Sendable'` warnings
            var container = AttributeContainer([.paragraphStyle: NSParagraphStyle.default])
            // Sadly setting SwiftUI fonts do not work so we would need UIFont equivalents for compound, this one is bodyMD
            container.font = UIFont.preferredFont(forTextStyle: .subheadline)
            container.foregroundColor = LeveragersMessageFormatting.isEnabled ? LeveragersMessageFormatting.blockquoteText : UIColor.compound.textSecondary
            
            return container
        }
    }
    
    /// The view used to render a `<details>` component, collapsing its content behind its `<summary>`.
    private struct DetailsView: View {
        let summary: String
        let attributedString: AttributedString
        
        @State private var isExpanded = false
        
        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Button { isExpanded.toggle() } label: {
                    HStack(alignment: .center, spacing: 4) {
                        CompoundIcon(\.chevronRight, size: .xSmall, relativeTo: .compound.bodyLG)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Text(summary)
                    }
                    .font(.compound.bodyLGSemibold)
                    .foregroundStyle(.compound.textPrimary)
                }
                .buttonStyle(.plain)
                
                if isExpanded {
                    MessageText(attributedString: attributedString)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    
    /// The view used to render a code block component. It can be configured in one of 2 modes:
    /// - `.layout`: The view is given it's natural size to be used for layout calculations.
    /// - `.rendering`: The view has a greedy width that, in combination with the custom layout,
    /// will fill any available space, whilst remaining constrained by the bubble's calculated width.
    private struct CodeBlockView: View {
        let attributedString: AttributedString
        let mode: TimelineBubbleLayout.Size.BubbleWidthMode
        
        @State private var maxWidth: CGFloat = .zero
        
        private var language: String? {
            attributedString.runs[\.codeBlockLanguage].lazy.compactMap(\.0).first
        }
        
        var body: some View {
            if LeveragersMessageFormatting.isEnabled {
                card
            } else {
                elementBlock
            }
        }
        
        /// Leveragers: a white card with a fine border and the language above the code, as on Element Web.
        private var card: some View {
            VStack(alignment: .leading, spacing: 8) {
                if let language {
                    Text(language)
                        .font(.compound.bodyXSSemibold)
                        .foregroundStyle(Color(uiColor: LeveragersMessageFormatting.codeBlockLabel))
                }
                
                ScrollView(.horizontal) {
                    MessageText(attributedString: attributedString)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { maxWidth = $0 }
                }
                .frame(maxWidth: mode == .layout ? maxWidth : nil)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollIndicatorsFlash(onAppear: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(uiColor: LeveragersMessageFormatting.codeBlockBackground), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color(uiColor: LeveragersMessageFormatting.codeBlockBorder), lineWidth: 1)
            }
            .padding(.horizontal, 4)
        }
        
        private var elementBlock: some View {
            ScrollView(.horizontal) {
                MessageText(attributedString: attributedString)
                    .padding([.horizontal, .top], 4)
                    .padding(.bottom, 8)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { maxWidth = $0 }
            }
            .frame(maxWidth: mode == .layout ? maxWidth : nil)
            .background(.compound._bgCodeBlock)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicatorsFlash(onAppear: true)
            .padding(.horizontal, 4)
        }
    }
    
    /// Leveragers: a table on a white card as on Element Web, its columns as wide as their text up to a limit,
    /// scrolling sideways when wider than the bubble.
    private struct TableView: View {
        let attributedString: AttributedString
        let mode: TimelineBubbleLayout.Size.BubbleWidthMode
        
        @State private var maxWidth: CGFloat = .zero
        
        private static let cellPadding = EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        private static let maxTextWidth: CGFloat = 240
        
        private var table: LeveragersTable? {
            attributedString.runs[\.table].lazy.compactMap(\.0).first
        }
        
        var body: some View {
            if let table {
                let columnWidths = columnWidths(of: table)
                
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let header = table.header {
                            row(header, columnWidths: columnWidths, isHeader: true)
                                .background(Color(uiColor: LeveragersMessageFormatting.tableHeaderBackground))
                            if !table.rows.isEmpty {
                                separator
                            }
                        }
                        
                        ForEach(table.rows.indices, id: \.self) { index in
                            row(table.rows[index], columnWidths: columnWidths, isHeader: false)
                            if index < table.rows.count - 1 {
                                separator
                            }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { maxWidth = $0 }
                }
                .frame(maxWidth: mode == .layout ? maxWidth : nil)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollIndicatorsFlash(onAppear: true)
                .background(Color(uiColor: LeveragersMessageFormatting.codeBlockBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color(uiColor: LeveragersMessageFormatting.codeBlockBorder), lineWidth: 1)
                }
                .padding(.horizontal, 4)
            }
        }
        
        private var separator: some View {
            Rectangle()
                .fill(Color(uiColor: LeveragersMessageFormatting.tableRowSeparator))
                .frame(height: 1)
        }
        
        private func row(_ cells: [AttributedString], columnWidths: [CGFloat], isHeader: Bool) -> some View {
            HStack(alignment: .top, spacing: 0) {
                ForEach(columnWidths.indices, id: \.self) { column in
                    Text(column < cells.count ? displayed(cells[column]) : AttributedString())
                        .font(isHeader ? .compound.bodySMSemibold : .compound.bodyMD)
                        .foregroundStyle(isHeader ? Color(uiColor: LeveragersMessageFormatting.tableHeaderText) : .compound.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: columnWidths[column], alignment: .leading)
                        .padding(Self.cellPadding)
                }
            }
        }
        
        /// The cell's formatting in SwiftUI's terms: bold, inline code and underlined links.
        private func displayed(_ cell: AttributedString) -> AttributedString {
            var cell = cell
            for run in cell.runs {
                if run.elementX.inlineCode == true {
                    cell[run.range].font = .system(.subheadline, design: .monospaced)
                    cell[run.range].backgroundColor = Color(uiColor: LeveragersMessageFormatting.inlineCodeBackground)
                }
                if run.link != nil {
                    cell[run.range].underlineStyle = .init(pattern: .solid, color: Color(uiColor: LeveragersMessageFormatting.linkUnderline))
                }
            }
            return cell.replacingFontWithPresentationIntent()
        }
        
        /// Each column as wide as its widest text, capped so long cells wrap; columns after the first are at least
        /// 6 characters wide as on the web.
        private func columnWidths(of table: LeveragersTable) -> [CGFloat] {
            let allRows = [table.header].compactMap(\.self) + table.rows
            let columnCount = allRows.map(\.count).max() ?? 0
            let bodyFont = UIFont.preferredFont(forTextStyle: .subheadline)
            let headerFont = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .semibold)
            
            return (0..<columnCount).map { column in
                let widths = allRows.enumerated().map { index, cells in
                    guard column < cells.count else { return CGFloat.zero }
                    let font = index == 0 && table.header != nil ? headerFont : bodyFont
                    return textWidth(cells[column].string, font: font)
                }
                let minimum = column == 0 ? 0 : 6 * bodyFont.pointSize * 0.6
                return min(Self.maxTextWidth, max(minimum, widths.max() ?? 0))
            }
        }
        
        private func textWidth(_ text: String, font: UIFont) -> CGFloat {
            let size = (text as NSString).boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                                                       options: .usesLineFragmentOrigin,
                                                       attributes: [.font: font],
                                                       context: nil).size
            // A little room for bold or code in the cell, measured here as plain text.
            return ceil(size.width * 1.06) + 2
        }
    }
    
    /// Leveragers: a fine separator line, spaced like on Element Web.
    private struct HorizontalRuleView: View {
        var body: some View {
            Rectangle()
                .fill(Color(uiColor: LeveragersMessageFormatting.horizontalRule))
                .frame(height: 1)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
        }
    }
}

// MARK: - Previews

struct FormattedBodyText_Previews: PreviewProvider, TestablePreview {
    static let attributedStringBuilder = AttributedStringBuilder(cacheKey: "FormattedBodyText", mentionBuilder: MentionBuilder())
    static var previews: some View {
        htmlFixtures
        
        basicText
            .previewLayout(.sizeThatFits)
            .previewDisplayName("basicText")
        
        singleColumnComponents
            .previewLayout(.sizeThatFits)
            .previewDisplayName("singleColumnComponents")
    }
    
    static var basicText: some View {
        VStack(alignment: .leading, spacing: 4.0) {
            FormattedBodyText(attributedString: AttributedString("Some plain text wrapped in an AttributedString."))
                .bubbleBackground()
            
            FormattedBodyText(text: "Some plain text that's not an attributed component.")
                .bubbleBackground()
            
            FormattedBodyText(text: "❤️", boostFontSize: true)
                .bubbleBackground()
        }
        .padding()
    }
    
    /// A preview to help ensure that none of the component types we support result
    /// in a bubble's width becoming wider than the natural width of its contents.
    @ViewBuilder
    static var singleColumnComponents: some View {
        let html = """
        <blockquote>A</blockquote>
        <pre><code>B</code></pre>
        <p>C</p>
        <details><summary>D</summary><p>E</p></details>
        """
        
        if let attributedString = attributedStringBuilder.fromHTML(html) {
            FormattedBodyText(attributedString: attributedString)
                .bubbleBackground()
                .padding(4.0)
        }
    }
    
    @ViewBuilder
    static var htmlFixtures: some View {
        let htmlFixtures = HTMLFixtures.allCases
        
        ForEach(htmlFixtures, id: \.rawValue) { htmlFixture in
            HStack(alignment: .top, spacing: 0) {
                let htmlString = htmlFixture.rawValue
                Text(htmlString)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .padding(4.0)
                
                Divider()
                    .background(.black)
                
                if let attributedString = attributedStringBuilder.fromHTML(htmlString) {
                    FormattedBodyText(attributedString: attributedString)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .bubbleBackground()
                        .padding(4.0)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .border(.black)
            .padding()
            .previewLayout(.sizeThatFits)
            .previewDisplayName("\(htmlFixture)")
        }
    }
}
