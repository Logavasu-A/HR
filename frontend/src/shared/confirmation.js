import { shallowRef } from 'vue'

export const confirmation = shallowRef(null)

/** Confirms an action on a page that reports problems and results through its own error and notice refs. */
export function confirmRun(options, { run, error, notice }, action) {
  confirmAction(options, async () => {
    await run(action)
    if (error.value) throw new Error(error.value)
    if (notice?.value) {
      confirmation.value.success = notice.value
      notice.value = ''
    }
  })
}

export function confirmAction(options, execute) {
  if (!confirmation.value) confirmation.value = { ...options, execute }
}
