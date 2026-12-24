<script setup>
import { computed, onMounted, onBeforeUnmount } from 'vue'
import { auth } from '@/shared/auth'
import { useWorkspace } from '@/shared/workspaceContext'
import { getPath, money } from '@/shared/utils'
import AppDialog from './AppDialog.vue'

const props = defineProps({ report: { type: Object, required: true } })
defineEmits(['close'])
const workspace = useWorkspace()
const company = computed(() => workspace.owner ? workspace.companyName : auth.user?.companyName || auth.user?.companyCode)
const generated = new Date().toLocaleString()
const print = () => window.print()
let pageStyle

onMounted(() => {
  pageStyle = document.createElement('style')
  pageStyle.textContent = `@page {
    size: A4 ${props.report.landscape ? 'landscape' : 'portrait'};
    margin: 12mm;
    @bottom-right { content: "Page " counter(page) " of " counter(pages); font-size: 9pt; }
  }
  @media print {
    html, body, .modal.printable[open], .printable .modal-panel, .printable .modal-body {
      background: white;
    }
  }`
  document.head.append(pageStyle)
})
onBeforeUnmount(() => pageStyle?.remove())

function cell(row, column) {
  const value = props.report.flat ? row[column.key] : getPath(row, column.key)
  return value == null || value === '' ? '—' : column.money ? money(value) : value
}
</script>

<template>
  <AppDialog title="Print preview" printable @dismiss="$emit('close')">
    <article class="report-document">
      <header class="report-header">
        <img src="/hrms-logo-v3.svg?v=2" alt="HRMS" width="135" height="36" />
        <div>
          <strong v-if="company">{{ company }}</strong>
          <h2>{{ report.title }}</h2>
        </div>
      </header>
      <p class="report-meta">{{ report.filters }} · {{ report.rows.length }} {{ report.rows.length === 1 ? 'record' : 'records' }} · {{ generated }}</p>
      <div class="report-table">
        <table>
          <thead><tr>
            <th v-for="column in report.columns" :key="column.key" scope="col"
              :class="{ num: column.align === 'right' || column.money }">{{ column.label }}</th>
          </tr></thead>
          <tbody>
            <tr v-for="(row, index) in report.rows" :key="row.id ?? index">
              <td v-for="column in report.columns" :key="column.key"
                :class="{ num: column.align === 'right' || column.money }">{{ cell(row, column) }}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </article>
    <template #footer>
      <button type="button" class="btn" @click="$emit('close')">Close</button>
      <button type="button" class="btn primary" @click="print">Print / save as PDF</button>
    </template>
  </AppDialog>
</template>

<style scoped>
.report-header { display: flex; align-items: center; flex-wrap: wrap; gap: 12px 20px; }
.report-header h2 { margin: 3px 0 0; }
.report-meta { color: var(--muted); margin: 10px 0 16px; }
.report-table { overflow-x: auto; }
.report-table :is(th, td) { height: auto; padding: 6px 8px; white-space: normal; overflow-wrap: anywhere; }
.report-table thead th { position: static; }
@media print {
  .report-document { font-size: 10pt; print-color-adjust: exact; }
  .report-header { break-inside: avoid; }
  .report-table { overflow: visible; }
  .report-table table { table-layout: fixed; font-size: 9pt; }
  .report-table th:first-child:not(:only-child) { width: 24%; }
  .report-table thead { display: table-header-group; }
  .report-table tr { height: auto; break-inside: avoid; }
}
</style>
