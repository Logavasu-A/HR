<script setup>
import DatePicker from '@/shared/components/DatePicker.vue'
import { computed, ref, watch } from 'vue'
import api from '@/shared/api'
import { can } from '@/shared/auth'
import { errorMessage, pretty } from '@/shared/utils'
import DataTable from '@/shared/components/DataTable.vue'
import ReportPrintPreview from '@/shared/components/ReportPrintPreview.vue'
import { authorizeReportPrint, canPrintReport } from '@/shared/reportPrintAccess'
import { useWorkspace } from '@/shared/workspaceContext'

const dateToday = () => new Date().toLocaleDateString('sv-SE')
const today = dateToday()
const workspace = useWorkspace()
const definitions = [
  ['attendance', 'Attendance', '/attendance/report', ['date', 'status', 'records', 'hours']],
  ['attendance-history', 'Employee attendance history', '/attendance/report/employee-history', ['date', 'status', 'check_in', 'check_out', 'hours']],
  ['leave', 'Leave balance', '/leave/report', ['leaveType', 'allocated', 'used', 'balance']],
  ['core', 'Headcount', '/core/headcount-report', ['department', 'branch', 'status', 'employees']],
  ['payroll', 'Payroll summary', '/payroll/report', ['period_year', 'period_month', 'status', 'slip_count', 'total_net', 'currency']],
]
const available = computed(() => definitions.filter(([key]) => can((key === 'attendance-history' ? 'attendance' : key) + ':read')))
const report = ref(available.value[0]?.[0] || '')
const selected = computed(() => available.value.find(([key]) => key === report.value))
const columns = computed(() => (selected.value?.[3] || []).map(key => ({ key, label: key === 'leaveType' ? 'Leave type' : pretty(key) })))
const from = ref(today.slice(0, 7) + '-01')
const to = ref(today)
const date = ref(today)
const employeeId = ref('')
const employeeSearch = ref('')
const employees = ref([])
const status = ref('all')
const year = ref(Number(today.slice(0, 4)))
const rows = ref([])
const busy = ref(false)
const ran = ref(false)
const error = ref('')
const printReport = ref(null)
const printing = ref(false)
const printModule = computed(() => report.value === 'attendance-history' ? 'attendance' : report.value)
const appliedFilters = ref('')
const employeeReport = computed(() => ['leave', 'attendance-history'].includes(report.value))
let queryRevision = 0

async function loadEmployees(search = '') {
  const revision = ++queryRevision
  try {
    const module = report.value === 'leave' ? 'leave' : 'attendance'
    const result = await api.get(`/${module}/report/employees`, { params: { search } })
    if (revision === queryRevision) employees.value = result.data
  } catch (failure) {
    if (revision === queryRevision) error.value = errorMessage(failure)
  }
}

watch(report, () => {
  rows.value = []
  ran.value = false
  error.value = ''
  queryRevision++
  employeeId.value = ''
  employeeSearch.value = ''
  employees.value = []
  if (employeeReport.value) loadEmployees()
})

if (employeeReport.value) loadEmployees()

async function runReport() {
  if (!selected.value || busy.value) return
  busy.value = true
  error.value = ''
  rows.value = []
  ran.value = false
  const config = selected.value
  const employee = employees.value.find(row => String(row.id) === employeeId.value)
  const employeeLabel = employee ? `${employee.name} · ${employee.employee_code}` : `Employee #${employeeId.value}`
  const params = {
    attendance: { from: from.value, to: to.value }, leave: { date: date.value, employeeId: employeeId.value },
    'attendance-history': { from: from.value, to: to.value, employeeId: employeeId.value },
    core: { status: status.value }, payroll: { year: year.value },
  }[report.value]
  const filters = {
    attendance: `${params.from} to ${params.to}`,
    'attendance-history': `${employeeLabel} · ${params.from} to ${params.to}`,
    leave: `${employeeLabel} · As of ${params.date}`,
    core: params.status === 'all' ? 'All employment statuses' : pretty(params.status),
    payroll: `Year ${params.year}`,
  }[report.value]
  try {
    const response = await api.get(config[2], { params })
    if (selected.value === config) {
      rows.value = response.data
      appliedFilters.value = filters
      ran.value = true
    }
  } catch (failure) {
    if (selected.value === config) error.value = errorMessage(failure)
  } finally { busy.value = false }
}

