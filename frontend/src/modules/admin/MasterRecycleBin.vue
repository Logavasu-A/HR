<script setup>
import { onMounted, ref } from 'vue'
import api from '@/shared/api'
import { can } from '@/shared/auth'
import { confirmAction } from '@/shared/confirmation'
import { errorMessage } from '@/shared/utils'
import AppDialog from '@/shared/components/AppDialog.vue'
import PaginationBar from '@/shared/components/PaginationBar.vue'

const types = {
  BRANCH: 'Branches', DEPARTMENT: 'Departments', DESIGNATION: 'Designations',
  SHIFT: 'Shift types', LEAVE_TYPE: 'Leave types', EXPENSE_TYPE: 'Expense types',
  EMPLOYEE: 'Employees', USER: 'Users',
}
const kind = ref('')
const size = ref(20)
const results = ref({ content: [], page: 0, totalElements: 0, totalPages: 0 })
const loading = ref(false)
const error = ref('')
const selected = ref(null)

async function load(page = 0) {
  if (loading.value) return
  loading.value = true
  error.value = ''
  try {
    const params = { page, size: size.value, kind: kind.value || undefined }
    results.value = (await api.get('/recycle-bin', { params })).data
    if (page > 0 && !results.value.content.length) {
      params.page = Math.max(0, results.value.totalPages - 1)
      results.value = (await api.get('/recycle-bin', { params })).data
    }
  } catch (failure) {
    error.value = errorMessage(failure)
  } finally {
    loading.value = false
  }
}

function restore(row) {
  confirmAction({
    title: 'Restore record?',
    message: row.name + ' will return to ' + row.module + '.'
      + (row.kind === 'EMPLOYEE' ? ' Their login stays switched off until you turn it on under Users.' : '')
      + (row.kind === 'USER' ? ' The login stays switched off until you turn it on under Users.' : ''),
    confirmLabel: 'Restore', success: 'Record restored.',
  }, async () => {
    await api.post(`/recycle-bin/${row.kind}/${row.id}/restore`)
    selected.value = null
    await load(results.value.page)
  })
}

const displayTime = value => new Date(value).toLocaleString()
onMounted(() => load())
</script>

<template>
  <section aria-labelledby="recycle-title">
    <header class="page-head"><h1 id="recycle-title">Recycle Bin</h1></header>
    <div class="card pad toolbar">
      <label class="field">Record type
        <select v-model="kind" :disabled="loading" @change="load()">
          <option value="">All record types</option>
          <option v-for="(label, key) in types" :key="key" :value="key">{{ label }}</option>
        </select>
      </label>
    </div>
    <p v-if="error" class="alert" role="alert">{{ error }} <button type="button" class="btn small" @click="load(results.page)">Retry</button></p>
    <div class="table-card" :aria-busy="loading">
      <div class="table-wrapper" tabindex="0" role="region" aria-label="Recycled records">
        <table class="data-table responsive-table data-table--records">
          <thead><tr>
            <th scope="col">Record</th><th scope="col">Record type</th><th scope="col">Code</th>
            <th scope="col">Deleted by</th><th scope="col">Deleted at</th><th scope="col" class="actions-col">Actions</th>
          </tr></thead>
          <tbody>
            <tr v-for="row in results.content" :key="row.kind + ':' + row.id">
              <td data-label="Record"><span class="table-cell-value">{{ row.name }}</span></td>
              <td data-label="Record type"><span class="table-cell-value">{{ row.module }}</span></td>
              <td data-label="Code"><span class="table-cell-value">{{ row.code || '—' }}</span></td>
              <td data-label="Deleted by"><span class="table-cell-value">{{ row.deletedBy }}</span></td>
              <td data-label="Deleted at"><time class="table-cell-value" :datetime="row.deletedAt">{{ displayTime(row.deletedAt) }}</time></td>
              <td class="actions">
                <button class="btn small" type="button" :disabled="loading" @click="selected = row">View</button>
                <button v-if="can('recycle-bin:restore')" class="btn small tonal" type="button" :disabled="loading" @click="restore(row)">Restore</button>
              </td>
            </tr>
            <tr v-if="!results.content.length" class="table-state-row">
              <td class="empty" colspan="6"><p class="table-state-message">{{ loading ? 'Loading records…' : 'No recycled records for this filter.' }}</p></td>
            </tr>
          </tbody>
        </table>
      </div>
      <PaginationBar :page="results.page" :page-size="size" :total-elements="results.totalElements"
        :total-pages="results.totalPages" :loading="loading" @update:page="load"
        @update:page-size="size = $event; load()" />
    </div>
    <AppDialog v-if="selected" :title="selected.name" @dismiss="selected = null">
      <dl class="recycle-details">
        <dt>Record type</dt><dd>{{ selected.module }}</dd>
        <dt>Record ID</dt><dd>{{ selected.id }}</dd>
        <dt>Code</dt><dd>{{ selected.code || '—' }}</dd>
        <dt>Deleted by</dt><dd>{{ selected.deletedBy }}</dd>
        <dt>Deleted at</dt><dd>{{ displayTime(selected.deletedAt) }}</dd>
      </dl>
      <template #footer><button class="btn" type="button" @click="selected = null">Close</button></template>
    </AppDialog>
  </section>
</template>

<style scoped>
.actions .btn + .btn { margin-inline-start: 6px; }
.recycle-details { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 8px 16px; margin: 0; }
.recycle-details dt { font-weight: 600; }
.recycle-details dd { margin: 0; overflow-wrap: anywhere; }
</style>
