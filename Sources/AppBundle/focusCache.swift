import AppKit
import Common

@MainActor private var lastKnownNativeFocusedWindowId: OpaqueWindowId? = nil
@MainActor private var recentExternalActivation: (pid: Int32, at: Date)? = nil

@MainActor func recordExternalAppActivation(pid: Int32) {
    recentExternalActivation = (pid, Date())
}

@MainActor func resetFocusCacheForTests() {
    lastKnownNativeFocusedWindowId = nil
    recentExternalActivation = nil
}

@MainActor private func recentExternalActivationMatches(_ pid: Int32) -> Bool {
    guard let recent = recentExternalActivation, recent.pid == pid else { return false }
    return Date().timeIntervalSince(recent.at) <= 1.5
}

/// The data should flow (from nativeFocused to focused) and
///                      (from nativeFocused to lastKnownNativeFocusedWindowId)
/// Alternative names: takeFocusFromMacOs, syncFocusFromMacOs
@MainActor func updateFocusCache(_ nativeFocused: Window?) {
    if nativeFocused?.parent is MacosPopupWindowsContainer {
        return
    }
    if let nativeFocused, shouldSummonOnActivate(nativeFocused) {
        summonWindowToCurrentWorkspace(nativeFocused)
        recentExternalActivation = nil
        lastKnownNativeFocusedWindowId = nativeFocused.windowId
        (nativeFocused.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused.windowId
        return
    }
    if nativeFocused?.windowId != lastKnownNativeFocusedWindowId {
        _ = nativeFocused?.focusWindow()
        lastKnownNativeFocusedWindowId = nativeFocused?.windowId
    }
    (nativeFocused?.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused?.windowId
}

/// True when an app configured in `summon-on-activate-apps` is activated from macOS (Dock, Cmd+Tab, Spotlight)
/// while its window lives on a hidden workspace. Visible windows on another monitor are focused in place instead.
@MainActor private func shouldSummonOnActivate(_ window: Window) -> Bool {
    guard config.matchesSummonOnActivate(window.app) else { return false }
    guard refreshSessionEvent?.isStartup != true else { return false }
    // A Dock click fires `didActivateApplicationNotification`, immediately followed by `.globalObserverLeftMouseUp`
    // and AX focus notifications that cancel and replace the initial refresh session. Accepting all external macOS
    // events here while requiring the window's workspace to be hidden keeps Dock/Cmd+Tab/Spotlight summoning reliable
    // without interfering with keyboard workspace switches or clicks on another visible monitor.
    let isExternalEvent: Bool = switch refreshSessionEvent {
        case .globalObserver, .globalObserverLeftMouseUp, .ax:
            true
        default:
            recentExternalActivationMatches(window.app.pid)
    }
    guard isExternalEvent else { return false }
    let targetWorkspace = globalFocus.workspace
    guard let currentWorkspace = window.nodeWorkspace else {
        // Minimized window on Dock click: let it come to the current workspace.
        return window.parent === macosMinimizedWindowsContainer
    }
    guard currentWorkspace != targetWorkspace else { return false }
    // Don't yank a window that is already visible on another monitor (the user may have clicked it directly).
    if currentWorkspace.isVisible { return false }
    return true
}

@MainActor private func summonWindowToCurrentWorkspace(_ window: Window) {
    let targetWorkspace = globalFocus.workspace
    if window.parent is MacosHiddenAppsWindowsContainer {
        window.bind(to: targetWorkspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
    } else if window.isFloating {
        window.bindAsFloatingWindow(to: targetWorkspace)
        (window as? MacWindow)?.unhideFromCorner()
    } else if window.parent is TilingContainer {
        window.bind(to: targetWorkspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        if config.avoidCrowdedWorkspaces, let spot = targetWorkspace.leastCrowdedSpot(for: window) {
            window.bindAsTile(at: spot)
        }
    } else if window.parent === macosMinimizedWindowsContainer {
        // normalizeLayoutReason already unminimizes onto globalFocus.workspace; keep focus on targetWorkspace.
        return
    }
    _ = window.focusWindow()
}
