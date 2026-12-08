<script setup>
import { confirmAction } from '@/shared/confirmation'
import { onMounted, ref } from 'vue'
import * as payroll from '../services/payrollService'
import { useWorkspace } from '@/shared/workspaceContext'
import { errorMessage, money, MONTHS, periodLabel, pretty } from '@/shared/utils'
import SlipModal from '@/shared/components/SlipModal.vue'
import DataTable from '@/shared/components/DataTable.vue'
import ActionMenu from '@/shared/components/ActionMenu.vue'
import PaginationBar from '@/shared/components/PaginationBar.vue'
import ReportPrintPreview from '@/shared/components/ReportPrintPreview.vue'
import { auth } from '@/shared/auth'
import { canAccessPage } from '@/shared/pageAccess'
import { authorizeReportPrint, canPrintReport } from '@/shared/reportPrintAccess'

const workspace = useWorkspace()
const { api, can } = workspace
const canRun = action => workspace.owner ? can('payroll:' + action) : canAccessPage('/payroll-runs', 'payroll:' + action)
const runColumns = [
  { key: 'periodYear', label: 'Period', nowrap: true },
  { key: 'status', label: 'Status', badge: true },
  { key: 'slipCount', label: 'Slips', align: 'right' },
  { key: 'totalNet', label: 'Total net pay', money: true },
]

const slipColumns = [
  { key: 'employee.employeeCode', label: 'Employee' },
  { key: 'paymentDays', label: 'Paid days', align: 'right' },
  { key: 'lwpDays', label: 'Unpaid days', align: 'right' },
  { key: 'grossPay', label: 'Gross', money: true },
  { key: 'totalDeduction', label: 'Deductions', money: true },
  { key: 'netPay', label: 'Net pay', money: true },
]

const now = new Date()
const year = ref(now.getFullYear())
const month = ref(now.getMonth() + 1)

const runs = ref([])
const runsPage = ref(0)
const runsSize = ref(20)
const runsTotal = ref(0)
const runsPages = ref(0)

const selected = ref(null)
const slips = ref([])
const slipsPage = ref(0)
const slipsSize = ref(20)
const slipsTotal = ref(0)
const slipsPages = ref(0)

const openSlip = ref(null)
const skipped = ref([])
const error = ref('')
const busy = ref(false)
const printReport = ref(null)

async function loadRuns() {
  const data = await payroll.listRuns(runsPage.value, runsSize.value, api)
  if (Array.isArray(data)) {
    runs.value = data
    runsTotal.value = data.length
    runsPages.value = data.length ? 1 : 0
  } else {
    runs.value = data.content || []
    runsTotal.value = data.totalElements ?? runs.value.length
    runsPages.value = data.totalPages ?? (runs.value.length ? 1 : 0)
  }
}

async function loadSlips(run) {
  if (!run) return
  const data = await payroll.listSlips(run.id, slipsPage.value, slipsSize.value, api)
  if (Array.isArray(data)) {
    slips.value = data
    slipsTotal.value = data.length
    slipsPages.value = data.length ? 1 : 0
  } else {
    slips.value = data.content || []
    slipsTotal.value = data.totalElements ?? slips.value.length
    slipsPages.value = data.totalPages ?? (slips.value.length ? 1 : 0)
  }
}

async function showSlips(run) {
  selected.value = run
  slipsPage.value = 0
  await loadSlips(run)
}

const onRunsPage = (p) => guarded(async () => { runsPage.value = p; await loadRuns() })
const onRunsSize = (s) => guarded(async () => { runsSize.value = s; runsPage.value = 0; await loadRuns() })
const onSlipsPage = (p) => guarded(async () => { slipsPage.value = p; await loadSlips(selected.value) })
const onSlipsSize = (s) => guarded(async () => { slipsSize.value = s; slipsPage.value = 0; await loadSlips(selected.value) })

async function guarded(fn) {
  busy.value = true
  error.value = ''
  try {
    await fn()
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    busy.value = false
  }
}

const calculate = () => guarded(async () => {
  const data = await payroll.createRun(Number(year.value), Number(month.value), api)
  skipped.value = data.skipped || []
  await loadRuns()
  await showSlips(data)
})

const submit = (run) => confirmAction({
  title: 'Submit payroll?',
  message: `Submit payroll for ${periodLabel(run.periodYear, run.periodMonth)}. Slips become final and employees are notified.`,
  confirmLabel: 'Submit payroll', success: 'Payroll submitted.',
}, async () => {
  await payroll.submitRun(run.id, api)
  await guarded(async () => {
    await loadRuns()
    if (selected.value?.id === run.id) await showSlips(runs.value.find((r) => r.id === run.id))
  })
})

const remove = (run) => confirmAction({
  title: 'Delete draft payroll?',
  message: `The draft run for ${periodLabel(run.periodYear, run.periodMonth)} and its slips will be permanently deleted.`,
  confirmLabel: 'Delete draft', danger: true, success: 'Draft payroll deleted.',
}, async () => {
  await payroll.deleteRun(run.id, api)
  if (selected.value?.id === run.id) {
    selected.value = null
    slips.value = []
  }
  await guarded(loadRuns)
})

function runMenuItems(row) {
  const items = [{ label: 'View slips', onClick: () => guarded(() => showSlips(row)) }]
  if (row.status === 'DRAFT' && canRun('submit')) {
    items.push({ label: 'Submit', onClick: () => submit(row) })
  }
  if (row.status === 'DRAFT' && canRun('delete')) {
    items.push({ label: 'Delete', danger: true, onClick: () => remove(row) })
  }
  return items
}

