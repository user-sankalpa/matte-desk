// Lists Matte Desk's on-screen windows as the window server sees them. Needs no permission.
import CoreGraphics
for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]] where (w[kCGWindowOwnerName as String] as? String ?? "").hasPrefix("Matte") {
    print("pid", w[kCGWindowOwnerPID as String]!, "layer", w[kCGWindowLayer as String]!, "alpha", w[kCGWindowAlpha as String]!, w[kCGWindowBounds as String]!)
}
