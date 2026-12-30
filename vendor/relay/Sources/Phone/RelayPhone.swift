import Network
import Security
import SwiftUI
import UIKit

@main struct RelayPhoneApp: App {
    @StateObject private var link = PhoneClient(key:PairStore.load(),save:PairStore.save)
    @Environment(\.scenePhase) private var phase
    /// A code from a link, waiting for a yes. Any page can open such a link.
    @State private var offered: PairKey?
    var body: some Scene {
        WindowGroup {
            PhoneRoot(link:link)
                #if DEBUG
                .onAppear {
                    // simctl launch … -port 50000 connects to Relay on the same Mac without a search.
                    if let port = NWEndpoint.Port(rawValue:UInt16(clamping:UserDefaults.standard.integer(forKey:"port"))), port != .any {
                        link.address = .hostPort(host:"127.0.0.1",port:port)
                    }
                }
                #endif
                .onOpenURL { url in
                    guard let key = PairKey(url.absoluteString) else { return }
                    if link.key == key { link.start() } else { offered = key }
                }
                .alert(link.key == nil ? "连接这台电脑？" : "换成另一台电脑？",
                       isPresented:Binding(get:{ offered != nil },set:{ if !$0 { offered = nil } }),presenting:offered) { key in
                    Button("取消",role:.cancel) {}
                    Button(link.key == nil ? "连接" : "换成新的") { link.pair(key.link) }
                } message: { key in
                    Text("看一下电脑上的配对码，最后五位应该是 \(key.ending)。不一样就点取消。" + (link.key == nil ? "" : "换了以后，原来的电脑会断开。"))
                }
                .onChange(of:link.stage,initial:true) { _,stage in
                    // Reading aloud without touching the screen must not let it go dark.
                    UIApplication.shared.isIdleTimerDisabled = stage == .connected
                }
        }.onChange(of:phase,initial:true) { _,phase in
            // Looking at Control Center only makes the app inactive. That is not leaving.
            if phase == .active { link.start() } else if phase == .background { link.stop() }
        }
    }
}

/// The pairing key, kept on this phone only and left out of backups to other devices.
enum PairStore {
    private static let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
                                              kSecAttrService as String:"relay.phone.pairing",
                                              kSecAttrAccount as String:"mac"]
    static func load() -> PairKey? {
        var item: CFTypeRef?
        let wanted = query.merging([kSecReturnData as String:true]) { _,new in new }
        guard SecItemCopyMatching(wanted as CFDictionary,&item) == errSecSuccess, let data = item as? Data else { return nil }
        return PairKey(String(decoding:data,as:UTF8.self))
    }
    static func save(_ key: PairKey?) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard let key else { return true }
        let entry: [String:Any] = [kSecValueData as String:Data(key.code.utf8),
                                   kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        return SecItemAdd(query.merging(entry) { _,new in new } as CFDictionary,nil) == errSecSuccess
    }
}
