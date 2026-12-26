import CoreGraphics
let l = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String:Any]]).filter { ($0["kCGWindowOwnerPID"] as? Int32) == Int32(CommandLine.arguments[1])! }
func h(_ w: [String:Any]) -> Double { (w["kCGWindowBounds"] as! [String:Double])["Height"]! }
if let w = l.max(by: { h($0) < h($1) }), h(w) > 100 { print(w["kCGWindowNumber"]!) }
