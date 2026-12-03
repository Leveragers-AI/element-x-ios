//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: the type of a file as Element Web's file card names it (PDF, MD, CSV…), with the colour of its band.
struct LeveragersFileType: Equatable {
    let label: String
    let color: Color
    
    private struct Known {
        let label: String
        let color: UInt32
        let extensions: Set<String>
        let mimeTypes: Set<String>
    }
    
    // The table of Element Web's `icons.tsx`.
    private static let knownTypes: [Known] = [
        Known(label: "PDF", color: 0xD64541, extensions: ["pdf"], mimeTypes: ["application/pdf"]),
        Known(label: "MD", color: 0x3B5BA9, extensions: ["md", "markdown"], mimeTypes: ["text/markdown"]),
        Known(label: "CSV", color: 0x1F8A4C, extensions: ["csv", "tsv"], mimeTypes: ["text/csv", "text/tab-separated-values"]),
        Known(label: "XLS", color: 0x1F8A4C, extensions: ["xls", "xlsx", "ods"],
              mimeTypes: ["application/vnd.ms-excel",
                          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                          "application/vnd.oasis.opendocument.spreadsheet"]),
        Known(label: "JSON", color: 0xB7791F, extensions: ["json"], mimeTypes: ["application/json"]),
        Known(label: "HTML", color: 0xC2541B, extensions: ["html", "htm"], mimeTypes: ["text/html"]),
        Known(label: "DOC", color: 0x2B6CD4, extensions: ["doc", "docx", "odt", "rtf"],
              mimeTypes: ["application/msword",
                          "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                          "application/vnd.oasis.opendocument.text",
                          "application/rtf"]),
        Known(label: "PPT", color: 0xC2541B, extensions: ["ppt", "pptx", "odp", "key"],
              mimeTypes: ["application/vnd.ms-powerpoint",
                          "application/vnd.openxmlformats-officedocument.presentationml.presentation",
                          "application/vnd.oasis.opendocument.presentation"]),
        Known(label: "ZIP", color: 0x6D4BC2, extensions: ["zip", "rar", "7z", "tar", "gz", "tgz"],
              mimeTypes: ["application/zip", "application/x-zip-compressed", "application/x-7z-compressed", "application/gzip"]),
        Known(label: "TXT", color: 0x5E6470, extensions: ["txt", "log"], mimeTypes: ["text/plain"])
    ]
    private static let otherColor: UInt32 = 0x5E6470
    private static let imageColor: UInt32 = 0x0F7C80
    private static let imageExtensions: Set = ["png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "avif", "bmp", "tif", "tiff"]
    
    /// The type of the file, from its name first, then its MIME type. `nil` when neither tells: Element's icon shows.
    init?(filename: String, mimeType: String?) {
        let fileExtension = filename.contains(".") ? filename.split(separator: ".").last.map { $0.lowercased() } : nil
        let mimeType = mimeType?.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        
        if let known = Self.knownTypes.first(where: { fileExtension.map($0.extensions.contains) ?? false })
            ?? Self.knownTypes.first(where: { mimeType.map($0.mimeTypes.contains) ?? false }) {
            self.init(label: known.label, hex: known.color)
        } else if let fileExtension, Self.imageExtensions.contains(fileExtension) {
            self.init(label: fileExtension == "jpeg" ? "JPG" : String(fileExtension.prefix(4)).uppercased(), hex: Self.imageColor)
        } else if mimeType?.hasPrefix("image/") == true {
            self.init(label: "IMG", hex: Self.imageColor)
        } else if let fileExtension, fileExtension.wholeMatch(of: /[a-z0-9]{1,4}/) != nil {
            self.init(label: fileExtension.uppercased(), hex: Self.otherColor)
        } else {
            return nil
        }
    }
    
    private init(label: String, hex: UInt32) {
        self.label = label
        color = Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Leveragers: a small sheet whose coloured band names the file's type, drawn like Element Web's (a 40 × 48 SVG).
struct LeveragersFileTypeIcon: View {
    let fileType: LeveragersFileType
    
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 40, y: size.height / 48)
            
            let sheet = Self.sheetPath
            context.fill(sheet, with: .color(.compound.bgCanvasDefault))
            context.fill(Self.foldPath, with: .color(.compound.bgSubtleSecondary))
            context.stroke(sheet, with: .color(.compound.borderInteractiveSecondary), lineWidth: 1)
            context.stroke(Self.foldPath, with: .color(.compound.borderInteractiveSecondary), lineWidth: 1)
            context.fill(Path(roundedRect: CGRect(x: 7, y: 18, width: 16, height: 3), cornerRadius: 1.5), with: .color(.compound.iconQuaternary))
            context.fill(Path(roundedRect: CGRect(x: 7, y: 24, width: 22, height: 3), cornerRadius: 1.5), with: .color(.compound.borderInteractiveSecondary))
            context.fill(UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6).path(in: CGRect(x: 0, y: 34, width: 40, height: 14)),
                         with: .color(fileType.color))
            
            let label = Text(fileType.label)
                .font(.system(size: fileType.label.count > 3 ? 7.5 : 8, weight: .bold))
                .tracking(0.3)
                .foregroundStyle(.white)
            context.draw(label, at: CGPoint(x: 20, y: 41))
        }
        .scaledFrame(width: 40, height: 48, relativeTo: .compound.bodyLG)
        .accessibilityHidden(true)
    }
    
    private static let sheetPath = Path { path in
        path.move(to: CGPoint(x: 6, y: 0.5))
        path.addLine(to: CGPoint(x: 26.3, y: 0.5))
        path.addLine(to: CGPoint(x: 39.5, y: 13.7))
        path.addArc(tangent1End: CGPoint(x: 39.5, y: 47.5), tangent2End: CGPoint(x: 0.5, y: 47.5), radius: 6.5)
        path.addArc(tangent1End: CGPoint(x: 0.5, y: 47.5), tangent2End: CGPoint(x: 0.5, y: 0.5), radius: 5.5)
        path.addArc(tangent1End: CGPoint(x: 0.5, y: 0.5), tangent2End: CGPoint(x: 6, y: 0.5), radius: 5.5)
        path.closeSubpath()
    }
    
    private static let foldPath = Path { path in
        path.move(to: CGPoint(x: 26, y: 0.5))
        path.addArc(tangent1End: CGPoint(x: 26, y: 13.5), tangent2End: CGPoint(x: 39.5, y: 13.5), radius: 4.5)
        path.addLine(to: CGPoint(x: 39.5, y: 13.5))
        path.closeSubpath()
    }
}

// MARK: - Previews

struct LeveragersFileTypeIcon_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        HStack(spacing: 12) {
            ForEach(["a.pdf", "a.md", "a.csv", "a.json", "a.html", "a.docx", "a.zip", "a.py"], id: \.self) { filename in
                if let fileType = LeveragersFileType(filename: filename, mimeType: nil) {
                    LeveragersFileTypeIcon(fileType: fileType)
                }
            }
        }
        .padding()
    }
}
