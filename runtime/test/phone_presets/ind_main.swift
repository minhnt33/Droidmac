import Foundation
let a = CommandLine.arguments
guard a.count > 1 else { exit(2) }
let list: [PhonePreset] = a[1] == "--builtin" ? PhonePreset.builtin : PhonePreset.load(from: URL(fileURLWithPath: a[1]))
for p in list { print("\(p.id)|\(p.width)|\(p.height)|\(p.label)") }