async function preparePrint() {
  if (printing.value || !canPrintReport(printModule.value, workspace)) return
  const module = printModule.value
  const snapshot = {
    title: selected.value[1], filters: appliedFilters.value, columns: columns.value,
    rows: rows.value, landscape: report.value === 'payroll',
  }
  printing.value = true
  try {
    await authorizeReportPrint(module, workspace)
    printReport.value = snapshot
  } catch (failure) {
    error.value = errorMessage(failure)
  } finally {
    printing.value = false
  }
}

function csv() {
  const encode = value => {
    let text = String(value ?? '')
    if (typeof value === 'string' && /^[\s\uFEFF]*[=+@-]|^[\t\r\n]/.test(text)) text = "'" + text
    return '"' + text.replaceAll('"', '""') + '"'
  }
  const lines = [columns.value.map(column => encode(column.label)), ...rows.value.map(row => columns.value.map(column => encode(row[column.key])))]
  const url = URL.createObjectURL(new Blob([lines.map(line => line.join(',')).join('\r\n')], { type: 'text/csv;charset=utf-8' }))
  const link = document.createElement('a')
  link.href = url
  link.download = `${report.value}-report.csv`
  link.click()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}
</script>

<template>
  <div class="workflow-page">
    <header class="page-head"><h1>Reports</h1></header>
    <p v-if="!available.length">No reports are available for your current access.</p>
    <section v-else class="card workflow-panel">
      <form class="workflow-fields" @submit.prevent="runReport">
        <label>Report
          <select v-model="report" :disabled="busy">
            <option v-for="[key, title] in available" :key="key" :value="key">{{ title }}</option>
          </select>
        </label>
        <template v-if="employeeReport">
          <label>Find employee<input v-model="employeeSearch" type="search" @change="loadEmployees(employeeSearch)" /></label>
          <label>Employee
            <select v-model="employeeId" required><option value="">Select employee</option>
              <option v-for="employee in employees" :key="employee.id" :value="String(employee.id)">{{ employee.name }} · {{ employee.employee_code }}</option>
            </select>
          </label>
        </template>
        <template v-if="report === 'attendance' || report === 'attendance-history'">
          <label>From<DatePicker v-model="from" type="date" required /></label>
          <label>To<DatePicker v-model="to" type="date" :min="from" required /></label>
        </template>
        <label v-else-if="report === 'leave'">As of<DatePicker v-model="date" type="date" required /></label>
        <label v-else-if="report === 'core'">Employment status
          <select v-model="status"><option value="all">All statuses</option>
            <option v-for="value in ['ACTIVE','INACTIVE','LEFT']" :key="value" :value="value">{{ pretty(value) }}</option>
          </select>
        </label>
        <label v-else>Year<input v-model.number="year" type="number" min="1900" max="2200" required /></label>
        <button class="btn primary" :disabled="busy">Run report</button>
        <button v-if="rows.length" type="button" class="btn" @click="csv">Export CSV</button>
        <button v-if="rows.length && canPrintReport(printModule, workspace)" type="button" class="btn" :disabled="printing" @click="preparePrint">Print all filtered results</button>
      </form>
      <p v-if="error" class="workflow-error" role="alert">{{ error }}</p>
      <DataTable v-if="ran || busy" :columns="columns" :rows="rows" :loading="busy"
        :row-key="row => JSON.stringify(row)" :aria-label="selected?.[1]" empty-text="No records match the filters." />
    </section>
    <ReportPrintPreview v-if="printReport" :report="printReport" @close="printReport = null" />
  </div>
</template>
