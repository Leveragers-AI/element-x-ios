import Foundation

enum DeviceChip {
    static let seuilA14 = 13
    
    static var aUnASROnDeviceFiable: Bool {
        guard let m = identifiantMateriel(),
              m.hasPrefix("iPhone"),
              let majeur = Int(m.dropFirst("iPhone".count).prefix { $0.isNumber })
        else { return true }
        return majeur >= seuilA14
    }
    
    static func identifiantMateriel() -> String? {
        var taille = 0
        guard sysctlbyname("hw.machine", nil, &taille, nil, 0) == 0, taille > 0 else { return nil }
        var tampon = [CChar](repeating: 0, count: taille)
        guard sysctlbyname("hw.machine", &tampon, &taille, nil, 0) == 0 else { return nil }
        return String(cString: tampon)
    }
}
