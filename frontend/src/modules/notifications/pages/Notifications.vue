<script setup>
import { computed, onMounted, ref } from 'vue'
import { list, markAllRead, markRead, unreadCount } from '../services/notificationService'
import { errorMessage } from '@/shared/utils'
import PaginationBar from '@/shared/components/PaginationBar.vue'

const items = ref([])
const error = ref('')
const loading = ref(true)
const page = ref(0)
const pageSize = ref(20)
const totalElements = ref(0)
const totalPages = ref(0)

async function load() {
  loading.value = true
  error.value = ''
  try {
    const data = await list(page.value, pageSize.value)
    items.value = data.items || []
    totalElements.value = data.totalElements ?? items.value.length
    totalPages.value = data.totalPages ?? (items.value.length ? 1 : 0)
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    loading.value = false
  }
}

function onPageChange(p) {
  page.value = p
  load()
}

function onPageSizeChange(s) {
  pageSize.value = s
  page.value = 0
  load()
}

async function markAll() {
  try {
    await markAllRead()
    await load()
  } catch (e) {
    error.value = errorMessage(e)
  }
}

async function markOne(n) {
  if (n.read) return
  try {
    await markRead(n.id)
    n.read = true
  } catch (e) {
    error.value = errorMessage(e)
  }
}

// The first keyword found in the title picks the icon; anything else gets the bell.
const icons = [
  [/payroll|salary|payslip/i, 'M3 6h18v12H3zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6M6 9v.01M18 15v.01'],
  [/leave|holiday/i, 'M4 5h16v16H4zM8 3v4M16 3v4M4 10h16M9 15l2 2 4-4'],
  [/expense|claim|advance/i, 'M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6'],
  [/interview|applicant|hir/i, 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8M2 21a7 7 0 0 1 14 0M17 8l2 2 3-4'],
  [/checklist|onboard|task/i, 'M9 4h6v3H9zM9 5H5v16h14V5h-4M9 14l2 2 4-4'],
]
const bell = 'M6 9a6 6 0 0 1 12 0c0 7 3 7 3 9H3c0-2 3-2 3-9M10 21h4'
const iconFor = title => icons.find(([word]) => word.test(title))?.[1] ?? bell

function dayLabel(date) {
  const day = new Date(date.getFullYear(), date.getMonth(), date.getDate())
  const now = new Date()
  const age = Math.round((new Date(now.getFullYear(), now.getMonth(), now.getDate()) - day) / 86400000)
  if (age === 0) return 'Today'
  if (age === 1) return 'Yesterday'
  return date.toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' })
}

const groups = computed(() => {
  const result = []
  for (const item of items.value) {
    const date = new Date(item.createdAt)
    const label = dayLabel(date)
    if (result.at(-1)?.label !== label) result.push({ label, items: [] })
    result.at(-1).items.push({ item, time: date.toLocaleTimeString('en-GB', { hour: 'numeric', minute: '2-digit', hour12: true }) })
  }
  return result
})

onMounted(load)
</script>

<template>
  <div>
    <div class="page-head">
      <h1>Notifications</h1>
      <span v-if="unreadCount" class="unread-pill">{{ unreadCount }} unread</span>
      <div class="spacer"></div>
      <button type="button" class="btn" :disabled="!unreadCount" @click="markAll">Mark all as read</button>
    </div>
    <div v-if="error" class="alert" role="alert">{{ error }}</div>
    <p v-if="loading" class="muted">Loading…</p>
    <div v-else-if="!items.length && !error" class="card empty">
      <span class="icon" aria-hidden="true"><svg viewBox="0 0 24 24"><path :d="bell" /></svg></span>
      <strong>You're all caught up</strong>
      <span class="muted">New notifications will appear here.</span>
    </div>

    <section v-for="group in groups" :key="group.label" class="group">
      <h2>{{ group.label }}</h2>
      <ul class="card list">
        <li v-for="{ item, time } in group.items" :key="item.id">
          <button type="button" class="row" :class="{ unread: !item.read }" :title="item.read ? null : 'Mark as read'" @click="markOne(item)">
            <span class="icon" aria-hidden="true"><svg viewBox="0 0 24 24"><path :d="iconFor(item.title)" /></svg></span>
            <span class="text">
              <span class="title">{{ item.title }}</span>
              <span class="message">{{ item.message }}</span>
            </span>
            <span class="meta">
              <time :datetime="item.createdAt">{{ time }}</time>
              <span v-if="!item.read" class="dot"><span class="hidden-text">Unread</span></span>
            </span>
          </button>
        </li>
      </ul>
    </section>

    <div v-if="!loading && totalElements > 10" class="card">
      <PaginationBar
        :page="page"
        :page-size="pageSize"
        :total-elements="totalElements"
        :total-pages="totalPages"
        :loading="loading"
        @update:page="onPageChange"
        @update:page-size="onPageSizeChange"
      />
    </div>
  </div>
</template>

<style scoped>
.unread-pill { padding: 4px 12px; border-radius: 999px; background: var(--primary-tint); color: var(--primary); font-size: 13px; font-weight: 600; white-space: nowrap; }
.group { margin-bottom: 20px; }
.group h2 { margin: 0 0 8px; color: var(--text-muted); font-size: 12px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; }
.list { margin: 0; padding: 0; list-style: none; overflow: hidden; }
.list li + li { border-top: 1px solid var(--border); }
.row { display: flex; align-items: center; gap: 14px; width: 100%; padding: 14px 18px; border: 0; border-left: 3px solid transparent; background: transparent; color: var(--text); font: inherit; text-align: left; cursor: default; }
.row.unread { border-left-color: var(--gold); background: rgb(229 187 104 / 9%); cursor: pointer; }
.row.unread:hover { background: rgb(229 187 104 / 18%); }
.row:focus-visible { outline: 3px solid var(--focus-ring); outline-offset: -3px; }
.icon { display: grid; place-items: center; flex: none; width: 40px; height: 40px; border-radius: 12px; background: var(--table-head-bg); color: var(--text-muted); }
.unread .icon { background: var(--primary); color: var(--gold-on-dark); }
.icon svg { width: 20px; height: 20px; fill: none; stroke: currentColor; stroke-width: 1.7; stroke-linecap: round; stroke-linejoin: round; }
.text { display: grid; gap: 2px; min-width: 0; flex: 1; }
.title { font-weight: 500; }
.unread .title { font-weight: 700; }
.message { color: var(--text-2); font-size: 14px; }
.meta { display: flex; align-items: center; gap: 10px; flex: none; color: var(--text-muted); font-size: 12px; white-space: nowrap; }
.dot { width: 9px; height: 9px; border-radius: 50%; background: var(--gold-strong); }
.hidden-text { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
.empty { display: grid; justify-items: center; gap: 8px; padding: 48px 16px; text-align: center; }
@media (max-width: 560px) {
  .row { align-items: flex-start; gap: 10px; padding: 12px; }
  .meta { flex-direction: column; align-items: flex-end; }
}
</style>
