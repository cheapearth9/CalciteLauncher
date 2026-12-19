import { getCurrentWebview } from '@tauri-apps/api/webview'
import { isMobileDevice } from './window'

export function setAppZoom(percentage: number): Promise<void> {
	if (isMobileDevice) return Promise.resolve()
	return getCurrentWebview().setZoom(percentage / 100)
}
