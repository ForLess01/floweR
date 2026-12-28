import AppKit
import Common

@MainActor private var lastKnownNativeFocusedWindowId: OpaqueWindowId? = nil

@MainActor func resetFocusCacheForTests() {
    lastKnownNativeFocusedWindowId = nil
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
    let isActivationEvent: Bool = switch refreshSessionEvent {
        case .globalObserver(let name):
            name == NSWorkspace.didActivateApplicationNotification.rawValue ||
                name == NSWorkspace.didUnhideApplicationNotification.rawValue
        case .ax(let notif):
            globalFocus.windowOrNil == nil &&
                (notif == kAXFocusedWindowChangedNotification || notif == kAXMainWindowChangedNotification)
        default:
            false
    }
    guard isActivationEvent else { return false }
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
