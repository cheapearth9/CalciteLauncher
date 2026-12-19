import { getCurrentWindow as tauriGetCurrentWindow } from '@tauri-apps/api/window'

/** iPhone/iPad/Android. (iPadOS reports a Mac user agent, so check touch points too.) */
export const isMobileDevice: boolean =
	typeof navigator !== 'undefined' &&
	(/iPhone|iPad|iPod|Android/i.test(navigator.userAgent) ||
		(navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1))

const noopUnlisten = () => {}

// Mobile has no window management plugin, so every call is a harmless no-op.
const mobileWindow = {
	isMaximized: async () => false,
	isFullscreen: async () => false,
	setDecorations: async (_: boolean) => {},
	minimize: async () => {},
	toggleMaximize: async () => {},
	close: async () => {},
	onResized: async (_: unknown) => noopUnlisten,
	onFocusChanged: async (_: unknown) => noopUnlisten,
}

export function getCurrentWindow(): ReturnType<typeof tauriGetCurrentWindow> {
	return (isMobileDevice ? mobileWindow : tauriGetCurrentWindow()) as ReturnType<
		typeof tauriGetCurrentWindow
	>
}
