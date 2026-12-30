import SwiftUI

extension Color {
    init(hex: Int) {
        self.init(red:Double(hex >> 16 & 255)/255,green:Double(hex >> 8 & 255)/255,blue:Double(hex & 255)/255)
    }
    // Light workspace
    static let ink = Color(hex:0x15212C)
    static let sub = Color(hex:0x586979)
    static let accent = Color(hex:0x145E84)
    static let accentWash = Color(hex:0xE1EEF6)
    static let line = Color(hex:0xD9E1E7)
    static let paper = Color(hex:0xF3F6F8)
    static let well = Color(hex:0xEAF0F4)
    static let mintDark = Color(hex:0x06745F)
    static let signalInk = Color(hex:0xB14B46)

    // Shared dark surfaces in the sidebar, prompt, translation and code.
    static let glass = Color(hex:0x0C1117)
    static let rail = Color(hex:0x131B24)
    static let railSelection = Color(hex:0x203443)
    static let script = Color(hex:0xF1F6FA)
    static let ice = Color(hex:0x9CD8FA)
    static let dusk = Color(hex:0xACBDCA)
    static let signal = Color(hex:0xE1867E)
    static let live = Color(hex:0x64DEBC)
}

struct Brand: View {
    var dimension = 33.0
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:dimension*0.3)
                .fill(LinearGradient(colors:[Color(hex:0x254862),Color(hex:0x0B131C)],startPoint:.topLeading,endPoint:.bottomTrailing))
            HStack(spacing:dimension*0.055) {
                ForEach(Array([0.21,0.43,0.61,0.34,0.18].enumerated()),id:\.offset) { pair in
                    Capsule().fill(pair.offset == 2 ? Color.white : Color.ice).frame(width:dimension*0.075,height:dimension*pair.element)
                        .offset(y:pair.offset == 1 ? dimension*0.05 : pair.offset == 3 ? -dimension*0.06 : 0)
                }
            }
        }.frame(width:dimension,height:dimension)
    }
}
