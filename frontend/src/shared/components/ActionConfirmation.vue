<script setup>
import { ref, useId, watch, onBeforeUnmount } from 'vue'
import { useRoute } from 'vue-router'
import { confirmation } from '@/shared/confirmation'
import { errorMessage } from '@/shared/utils'
import AppDialog from './AppDialog.vue'

const route = useRoute()
const busy = ref(false)
const answer = ref('')
const failure = ref('')
const notice = ref('')
const fieldId = useId()
let noticeTimer

watch(() => route.fullPath, () => { if (!busy.value) dismiss() })
onBeforeUnmount(() => clearTimeout(noticeTimer))

function dismiss() {
  if (busy.value) return
  confirmation.value = null
  answer.value = ''
  failure.value = ''
}

async function submit() {
  if (busy.value || !confirmation.value) return
  const action = confirmation.value
  if (action.ask?.required && !String(answer.value).trim()) {
    failure.value = 'Enter a value to continue.'
    return
  }
  busy.value = true
  failure.value = ''
  try {
    await action.execute(action.ask?.number ? Number(answer.value) : answer.value)
    clearTimeout(noticeTimer)
    notice.value = action.success || 'Changes saved.'
    noticeTimer = setTimeout(() => { notice.value = '' }, 4000)
  } catch (error) {
    failure.value = errorMessage(error)
    return
  } finally {
    busy.value = false
    if (!failure.value) dismiss()
  }
}
</script>

<template>
  <AppDialog v-if="confirmation" :title="confirmation.title" form :busy="busy" @dismiss="dismiss" @submit="submit">
    <div class="confirmation-copy">
      <svg v-if="confirmation.danger" width="24" height="24" viewBox="0 0 24 24" fill="none"
        stroke="currentColor" stroke-width="1.7" aria-hidden="true">
        <path d="M12 3 2 20h20L12 3Zm0 6v5m0 2v1" />
      </svg>
      <p v-if="confirmation.message">{{ confirmation.message }}</p>
    </div>
    <p v-if="failure" class="alert" role="alert">{{ failure }}</p>
    <div v-if="confirmation.ask" class="field">
      <label :for="fieldId">{{ confirmation.ask.label }}</label>
      <input :id="fieldId" v-model="answer" :type="confirmation.ask.number ? 'number' : 'text'"
        :min="confirmation.ask.min" :max="confirmation.ask.max"
        :step="confirmation.ask.integer ? 1 : 'any'" :required="confirmation.ask.required" :disabled="busy" />
    </div>
    <template #footer>
      <button type="button" class="btn" :disabled="busy" @click="dismiss">Cancel</button>
      <button type="submit" class="btn" :class="confirmation.danger ? 'danger' : 'primary'" :disabled="busy">
        {{ busy ? 'Working…' : confirmation.confirmLabel || 'Confirm' }}
      </button>
    </template>
  </AppDialog>
  <Teleport to="body">
    <p v-if="notice" class="confirmation-notice" role="status">{{ notice }}</p>
  </Teleport>
</template>

<style scoped>
.confirmation-copy { display: flex; align-items: flex-start; gap: 10px; }
.confirmation-copy p { margin: 0; }
.confirmation-copy svg { flex: none; color: var(--danger); }
.confirmation-copy + .field { margin-top: 12px; }
.confirmation-notice {
  position: fixed; inset: auto 16px 16px auto; z-index: 1100; margin: 0;
  max-inline-size: calc(100% - 32px); padding: 10px 14px; border-radius: var(--radius-sm);
  color: var(--card-bg); background: var(--primary); box-shadow: var(--shadow-menu);
}
</style>
