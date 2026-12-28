//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct NavigationSidePanelTests {
    private let sidePanel = NavigationSidePanel()
    
    @Test("The panel starts over the whole screen, then opens beside the conversation until there is none")
    func openAndClose() async throws {
        #expect(sidePanel.isOpen)
        #expect(sidePanel.isFullWidth)
        
        try await closeSidePanel()
        #expect(!sidePanel.isOpen)
        
        sidePanel.open()
        #expect(sidePanel.isOpen)
        #expect(!sidePanel.isFullWidth)
        
        sidePanel.openFullWidth()
        #expect(sidePanel.isOpen)
        #expect(sidePanel.isFullWidth)
    }
    
    @Test("An open panel only covers the conversation in the layouts that have it")
    func rotateWhileOpen() {
        sidePanel.open()
        #expect(sidePanel.isCoveringConversation)
        
        sidePanel.isAvailable = false
        #expect(!sidePanel.isCoveringConversation)
        #expect(sidePanel.isOpen)
        
        sidePanel.isAvailable = true
        #expect(sidePanel.isCoveringConversation)
    }
    
    @Test("Opening the panel while it is still closing keeps the conversation beside it")
    func reopenWhileClosing() {
        sidePanel.close()
        sidePanel.open()
        
        #expect(sidePanel.isOpen)
        #expect(!sidePanel.isFullWidth)
    }
    
    @Test("A drag to the right opens the panel when it is long or fast enough",
          arguments: [(translation: 200.0, velocity: 0.0, isOpen: true),
                      (translation: 40.0, velocity: 800.0, isOpen: true),
                      (translation: 60.0, velocity: 0.0, isOpen: false),
                      (translation: 200.0, velocity: -800.0, isOpen: false)])
    func dragToOpen(translation: Double, velocity: Double, isOpen: Bool) async throws {
        try await closeSidePanel()
        
        sidePanel.endDrag(translation: translation, velocity: velocity)
        
        #expect(sidePanel.isOpen == isOpen)
        #expect(!sidePanel.isFullWidth)
    }
    
    @Test("A drag to the left closes the panel when it is long or fast enough",
          arguments: [(translation: -200.0, velocity: 0.0, isOpen: false),
                      (translation: -40.0, velocity: -800.0, isOpen: false),
                      (translation: -60.0, velocity: 0.0, isOpen: true),
                      (translation: 200.0, velocity: 0.0, isOpen: true)])
    func dragToClose(translation: Double, velocity: Double, isOpen: Bool) {
        sidePanel.open()
        #expect(sidePanel.isOpen)
        
        sidePanel.endDrag(translation: translation, velocity: velocity)
        
        #expect(sidePanel.isOpen == isOpen)
    }
    
    // MARK: - Helpers
    
    /// Closes the panel and waits for the end of the animation, when it leaves the full width.
    private func closeSidePanel() async throws {
        let deferred = deferFulfillment(sidePanel.observe(\.isFullWidth)) { !$0 }
        sidePanel.close()
        try await deferred.fulfill()
    }
}
