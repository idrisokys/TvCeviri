import SwiftUI
import AppKit

/// A simple wrapper that detects clicks with modifier keys, and long presses (0.5 s).
/// The click fires on mouse-up unless the press became a long press (Plan'daki uzun basma mantığı).
struct ClickModifierDetector: NSViewRepresentable {
    let onClickWithModifiers: (NSEvent.ModifierFlags) -> Void
    var onLongPress: (() -> Void)? = nil
    
    class ClickView: NSView {
        var onClickWithModifiers: ((NSEvent.ModifierFlags) -> Void)?
        var onLongPress: (() -> Void)?
        private var pressModifiers: NSEvent.ModifierFlags = []
        private var longPressTimer: Timer?
        private var didLongPress = false
        
        override func mouseDown(with event: NSEvent) {
            pressModifiers = event.modifierFlags
            didLongPress = false
            longPressTimer?.invalidate()
            guard onLongPress != nil else { return }
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                self.didLongPress = true
                self.onLongPress?()
            }
        }
        
        override func mouseUp(with event: NSEvent) {
            longPressTimer?.invalidate()
            longPressTimer = nil
            if didLongPress { didLongPress = false; return }
            onClickWithModifiers?(pressModifiers)
        }
        
        deinit { longPressTimer?.invalidate() }
    }
    
    func makeNSView(context: Context) -> NSView {
        let view = ClickView()
        view.wantsLayer = true
        view.layer?.backgroundColor = .clear
        view.onClickWithModifiers = onClickWithModifiers
        view.onLongPress = onLongPress
        return view
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        if let clickView = nsView as? ClickView {
            clickView.onClickWithModifiers = onClickWithModifiers
            clickView.onLongPress = onLongPress
        }
    }
}

// MARK: - Modifier Flags Extension
extension NSEvent.ModifierFlags {
    var hasCommand: Bool {
        self.contains(.command)
    }
    
    var hasShift: Bool {
        self.contains(.shift)
    }
}

