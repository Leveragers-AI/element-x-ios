//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

/// Leveragers: lays a table out within the width it's given, never wider.
///
/// Columns are as wide as their text up to a limit. When they don't fit, the narrow ones keep their width and the wide
/// ones share the rest, down to about 6 characters each; below that each row becomes a card of "column: value" lines.
///
/// The subviews, in order: the header's background, one separator per row, the header's cells (if any), the rows'
/// cells row by row, then (with a header) the column names of the cards, row by row. The subviews a mode doesn't use
/// are given no size, so they must accept it (see `hideableCell()`).
nonisolated struct LeveragersTableLayout: Layout {
    let rowCount: Int
    let columnCount: Int
    let hasHeader: Bool
    
    private static let horizontalPadding: CGFloat = 12
    private static let verticalPadding: CGFloat = 10
    private static let maxTextWidth: CGFloat = 240
    private static let separatorHeight: CGFloat = 1
    private static let cardLabelSpacing: CGFloat = 12
    private static let cardLineSpacing: CGFloat = 6
    
    // About 6 characters of the body font, the narrowest column before switching to cards, as on the web.
    private static var minTextWidth: CGFloat {
        UIFont.preferredFont(forTextStyle: .subheadline).pointSize * 3.6
    }
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        plan(width: proposal.width, subviews: subviews).size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let plan = plan(width: bounds.width, subviews: subviews)
        
        for index in subviews.indices {
            if let frame = plan.frames[index] {
                subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                      anchor: .topLeading,
                                      proposal: ProposedViewSize(frame.size))
            } else {
                subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
        }
    }
    
    // MARK: - Plan
    
    private struct Plan {
        var size: CGSize = .zero
        var frames = [Int: CGRect]()
    }
    
    private func plan(width: CGFloat?, subviews: Subviews) -> Plan {
        guard columnCount > 0 else { return Plan() }
        
        let naturalWidths = (0..<columnCount).map { naturalTextWidth(ofColumn: $0, subviews: subviews) }
        let padding = 2 * Self.horizontalPadding
        let naturalTotal = naturalWidths.reduce(0) { $0 + $1 + padding }
        let available = width.flatMap { $0.isFinite ? $0 : nil } ?? naturalTotal
        
        if naturalTotal <= available {
            return gridPlan(textWidths: naturalWidths, subviews: subviews)
        }
        
        // Narrow columns keep their width, the wide ones share what's left equally, as long as that's enough text.
        let textWidth = available - CGFloat(columnCount) * padding
        var widths = naturalWidths
        var sharedColumns = Set(naturalWidths.indices)
        while !sharedColumns.isEmpty {
            let fixedWidth = naturalWidths.indices.filter { !sharedColumns.contains($0) }.map { naturalWidths[$0] }.reduce(0, +)
            let share = floor((textWidth - fixedWidth) / CGFloat(sharedColumns.count))
            let narrowColumns = sharedColumns.filter { naturalWidths[$0] <= share }
            guard narrowColumns.isEmpty else {
                sharedColumns.subtract(narrowColumns)
                continue
            }
            guard share >= Self.minTextWidth else {
                return cardsPlan(width: available, subviews: subviews)
            }
            for column in sharedColumns {
                widths[column] = share
            }
            break
        }
        return gridPlan(textWidths: widths, subviews: subviews)
    }
    
    private func gridPlan(textWidths: [CGFloat], subviews: Subviews) -> Plan {
        var plan = Plan()
        let totalWidth = textWidths.reduce(0) { $0 + $1 + 2 * Self.horizontalPadding }
        var y: CGFloat = 0
        
        func placeRow(_ cellIndices: [Int]) -> CGFloat {
            let heights = zip(cellIndices, textWidths).map { index, width in
                subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            }
            let textHeight = heights.max() ?? 0
            var x: CGFloat = 0
            for (index, width) in zip(cellIndices, textWidths) {
                plan.frames[index] = CGRect(x: x + Self.horizontalPadding, y: y + Self.verticalPadding, width: width, height: textHeight)
                x += width + 2 * Self.horizontalPadding
            }
            return textHeight + 2 * Self.verticalPadding
        }
        
        if hasHeader {
            let height = placeRow(headerCellIndices)
            plan.frames[headerBackgroundIndex] = CGRect(x: 0, y: 0, width: totalWidth, height: height)
            y += height
        }
        
        for row in 0..<rowCount {
            if row > 0 || hasHeader {
                plan.frames[separatorIndex(row)] = CGRect(x: 0, y: y, width: totalWidth, height: Self.separatorHeight)
                y += Self.separatorHeight
            }
            y += placeRow(dataCellIndices(row))
        }
        
        plan.size = CGSize(width: totalWidth, height: y)
        return plan
    }
    
    private func cardsPlan(width: CGFloat, subviews: Subviews) -> Plan {
        var plan = Plan()
        let contentWidth = max(0, width - 2 * Self.horizontalPadding)
        let labelWidth = hasHeader ? min(labelsNaturalWidth(subviews: subviews), floor(contentWidth * 0.4)) : 0
        let valueWidth = hasHeader ? max(0, contentWidth - labelWidth - Self.cardLabelSpacing) : contentWidth
        var y: CGFloat = 0
        
        for row in 0..<rowCount {
            if row > 0 {
                plan.frames[separatorIndex(row)] = CGRect(x: 0, y: y, width: width, height: Self.separatorHeight)
                y += Self.separatorHeight
            }
            
            y += Self.verticalPadding
            for column in 0..<columnCount {
                if column > 0 {
                    y += Self.cardLineSpacing
                }
                
                let valueIndex = dataCellIndices(row)[column]
                let valueHeight = subviews[valueIndex].sizeThatFits(ProposedViewSize(width: valueWidth, height: nil)).height
                var lineHeight = valueHeight
                
                if hasHeader {
                    let labelIndex = labelIndices(row)[column]
                    let labelHeight = subviews[labelIndex].sizeThatFits(ProposedViewSize(width: labelWidth, height: nil)).height
                    lineHeight = max(lineHeight, labelHeight)
                    plan.frames[labelIndex] = CGRect(x: Self.horizontalPadding, y: y, width: labelWidth, height: labelHeight)
                }
                
                let valueX = Self.horizontalPadding + (hasHeader ? labelWidth + Self.cardLabelSpacing : 0)
                plan.frames[valueIndex] = CGRect(x: valueX, y: y, width: valueWidth, height: valueHeight)
                y += lineHeight
            }
            y += Self.verticalPadding
        }
        
        plan.size = CGSize(width: width, height: y)
        return plan
    }
    
    // MARK: - Measures
    
    private func naturalTextWidth(ofColumn column: Int, subviews: Subviews) -> CGFloat {
        let indices = (hasHeader ? [headerCellIndices[column]] : []) + (0..<rowCount).map { dataCellIndices($0)[column] }
        let widest = indices.map { subviews[$0].sizeThatFits(.unspecified).width }.max() ?? 0
        return min(Self.maxTextWidth, max(column == 0 ? 0 : Self.minTextWidth, ceil(widest)))
    }
    
    private func labelsNaturalWidth(subviews: Subviews) -> CGFloat {
        ceil(headerCellIndices.map { subviews[$0].sizeThatFits(.unspecified).width }.max() ?? 0)
    }
    
    // MARK: - Subview indices
    
    private var headerBackgroundIndex: Int {
        0
    }
    
    private func separatorIndex(_ row: Int) -> Int {
        1 + row
    }
    
    private var headerCellIndices: [Int] {
        guard hasHeader else { return [] }
        let start = 1 + rowCount
        return Array(start..<start + columnCount)
    }
    
    private func dataCellIndices(_ row: Int) -> [Int] {
        let start = 1 + rowCount + (hasHeader ? columnCount : 0) + row * columnCount
        return Array(start..<start + columnCount)
    }
    
    private func labelIndices(_ row: Int) -> [Int] {
        let start = 1 + rowCount + columnCount + rowCount * columnCount + row * columnCount
        return Array(start..<start + columnCount)
    }
}

extension View {
    /// Leveragers: a table cell that takes the size `LeveragersTableLayout` gives it, down to nothing when unused.
    func hideableCell() -> some View {
        frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
    }
}
