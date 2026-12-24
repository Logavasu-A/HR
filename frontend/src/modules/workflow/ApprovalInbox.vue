<script setup>
import DatePicker from '@/shared/components/DatePicker.vue'
import { computed, onMounted, ref } from 'vue'
import api from '@/shared/api'
import { errorMessage, pretty } from '@/shared/utils'
import DataTable from '@/shared/components/DataTable.vue'
import { confirmRun } from '@/shared/confirmation'

const inbox = ref({ items: [], reminders: [], delegatable: [] })
const delegations = ref({ modules: [], candidates: [], entries: [] })
const busy = ref(false)
const error = ref('')
const notice = ref('')
const reminder = ref('')
const draft = ref({ module: '', delegateId: '', expiresAt: '', reason: '' })
const decision = ref(null)
const remarks = ref('')
const filter = ref('')
const columns = [
  { key: 'title', label: 'Request' }, { key: 'subject', label: 'Employee or requester' },
  { key: 'detail', label: 'Details' }, { key: 'received', label: 'Submitted' },
]
const dateLabel = value => value ? new Date(value).toLocaleString() : '—'
const items = computed(() => inbox.value.items
  .filter(row => !filter.value || row.kind === filter.value)
  .map(row => ({ ...row, received: dateLabel(row.created_at) }))
  .sort((left, right) => (left.created_at || '9999').localeCompare(right.created_at || '9999')))
const endpoints = {
  leave: '/leave/applications', expense: '/expense/claims', advance: '/expense/advances',
  access: '/admin/access', role: '/admin/access/roles',
}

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
  const [requests, assignments] = await Promise.all([api.get('/me/workflow/inbox'), api.get('/me/workflow/delegations')])
  inbox.value = requests.data
  delegations.value = assignments.data
}

function choose(row, approved) {
  decision.value = { row, approved }
  remarks.value = ''
}

function decide() {
  run(async () => {
    const { row, approved } = decision.value
    const access = ['access', 'role'].includes(row.kind)
    await api.post(`${endpoints[row.kind]}/${row.id}/${access ? 'decision' : approved ? 'approve' : 'reject'}`,
      access ? { approved } : { remarks: remarks.value })
    decision.value = null
    await load()
    notice.value = approved ? 'Request approved.' : 'Request rejected.'
  })
}

function scheduleReminder() {
  run(async () => {
    await api.post('/me/workflow/reminder', { dueAt: new Date(reminder.value).toISOString() })
    reminder.value = ''
    await load()
    notice.value = 'In-app reminder scheduled.'
  })
}

function delegate() {
  run(async () => {
    await api.post('/me/workflow/delegations', {
      ...draft.value, delegateId: Number(draft.value.delegateId), expiresAt: new Date(draft.value.expiresAt).toISOString(),
    })
    draft.value = { module: '', delegateId: '', expiresAt: '', reason: '' }
    await load()
    notice.value = 'Delegation saved.'
  })
}

function revoke(id) {
  const entry = delegations.value.entries.find(item => item.id === id)
  confirmRun({
    title: 'Revoke delegation?',
    message: (entry?.delegate || 'This person') + ' will no longer be able to approve requests for you.',
    confirmLabel: 'Revoke', danger: true,
  }, { run, error, notice }, async () => {
    await api.delete(`/me/workflow/delegations/${id}`)
    await load()
    notice.value = 'Delegation revoked.'
  })
}

onMounted(() => run(load))
</script>

<template>
  <div class="workflow-page">
    <header class="page-head"><h1>Approval inbox</h1></header>
    <p v-if="error" class="workflow-error" role="alert">{{ error }}</p>
    <p v-if="notice" role="status">{{ notice }}</p>
    <section class="card workflow-panel">
      <h2>Pending requests</h2>
      <div class="workflow-fields">
        <label>Request type
          <select v-model="filter"><option value="">All requests</option>
            <option value="leave">Leave</option><option value="expense">Expense claims</option><option value="advance">Employee advances</option>
            <option value="access">User access</option><option value="role">Role access</option>
          </select>
        </label>
        <button type="button" class="btn" :disabled="busy" @click="run(load)">Refresh</button>
      </div>
      <DataTable :columns="columns" :rows="items" :loading="busy && !items.length" :row-key="row => row.kind + row.id"
        aria-label="Pending requests" empty-text="No pending requests you can review.">
        <template #actions="{ row }">
          <button v-if="row.can_approve" type="button" class="btn small" :disabled="busy" @click="choose(row, true)">Approve</button>
          <button v-if="row.can_reject" type="button" class="btn small" :disabled="busy" @click="choose(row, false)">Reject</button>
        </template>
      </DataTable>
      <form v-if="decision" class="workflow-fields" @submit.prevent="decide">
        <strong>{{ decision.approved ? 'Approve' : 'Reject' }} {{ decision.row.title }} for {{ decision.row.subject }}?</strong>
        <label v-if="['leave', 'expense'].includes(decision.row.kind)">Remarks<input v-model="remarks" maxlength="500" /></label>
        <button class="btn primary" :disabled="busy">Confirm</button>
        <button type="button" class="btn" @click="decision = null">Cancel</button>
      </form>
    </section>
    <section class="card workflow-panel">
      <h2>Reminder</h2>
      <p v-if="inbox.reminders.length">Scheduled for {{ dateLabel(inbox.reminders[0].due_at) }}.</p>
      <form class="workflow-fields" @submit.prevent="scheduleReminder">
        <label>Remind me at<DatePicker v-model="reminder" type="datetime-local" required /></label>
        <button class="btn" :disabled="busy">Schedule in-app reminder</button>
      </form>
    </section>
    <section v-if="delegations.modules.length || delegations.entries.length" class="card workflow-panel">
      <h2>Approval delegation</h2>
      <form v-if="delegations.modules.length" class="workflow-fields" @submit.prevent="delegate">
        <label>Module
          <select v-model="draft.module" required>
            <option value="">Select module</option><option v-for="module in delegations.modules" :key="module" :value="module">{{ pretty(module) }}</option>
          </select>
        </label>
        <label>Delegate
          <select v-model="draft.delegateId" required>
            <option value="">Select colleague</option>
            <option v-for="user in delegations.candidates" :key="user.id" :value="String(user.id)">{{ user.username }}</option>
          </select>
        </label>
        <label>Expires at<DatePicker v-model="draft.expiresAt" type="datetime-local" required /></label>
        <label>Reason<input v-model="draft.reason" maxlength="300" required /></label>
        <button class="btn primary" :disabled="busy">Delegate approvals</button>
      </form>
      <article v-for="entry in delegations.entries" :key="entry.id" class="workflow-row">
        <div><strong>{{ pretty(entry.module) }} · {{ entry.delegator }} → {{ entry.delegate }}</strong>
          <small>{{ entry.revoked_at ? 'Revoked' : `Until ${dateLabel(entry.expires_at)}` }} · {{ entry.reason }}</small>
        </div>
        <button v-if="entry.outgoing && !entry.revoked_at && new Date(entry.expires_at) > new Date()" type="button"
          class="btn small" :disabled="busy" @click="revoke(entry.id)">Revoke</button>
      </article>
    </section>
  </div>
</template>
