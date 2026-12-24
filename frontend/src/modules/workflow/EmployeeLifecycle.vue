<script setup>
import DatePicker from '@/shared/components/DatePicker.vue'
import { computed, onMounted, ref } from 'vue'
import api from '@/shared/api'
import { can } from '@/shared/auth'
import { errorMessage, pretty } from '@/shared/utils'
import { confirmRun } from '@/shared/confirmation'

const employees = ref([])
const records = ref([])
const tasks = ref([])
const selectedId = ref(null)
const busy = ref(false)
const error = ref('')
const notice = ref('')
const confirmExit = ref(false)
const draft = ref({ employeeId: '', kind: 'ONBOARDING', effectiveDate: new Date().toLocaleDateString('sv-SE') })
const task = ref({ category: 'OTHER', title: '' })
const selected = computed(() => records.value.find(row => row.id === selectedId.value))
const editable = computed(() => selected.value && !selected.value.completed_at && can('core:update'))
const displayDate = value => value ? new Date(value).toLocaleString() : '—'

async function run(action) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  notice.value = ''
  try { await action() }
  catch (failure) { error.value = errorMessage(failure) }
  finally { busy.value = false }
}

async function load() {
  records.value = (await api.get('/core/lifecycle')).data
  if (selectedId.value != null) tasks.value = (await api.get(`/core/lifecycle/${selectedId.value}/tasks`)).data
}

function choose(id) {
  run(async () => { selectedId.value = id; confirmExit.value = false; await load() })
}

function start() {
  run(async () => {
    const { data } = await api.post('/core/lifecycle', { ...draft.value, employeeId: Number(draft.value.employeeId) })
    selectedId.value = data.id
    confirmExit.value = false
    await load()
    notice.value = 'Employee checklist created.'
  })
}

function addTask() {
  run(async () => {
    await api.post(`/core/lifecycle/${selectedId.value}/tasks`, task.value)
    task.value.title = ''
    await load()
  })
}

function saveTask(item, completed) {
  run(async () => {
    await api.put(`/core/lifecycle/${selectedId.value}/tasks/${item.id}`, { completed, note: item.note })
    await load()
  })
}

function complete() {
  const leaving = selected.value?.kind === 'OFFBOARDING'
  confirmRun({
    title: 'Complete checklist?',
    message: leaving ? 'The checklist will be closed, and the linked accounts will be switched off and signed out.'
      : 'The checklist will be closed and its tasks can no longer be changed.',
    confirmLabel: 'Complete checklist', danger: leaving,
  }, { run, error, notice }, async () => {
    await api.put(`/core/lifecycle/${selectedId.value}/complete`)
    await load()
    notice.value = 'Employee checklist completed.'
  })
}

onMounted(() => run(async () => {
  await load()
  if (can('core:create')) employees.value = (await api.get('/core/employees')).data
}))
</script>

<template>
  <div class="workflow-page">
    <header class="page-head"><h1>Employee lifecycle</h1></header>
    <p v-if="error" class="workflow-error" role="alert">{{ error }}</p>
    <p v-if="notice" role="status">{{ notice }}</p>
    <section v-if="can('core:create')" class="card workflow-panel">
      <h2>New checklist</h2>
      <form class="workflow-fields" @submit.prevent="start">
        <label>Employee
          <select v-model="draft.employeeId" required>
            <option value="">Select employee</option>
            <option v-for="employee in employees.filter(item => item.status !== 'LEFT')" :key="employee.id" :value="String(employee.id)">
              {{ employee.fullName }} · {{ employee.employeeCode }}
            </option>
          </select>
        </label>
        <label>Workflow
          <select v-model="draft.kind"><option value="ONBOARDING">Onboarding</option><option value="OFFBOARDING">Offboarding</option></select>
        </label>
        <label>Effective date<DatePicker v-model="draft.effectiveDate" type="date" required /></label>
        <button class="btn primary" :disabled="busy">Create checklist</button>
      </form>
    </section>
    <section class="card workflow-panel">
      <h2>Checklists</h2>
      <p v-if="!records.length && !busy">No employee checklists yet.</p>
      <article v-for="row in records" :key="row.id" class="workflow-row">
        <div><strong>{{ row.employee_name }} · {{ pretty(row.kind) }}</strong>
          <small>{{ row.employee_code }} · {{ row.effective_date }} · {{ row.completed_tasks }}/{{ row.tasks }} tasks</small>
        </div>
        <button type="button" class="btn small" :disabled="busy" @click="choose(row.id)">{{ row.completed_at ? 'View completed' : 'Open checklist' }}</button>
      </article>
    </section>
    <section v-if="selected" class="card workflow-panel">
      <h2>{{ selected.employee_name }} · {{ pretty(selected.kind) }}</h2>
      <p v-if="selected.completed_at">Completed {{ displayDate(selected.completed_at) }}</p>
      <article v-for="item in tasks" :key="item.id" class="workflow-row">
        <div><strong>{{ item.title }}</strong>
          <small>{{ pretty(item.category) }} · {{ item.completed_at ? `Completed by ${item.completed_by}` : 'Open' }}</small>
          <label v-if="editable" class="workflow-note">Note or reference
            <input v-model="item.note" maxlength="300" @change="saveTask(item, Boolean(item.completed_at))" />
          </label>
          <small v-else-if="item.note">{{ item.note }}</small>
        </div>
        <button v-if="editable" type="button" class="btn small" :disabled="busy" @click="saveTask(item, !item.completed_at)">
          {{ item.completed_at ? 'Reopen task' : 'Mark complete' }}
        </button>
      </article>
      <form v-if="!selected.completed_at && can('core:create')" class="workflow-fields" @submit.prevent="addTask">
        <label>Task type<select v-model="task.category">
          <option v-for="category in ['DOCUMENT','ASSET','ACCESS','CLEARANCE','OTHER']" :key="category" :value="category">{{ pretty(category) }}</option>
        </select></label>
        <label>Task name<input v-model="task.title" maxlength="160" required /></label>
        <button class="btn" :disabled="busy">Add task</button>
      </form>
      <div v-if="editable && tasks.length && tasks.every(item => item.completed_at)" class="workflow-fields">
        <label v-if="selected.kind === 'OFFBOARDING'"><input v-model="confirmExit" type="checkbox" />
          Deactivate linked accounts and revoke their sessions
        </label>
        <button type="button" class="btn primary" :disabled="busy || (selected.kind === 'OFFBOARDING' && (!confirmExit || !can('admin:update')))"
          @click="complete">Complete checklist</button>
      </div>
    </section>
  </div>
</template>
