<template>
	<Teleport to="body">
		<div
			v-if="signInChoiceOpen"
			class="fixed inset-0 z-[9999] flex items-center justify-center bg-black/60 p-4"
			@click.self="close()"
		>
			<div
				class="flex w-full max-w-md flex-col gap-4 rounded-2xl border border-solid border-surface-5 bg-bg-raised p-5 text-primary"
			>
				<div class="flex items-center justify-between">
					<span class="text-lg font-bold text-contrast">Sign in to Minecraft</span>
					<button
						class="cursor-pointer border-0 bg-transparent text-xl text-secondary"
						@click="close()"
					>
						&times;
					</button>
				</div>
				<div class="flex flex-col gap-2 rounded-xl bg-button-bg p-3">
					<span class="font-semibold text-contrast">Microsoft account</span>
					<span class="text-sm text-secondary">
						Play online with your purchased Minecraft account.
					</span>
					<Button v-if="!pasteStage" color="brand" :disabled="busy" @click="microsoftLogin()">
						<LogInIcon /> Sign in with Microsoft
					</Button>
					<template v-else>
						<span class="text-sm">
							Sign in in the browser. When you reach a blank page, copy its address and paste it
							here.
						</span>
						<div class="flex gap-2">
							<input
								v-model="pastedLink"
								class="min-w-0 flex-1 rounded-xl bg-bg px-3 py-2"
								placeholder="Paste address"
								@keyup.enter="finishPaste()"
							/>
							<Button color="brand" :disabled="!pastedLink" @click="finishPaste()">Done</Button>
						</div>
					</template>
				</div>
				<div class="flex flex-col gap-2 rounded-xl bg-button-bg p-3">
					<span class="font-semibold text-contrast">Offline account</span>
					<span class="text-sm text-secondary">
						Pick any username. Online-only servers won't accept it.
					</span>
					<div class="flex gap-2">
						<input
							v-model="offlineName"
							class="min-w-0 flex-1 rounded-xl bg-bg px-3 py-2"
							maxlength="16"
							placeholder="Offline username"
							@keyup.enter="addOffline()"
						/>
						<Button :disabled="offlineName.trim().length < 3" @click="addOffline()">
							Play offline
						</Button>
					</div>
				</div>
			</div>
		</div>
	</Teleport>
</template>

<script setup lang="ts">
import { LogInIcon } from '@modrinth/assets'
import { Button, injectNotificationManager } from '@modrinth/ui'
import { ref } from 'vue'

import { handleSevereError } from '@/composables/use-error.js'
import {
	add_offline_account,
	begin_mobile_login,
	finish_mobile_login,
	is_mobile,
	login as login_flow,
	set_default_user,
} from '@/helpers/auth'
import { notifyAccountsChanged, signInChoiceOpen } from '@/platform/signin-choice'

const { handleError } = injectNotificationManager()

const busy = ref(false)
const pasteStage = ref(false)
const pastedLink = ref('')
const offlineName = ref('')

function close() {
	signInChoiceOpen.value = false
	pasteStage.value = false
	pastedLink.value = ''
}

async function done(account?: { profile: { id: string } } | null) {
	if (account) {
		await set_default_user(account.profile.id).catch(handleError)
		notifyAccountsChanged()
		close()
	}
}

async function microsoftLogin() {
	if (await is_mobile().catch(() => false)) {
		await begin_mobile_login().catch(handleSevereError)
		pasteStage.value = true
		return
	}
	busy.value = true
	const loggedIn = await login_flow().catch(handleSevereError)
	busy.value = false
	await done(loggedIn)
}

async function finishPaste() {
	const loggedIn = await finish_mobile_login(pastedLink.value).catch(handleSevereError)
	await done(loggedIn)
}

async function addOffline() {
	const created = await add_offline_account(offlineName.value).catch(handleError)
	if (created) {
		offlineName.value = ''
		await done(created)
	}
}
</script>
