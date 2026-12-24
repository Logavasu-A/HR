<script setup>
// The grouped View / Create / Edit / Delete chooser used by the Roles form,
// laid out like the one in Access management.
import { computed, ref } from 'vue'
import { grants } from '@/shared/auth'
import { modulePermission } from '@/shared/pageAccess'
import { resources } from '@/modules'
import PermissionTree from './PermissionTree.vue'
import { actionLabel, buildPermissionTree, moduleLabels } from './permissionHierarchy'

const props = defineProps({
  modelValue: { type: Array, default: () => [] },
  catalog: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue'])
const filter = ref('')

const scopeLabels = {
  'scope:department': 'Own department', 'scope:branch': 'Own branch',
  'scope:direct-reports': 'Direct reports', 'scope:self': 'Own records only',
}
const scopes = computed(() => props.catalog.filter(value => value.startsWith('scope:')))
const scope = computed(() => props.modelValue.find(value => value.startsWith('scope:')) || '')
const fullAccess = computed(() => props.modelValue.includes('*'))

// Same list of grants Access management offers for a role.
const operations = computed(() => props.catalog.filter(permission =>
  !permission.startsWith('scope:') && !permission.endsWith('*')
  && (!permission.endsWith(':write') || permission.startsWith('employee-bank:'))))
const tree = computed(() => buildPermissionTree(resources, moduleLabels, operations.value, filter.value))
const chosen = computed(() => operations.value.filter(checked).length)

function checked(permission) {
  if (modulePermission(permission)) return props.modelValue.includes(permission)
  if (permission.startsWith('employee-bank:') || permission === 'sensitive:approve') {
    return props.modelValue.includes(permission)
  }
  return grants(props.modelValue, permission)
}

function toggle(permission, selected) {
  // A shared grant such as "leave:write" is first spelled out, so one action can be changed.
  const module = permission.split(':')[0]
  const legacy = [module + ':write', module + ':approve', module + ':*']
  let values = props.modelValue
  if (legacy.some(value => values.includes(value))) {
    const explicit = operations.value.filter(value => value.startsWith(module + ':') && grants(values, value))
    values = [...values.filter(value => !legacy.includes(value)), ...explicit]
  }
  const next = new Set(values)
  if (selected) next.add(permission)
  else next.delete(permission)
  emit('update:modelValue', [...next])
}

function setFullAccess(selected) {
  const rest = props.modelValue.filter(value => value !== '*')
  emit('update:modelValue', selected ? [...rest, '*'] : rest)
}

function setScope(value) {
  const rest = props.modelValue.filter(item => !item.startsWith('scope:'))
  emit('update:modelValue', value ? [...rest, value] : rest)
}
</script>

<template>
  <div class="role-picker">
    <div class="role-picker-top">
      <label class="role-picker-field">Record access
        <select :value="scope" @change="setScope($event.target.value)">
          <option value="">Whole company</option>
          <option v-for="value in scopes" :key="value" :value="value">{{ scopeLabels[value] || value }}</option>
        </select>
      </label>
      <label class="role-picker-field">Find a page or action
        <input v-model="filter" type="search" placeholder="e.g. leave, delete" @keydown.enter.prevent />
      </label>
    </div>
    <p v-if="scope" class="role-picker-note">A limited record access uses the employee linked to the account.</p>
    <label v-if="catalog.includes('*')" class="role-picker-full">
      <input type="checkbox" :checked="fullAccess" @change="setFullAccess($event.target.checked)" />
      <span><strong>Full access</strong> Every page and action, including ones added later.</span>
    </label>
    <p class="role-picker-note" role="status">
      {{ fullAccess ? 'Full access is on.' : `${chosen} ${chosen === 1 ? 'action' : 'actions'} selected` }}
    </p>
    <p v-if="filter.trim() && !tree.length" role="status">No matching pages or actions.</p>
    <PermissionTree :nodes="tree" :searching="Boolean(filter.trim())">
      <template #actions="{ page }">
        <div class="role-picker-actions">
          <label v-for="permission in page.permissions" :key="permission" class="role-picker-chip" :title="permission">
            <input type="checkbox" :checked="fullAccess || checked(permission)" :disabled="fullAccess"
              :aria-label="page.title + ' ' + actionLabel(permission)"
              @change="toggle(permission, $event.target.checked)" />
            {{ actionLabel(permission) }}
          </label>
        </div>
      </template>
    </PermissionTree>
  </div>
</template>

<style scoped>
.role-picker { display: grid; gap: 10px; min-inline-size: 0; }
.role-picker p { margin: 0; }
.role-picker-top { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(14rem, 100%), 1fr)); gap: 12px; }
.role-picker-field { display: grid; gap: 6px; margin: 0; min-inline-size: 0; }
.role-picker-field :is(input, select, .input-icon-wrap) { inline-size: 100%; max-inline-size: none; }
.role-picker-note { color: var(--muted); font-size: .875rem; }
.role-picker-full {
  display: flex; align-items: center; gap: 10px; margin: 0; padding: 10px 12px; cursor: pointer;
  border: 1px solid var(--gold-strong); border-radius: var(--radius-sm);
  background: color-mix(in srgb, var(--gold) 14%, var(--card-bg));
}
.role-picker-full strong { display: block; }
.role-picker-actions { display: flex; flex-wrap: wrap; gap: 10px; }
.role-picker-chip {
  display: inline-flex; align-items: center; gap: 7px; margin: 0; padding: 6px 10px; cursor: pointer;
  border-radius: 6px; background: var(--primary-tint); font-weight: 500;
}
.role-picker-chip:has(input:checked) { box-shadow: inset 0 0 0 1px var(--primary); }
.role-picker-chip:has(input:disabled) { cursor: default; opacity: .7; }
.role-picker input[type="checkbox"] { inline-size: 1rem; block-size: 1rem; min-block-size: 0; flex: none; margin: 0; }
</style>
