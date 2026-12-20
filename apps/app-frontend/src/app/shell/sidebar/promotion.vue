<script setup lang="ts">
import { ArrowBigUpDashIcon } from '@modrinth/assets'
import { defineMessages, useVIntl } from '@modrinth/ui'
import { useResizeObserver } from '@vueuse/core'
import { onMounted, onScopeDispose, ref } from 'vue'

import { init_ads_window } from '@/helpers/ads.js'

const { formatMessage } = useVIntl()
const messages = defineMessages({
	upgradeToModrinthPlus: {
		id: 'app.nav.upgrade-to-modrinth-plus',
		defaultMessage: 'Upgrade to Modrinth+',
	},
})
const adsWrapper = ref<HTMLElement | null>(null)
const upgradeLink = ref<HTMLElement | null>(null)
const emit = defineEmits<{
	'upgrade-height': [height: number]
}>()

useResizeObserver(upgradeLink, () => {
	// The button sits in the normal flow above the ad, so the list needs no extra padding.
	emit('upgrade-height', 0)
})

let devicePixelRatioWatcher: MediaQueryList | null = null

function initDevicePixelRatioWatcher() {
	if (devicePixelRatioWatcher) {
		devicePixelRatioWatcher.removeEventListener('change', updateAdPosition)
	}

	devicePixelRatioWatcher = window.matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`)
	devicePixelRatioWatcher.addEventListener('change', updateAdPosition)
}

onMounted(() => {
	updateAdPosition()

	window.addEventListener('resize', updateAdPosition)
	initDevicePixelRatioWatcher()
})

onScopeDispose(() => {
	window.removeEventListener('resize', updateAdPosition)
	devicePixelRatioWatcher?.removeEventListener('change', updateAdPosition)
})

function updateAdPosition() {
	if (adsWrapper.value) {
		init_ads_window()
		initDevicePixelRatioWatcher()
	}
}
</script>

<template>
	<a
		ref="upgradeLink"
		href="https://modrinth.plus?app"
		class="mx-3 mb-2 mt-1 flex items-center justify-center gap-2 rounded-xl border border-solid border-purple/40 bg-purple/15 px-4 py-2 text-sm font-semibold text-purple no-underline transition-[filter] hover:brightness-125 z-10"
		target="_blank"
	>
		<ArrowBigUpDashIcon class="size-5" />
		{{ formatMessage(messages.upgradeToModrinthPlus) }}
	</a>
	<div
		ref="adsWrapper"
		class="ad-parent relative flex w-full justify-center cursor-pointer bg-surface-1"
	>
		<a
			href="https://modrinth.com/hosting?from=app-placeholder"
			target="_blank"
			class="flex max-h-[250px] min-h-[250px] min-w-[300px] max-w-[300px] flex-col gap-4 rounded-[inherit]"
		>
			<img
				src="https://cdn.modrinth.com/hosting-oct-26-light.webp"
				alt="Get your next server on Modrinth."
				class="hidden rounded-[inherit] [.light_&]:block [.light-mode_&]:block"
			/>
			<img
				src="https://cdn.modrinth.com/hosting-oct-26-dark.webp"
				alt="Get your next server on Modrinth."
				class="rounded-[inherit] [.light_&]:hidden [.light-mode_&]:hidden"
			/>
		</a>
	</div>
</template>
