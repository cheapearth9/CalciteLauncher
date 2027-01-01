<template>
	<NewModal ref="modal" header="Install file" :on-hide="onHide">
		<div class="flex w-[28rem] max-w-full flex-col gap-2">
			<p class="m-0 break-all">
				Add <strong class="text-contrast">{{ fileName }}</strong> to which instance?
			</p>
			<div class="flex max-h-64 flex-col gap-2 overflow-y-auto">
				<ButtonStyled v-for="instance in instances" :key="instance.id">
					<button :disabled="busy" @click="install(instance.id)">
						{{ instance.name }} ({{ instance.loader }} {{ instance.game_version }})
					</button>
				</ButtonStyled>
				<p v-if="instances.length === 0" class="m-0">
					Create an instance first, then share the file again.
				</p>
			</div>
		</div>
	</NewModal>
</template>

<script setup lang="ts">
import { ButtonStyled, injectNotificationManager, NewModal } from '@modrinth/ui'
import { invoke } from '@tauri-apps/api/core'
import { onMounted, onUnmounted, ref, useTemplateRef } from 'vue'

import { add_project_from_path, list } from '@/helpers/instance'

const emit = defineEmits<{ modpack: [path: string] }>()
const { addNotification, handleError } = injectNotificationManager()

const modal = useTemplateRef('modal')
const fileName = ref('')
const instances = ref<Awaited<ReturnType<typeof list>>>([])
const busy = ref(false)
let current: string | null = null
let timer: number | undefined
async function check() {
	if (current || busy.value) return
	const pending = await invoke<string[]>('ios_pending_imports').catch(() => [])
	const path = pending[0]
	if (!path || current) return

	if (path.toLowerCase().endsWith('.mrpack')) {
		const moved = await invoke<string | null>('ios_finish_import', { path, installed: false })
		if (moved) emit('modpack', moved)
		return
	}

	current = path
	fileName.value = path.split('/').pop() ?? path
	instances.value = await list().catch((error) => {
		handleError(error)
		return []
	})
	modal.value?.show()
}

async function install(instanceId: string) {
	const path = current
	if (!path || busy.value) return
	busy.value = true
	try {
		await add_project_from_path(instanceId, path)
		await invoke('ios_finish_import', { path, installed: true })
		addNotification({ type: 'success', title: 'Installed', text: fileName.value })
	} catch (error) {
		handleError(error as Error)
	}
	busy.value = false
	modal.value?.hide()
}

// Anything not installed (closed or failed) is set aside, not deleted.
async function onHide() {
	const path = current
	if (path) await invoke('ios_finish_import', { path, installed: false })
	current = null
}

onMounted(() => {
	timer = window.setInterval(check, 2000)
})
onUnmounted(() => window.clearInterval(timer))
</script>
