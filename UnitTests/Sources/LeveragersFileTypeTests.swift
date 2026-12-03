//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct LeveragersFileTypeTests {
    @Test("A file's type comes from its extension, as on Element Web", arguments: [
        ("export-crm.json", "JSON"),
        ("Notes.MARKDOWN", "MD"),
        ("table.tsv", "CSV"),
        ("budget.xlsx", "XLS"),
        ("photo.jpeg", "JPG"),
        ("image.tiff", "TIFF"),
        ("relance-devis.py", "PY")
    ])
    func fileExtension(filename: String, label: String) {
        #expect(LeveragersFileType(filename: filename, mimeType: nil)?.label == label)
    }
    
    @Test("Without a known extension, the MIME type tells the type")
    func mimeType() {
        #expect(LeveragersFileType(filename: "export", mimeType: "application/pdf; charset=binary")?.label == "PDF")
        #expect(LeveragersFileType(filename: "scan", mimeType: "image/png")?.label == "IMG")
    }
    
    @Test("A file whose name and MIME type tell nothing keeps Element's icon")
    func unknown() {
        #expect(LeveragersFileType(filename: "README", mimeType: nil) == nil)
        #expect(LeveragersFileType(filename: "archive.backup", mimeType: "application/octet-stream") == nil)
    }
}
