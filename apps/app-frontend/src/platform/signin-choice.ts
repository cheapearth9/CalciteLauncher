import { ref } from 'vue'

/** Whether the "Sign in to Minecraft" choice dialog (Microsoft / Offline) is open. */
export const signInChoiceOpen = ref(false)

export function openSignInChoice() {
	signInChoiceOpen.value = true
}

/** Tell account lists (sidebar card, top bar chip, skins page) to reload. */
export function notifyAccountsChanged() {
	window.dispatchEvent(new Event('calcite-accounts-changed'))
}
