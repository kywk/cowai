import AppKit
import Carbon
import CowwaiTiling

struct TilingCommand {
    let title: String
    let action: TilingAction
    let keyCode: Int
    let keyEquivalent: String
    let modifiers: NSEvent.ModifierFlags

    var hotKey: TilingHotKey { TilingHotKey(keyCode: UInt32(keyCode), modifiers: modifiers) }

    private static let directions: [(String, TilingEdge, Int, Int)] = [
        ("左", .left, kVK_LeftArrow, NSLeftArrowFunctionKey),
        ("右", .right, kVK_RightArrow, NSRightArrowFunctionKey),
        ("上", .top, kVK_UpArrow, NSUpArrowFunctionKey),
        ("下", .bottom, kVK_DownArrow, NSDownArrowFunctionKey)
    ]

    static let sections: [(String?, [TilingCommand])] = [
        ("半屏", arrows([.control, .option], action: TilingAction.half)),
        ("四角", [
            TilingCommand(title: "左上", action: .quarter(.topLeft), keyCode: kVK_ANSI_U, keyEquivalent: "u", modifiers: [.control, .option]),
            TilingCommand(title: "右上", action: .quarter(.topRight), keyCode: kVK_ANSI_I, keyEquivalent: "i", modifiers: [.control, .option]),
            TilingCommand(title: "左下", action: .quarter(.bottomLeft), keyCode: kVK_ANSI_J, keyEquivalent: "j", modifiers: [.control, .option]),
            TilingCommand(title: "右下", action: .quarter(.bottomRight), keyCode: kVK_ANSI_K, keyEquivalent: "k", modifiers: [.control, .option])
        ]),
        ("三分之一", arrows([.control, .option, .shift], action: TilingAction.third)),
        ("三分之二", arrows([.control, .option, .command], action: TilingAction.twoThirds)),
        ("移至相鄰顯示器", arrows([.control, .command], action: TilingAction.moveToAdjacentDisplay)),
        (nil, [
            TilingCommand(title: "置中", action: .center, keyCode: kVK_ANSI_C, keyEquivalent: "c", modifiers: [.control, .option]),
            TilingCommand(title: "最大化", action: .maximize, keyCode: kVK_ANSI_M, keyEquivalent: "m", modifiers: [.control, .option]),
            TilingCommand(title: "還原", action: .restore, keyCode: kVK_ANSI_R, keyEquivalent: "r", modifiers: [.control, .option])
        ])
    ]

    private static func arrows(_ modifiers: NSEvent.ModifierFlags, action: (TilingEdge) -> TilingAction) -> [TilingCommand] {
        directions.map { title, edge, keyCode, character in
            TilingCommand(title: title, action: action(edge), keyCode: keyCode,
                          keyEquivalent: String(UnicodeScalar(character)!), modifiers: modifiers)
        }
    }
}
