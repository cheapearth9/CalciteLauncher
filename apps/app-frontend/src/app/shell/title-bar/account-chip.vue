<script setup lang="ts">
import { Avatar } from '@modrinth/ui'
import { onMounted, onUnmounted, ref } from 'vue'

import { get_default_user, users } from '@/helpers/auth'
import { openSignInChoice } from '@/platform/signin-choice'

const name = ref<string | null>(null)
const id = ref<string | null>(null)

async function refresh() {
	try {
		const defaultId = await get_default_user()
		const all = await users()
		const account = (Array.isArray(all) ? all : []).find((a) => a.profile.id === defaultId)
		name.value = account?.profile.name ?? null
		id.value = account?.profile.id ?? null
	} catch {
		name.value = null
		id.value = null
	}
}

onMounted(() => {
	refresh()
	window.addEventListener('calcite-accounts-changed', refresh)
})
onUnmounted(() => window.removeEventListener('calcite-accounts-changed', refresh))
</script>

<template>
	<button
		class="flex max-w-[11rem] cursor-pointer items-center gap-2 rounded-xl border border-solid border-surface-5 bg-transparent px-2 py-1 text-sm font-medium text-contrast"
		@click="openSignInChoice()"
	>
		<Avatar
			size="20px"
			:src="id ? `https://mc-heads.net/avatar/${id}/64` : 'https://launcher-files.modrinth.com/assets/steve_head.png'"
		/>
		<span class="truncate">{{ name ?? 'Sign in' }}</span>
	</button>
</template>
