import AppKit
import SwiftUI

@MainActor
final class RuiHostingView: NSHostingView<ReactiveRootView> {
    let store: ReactiveStore

    init(runtime: OpaquePointer) {
        let store = ReactiveStore(runtime: runtime)
        self.store = store
        super.init(rootView: ReactiveRootView(store: store))
        self.sizingOptions = []
        // The embedding window has already placed this view inside its chrome.
        // A second title bar inset leaves an unpainted strip above the content.
        self.safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @available(*, unavailable)
    required init(rootView: ReactiveRootView) {
        fatalError("init(rootView:) is not supported")
    }
}

/// Returns a retained NSView that renders `runtime`. The caller keeps owning the runtime.
@_cdecl("rui_swift_host_create")
@MainActor
public func rui_swift_host_create(_ runtime: OpaquePointer) -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(RuiHostingView(runtime: runtime)).toOpaque()
}

/// Must be called before the runtime is destroyed.
@_cdecl("rui_swift_host_detach")
@MainActor
public func rui_swift_host_detach(_ host: UnsafeMutableRawPointer) {
    Unmanaged<RuiHostingView>.fromOpaque(host).takeUnretainedValue().store.detach()
}

/// For tests: clicks the control labelled with the given UTF-8 text.
@_cdecl("rui_swift_host_click")
@MainActor
public func rui_swift_host_click(_ host: UnsafeMutableRawPointer, _ label: UnsafePointer<UInt8>, _ len: Int) -> Bool {
    let text = String(decoding: UnsafeBufferPointer(start: label, count: len), as: UTF8.self)
    return Unmanaged<RuiHostingView>.fromOpaque(host).takeUnretainedValue().store.click(text)
}
