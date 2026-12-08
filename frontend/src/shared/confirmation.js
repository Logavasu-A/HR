import { shallowRef } from 'vue'

export const confirmation = shallowRef(null)

export function confirmAction(options, execute) {
  if (!confirmation.value) confirmation.value = { ...options, execute }
}
