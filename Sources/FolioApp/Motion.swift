import AppKit
import SwiftUI

@MainActor
public enum FolioMotion {
    public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public static var snappy: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.22, extraBounce: 0.0)
    }

    public static var smooth: Animation? {
        reduceMotion ? nil : .smooth(duration: 0.26)
    }

    public static func runAppKitAnimation(duration: TimeInterval = 0.2, _ animations: () -> Void) {
        if reduceMotion {
            animations()
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.allowsImplicitAnimation = true
            animations()
        }
    }
}
