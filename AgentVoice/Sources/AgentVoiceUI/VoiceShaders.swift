import SwiftUI

/// The Metal shaders of the orb (`Shaders/CloudField.metal`). SwiftPM compiles the file into
/// `default.metallib` inside this target's resource bundle; the app's main bundle does not have
/// it, so the library must be taken from `Bundle.module`.
enum VoiceShaders {
    static var bundle: Bundle {
        .module
    }
    
    static let library = ShaderLibrary.bundle(.module)
}
