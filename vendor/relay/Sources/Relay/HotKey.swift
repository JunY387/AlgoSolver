import Carbon
import Foundation

enum PromptShortcut: String, CaseIterable {
    case standard = "⌥Space"
    case alternate = "⌥⇧Space"
    case off = "关闭"
    var modifiers: UInt32? {
        switch self {
        case .standard: UInt32(optionKey)
        case .alternate: UInt32(optionKey | shiftKey)
        case .off: nil
        }
    }
}

/// Shortcuts for the answer on screen. They exist only while Relay is listening or the prompt is open.
enum AnswerKey: UInt32, CaseIterable {
    case answer = 2, long, missed, move
    var label: String {
        switch self {
        case .answer: "⌥1"
        case .long: "⌥2"
        case .missed: "⌥3"
        case .move: "⌥4"
        }
    }
    var title: String {
        switch self {
        case .answer: "回答"
        case .long: "加长"
        case .missed: "补答"
        case .move: "切换"
        }
    }
    var code: Int {
        switch self {
        case .answer: kVK_ANSI_1
        case .long: kVK_ANSI_2
        case .missed: kVK_ANSI_3
        case .move: kVK_ANSI_4
        }
    }
    static let guide = "⌥1 回答对方刚才说的，⌥3 也一样。⌥2 加长，最多两次。⌥4 在电脑和手机之间切换。"
}

/// A system-wide shortcut that works while another app, such as the meeting, is in front.
/// Carbon hot keys need no Accessibility or Input Monitoring permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    private static let signature = OSType(0x524C_4159)
    private let id: UInt32

    convenience init?(_ shortcut: PromptShortcut, action: @escaping () -> Void) {
        guard let modifiers = shortcut.modifiers else { return nil }
        self.init(id:1,key:kVK_Space,modifiers:modifiers,action:action)
    }
    convenience init?(_ key: AnswerKey, action: @escaping () -> Void) {
        self.init(id:key.rawValue,key:key.code,modifiers:UInt32(optionKey),action:action)
    }
    private init?(id: UInt32, key code: Int, modifiers: UInt32, action: @escaping () -> Void) {
        self.id = id
        self.action = action
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(),{ _, event, user in
            var key = EventHotKeyID()
            guard let user, let event,
                  GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr,
                  case let hotKey = Unmanaged<HotKey>.fromOpaque(user).takeUnretainedValue(),
                  key.signature == HotKey.signature, key.id == hotKey.id
            else { return OSStatus(eventNotHandledErr) }
            hotKey.action()
            return noErr
        },1,&spec,me,&handler)
        guard installed == noErr else { return nil }
        // Two apps can register the same keys and macOS reports nothing, unless both ask to be the only one.
        // So this finds an app that keeps the keys to itself, and no other kind of conflict.
        var probe: EventHotKeyRef?
        let held = RegisterEventHotKey(UInt32(code),modifiers,EventHotKeyID(signature:Self.signature,id:id),GetApplicationEventTarget(),OptionBits(kEventHotKeyExclusive),&probe)
        if let probe { UnregisterEventHotKey(probe) }
        guard held == noErr, RegisterEventHotKey(UInt32(code),modifiers,EventHotKeyID(signature:Self.signature,id:id),GetApplicationEventTarget(),0,&ref) == noErr else {
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return nil
        }
    }
    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