function prepareRegister(all) {
  const run = selected.value
  const page = slipsPage.value
  if (!run || busy.value || !canPrintReport('payroll', workspace)) return
  return guarded(async () => {
    await authorizeReportPrint('payroll', workspace)
    const list = all ? await payroll.listAllSlips(run.id, api) : await payroll.listSlips(run.id, page, slipsSize.value, api)
    const rows = Array.isArray(list) ? list : list.content
    if (selected.value?.id !== run.id || !rows.length) return
    const currency = workspace.owner ? workspace.companyDetails?.currency : auth.user?.companyCurrency
    printReport.value = {
      title: 'Salary register',
      filters: [periodLabel(run.periodYear, run.periodMonth), pretty(run.status),
        currency, all ? 'All slips in this run' : `Table page ${page + 1}`].filter(Boolean).join(' · '),
      columns: slipColumns.map(column => column.key === 'employee.employeeCode' ? { ...column, key: 'employeeLabel' } : column),
      rows: rows.map(row => ({ ...row, employeeLabel: [row.employee?.employeeCode, row.employee?.fullName].filter(Boolean).join(' · ') })),
      landscape: true,
    }
  })
}

onMounted(() => guarded(loadRuns))
</script>

<template>
  <div>
    <div class="page-head"><h1>Payroll runs</h1></div>
    <div v-if="error" class="alert">{{ error }}</div>

    <div v-if="canRun('create')" class="card pad toolbar">
      <div class="field">
        <label for="pr-month">Month</label>
        <select id="pr-month" v-model="month">
          <option v-for="(m, i) in MONTHS" :key="m" :value="i + 1">{{ m }}</option>
        </select>
      </div>
      <div class="field">
        <label for="pr-year">Year</label>
        <input id="pr-year" v-model="year" type="number" min="2000" max="2100" />
      </div>
      <button class="btn primary" :disabled="busy" aria-describedby="payroll-calculate-note"
        @click="calculate">{{ busy ? 'Working…' : 'Calculate payroll' }}</button>
      <small id="payroll-calculate-note" class="control-note payroll-calculate-note">
        Calculating creates draft salary slips for every active employee with a salary assignment.
        You can recalculate a month as often as needed until it is submitted.
      </small>
    </div>

    <div v-if="skipped.length" class="alert warn">
      Left out of the last calculation:
      <ul><li v-for="s in skipped" :key="s">{{ s }}</li></ul>
    </div>

    <DataTable
      :columns="runColumns"
      :rows="runs"
      :selected-id="selected?.id ?? null"
      empty-text="No payroll runs yet."
      aria-label="Payroll runs"
    >
      <template #cell-periodYear="{ row }">{{ periodLabel(row.periodYear, row.periodMonth) }}</template>
      <template #cell-status="{ row }"><span :class="`badge ${row.status.toLowerCase()}`">{{ pretty(row.status) }}</span></template>
      <template #cell-totalNet="{ row }">{{ money(row.totalNet) }}</template>
      <template #actions="{ row }">
        <ActionMenu :items="runMenuItems(row)" />
      </template>
      <template #footer>
        <PaginationBar
          v-if="runsTotal > 0"
          :page="runsPage"
          :page-size="runsSize"
          :total-elements="runsTotal"
          :total-pages="runsPages"
          :loading="busy"
          @update:page="onRunsPage"
          @update:page-size="onRunsSize"
        />
      </template>
    </DataTable>

    <template v-if="selected">
      <h2 class="section">Salary slips · {{ periodLabel(selected.periodYear, selected.periodMonth) }}</h2>
      <div v-if="slips.length && canPrintReport('payroll', workspace)" class="register-actions">
        <button class="btn small" type="button" :disabled="busy" @click="prepareRegister(false)">Print current page</button>
        <button class="btn small" type="button" :disabled="busy" @click="prepareRegister(true)">Print all filtered results</button>
      </div>
      <DataTable
        :columns="slipColumns"
        :rows="slips"
        empty-text="No slips in this run."
        aria-label="Salary slips"
      >
        <template #cell-employee.employeeCode="{ row }">{{ row.employee.employeeCode }} · {{ row.employee.fullName }}</template>
        <template #cell-grossPay="{ row }">{{ money(row.grossPay) }}</template>
        <template #cell-totalDeduction="{ row }">{{ money(row.totalDeduction) }}</template>
        <template #cell-netPay="{ row }">{{ money(row.netPay) }}</template>
        <template #actions="{ row }">
          <ActionMenu :items="[{ label: 'View payslip', onClick: () => (openSlip = row) }]" />
        </template>
        <template #footer>
          <PaginationBar
            v-if="slipsTotal > 0"
            :page="slipsPage"
            :page-size="slipsSize"
            :total-elements="slipsTotal"
            :total-pages="slipsPages"
            :loading="busy"
            @update:page="onSlipsPage"
            @update:page-size="onSlipsSize"
          />
        </template>
      </DataTable>
    </template>

    <SlipModal v-if="openSlip" :slip="openSlip" @close="openSlip = null" />
    <ReportPrintPreview v-if="printReport" :report="printReport" @close="printReport = null" />
  </div>
</template>

<style scoped>
.payroll-calculate-note { align-self: center; max-width: 55ch; }
.register-actions { display: flex; flex-wrap: wrap; gap: 8px; margin-block-end: 12px; }
</style>
