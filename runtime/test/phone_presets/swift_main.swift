// Harness main: prints PhonePreset.load / PhonePreset.builtin in the same
// "id|width|height|label" format as dump.cpp.
import Foundation

let args = CommandLine.arguments
let list: [PhonePreset] = args.count == 2 && args[1] == "--builtin"
    ? PhonePreset.builtin
    : PhonePreset.load(from: args.count == 2 ? URL(fileURLWithPath: args[1]) : nil)
for p in list { print("\(p.id)|\(p.width)|\(p.height)|\(p.label)") }
