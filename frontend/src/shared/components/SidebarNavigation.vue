<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'

const props = defineProps({
  groups: { type: Array, required: true },
  path: { type: Function, required: true },
  profile: { type: Object, default: null },
  platform: Boolean,
  open: Boolean,
})
const emit = defineEmits(['open', 'close', 'navigate'])
const router = useRouter()
const route = useRoute()
const nav = ref(null)
const search = ref(null)
const railSearchButton = ref(null)
const railSearch = ref(null)
const railPanelOpen = ref(false)
const railSearchTop = ref(0)
let railPanelTrigger
const preview = ref(null)
const previewPanel = ref(null)
let previewTrigger
let previewDismissTimer
const toggle = ref(null)
const query = ref('')
const expandedId = ref(null)
const viewport = window.matchMedia('(width < 768px)')
const tabletViewport = window.matchMedia('(768px <= width < 1025px)')
const mobile = ref(viewport.matches)
const tablet = ref(tabletViewport.matches)
const preference = props.platform ? 'hrms_platform_sidebar_collapsed' : 'hrms_workspace_sidebar_collapsed'
const collapsed = ref(localStorage.getItem(preference) === 'true')
const rail = computed(() => tablet.value || (collapsed.value && !mobile.value))
const navId = props.platform ? 'platform-navigation' : 'workspace-navigation'
const previewId = navId + '-module-panel'
const shortcut = /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘ K' : 'Ctrl K'

const icons = {
  dashboard: '<rect x="3" y="3" width="7" height="9" rx="1"/><rect x="14" y="3" width="7" height="5" rx="1"/><rect x="14" y="12" width="7" height="9" rx="1"/><rect x="3" y="16" width="7" height="5" rx="1"/>',
  home: '<path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1z"/>',
  people: '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2m20 0v-2a4 4 0 0 0-3-3.9M16 3.1a4 4 0 0 1 0 7.8"/><circle cx="9" cy="7" r="4"/>',
  organization: '<path d="M3 21h18M5 21V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v16M9 8h1m4 0h1m-6 4h1m4 0h1m-4 9v-5h2v5"/>',
  calendar: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M16 3v4M8 3v4M3 10h18m-12 6 2 2 4-4"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  payroll: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 10h18m-14 5h4"/>',
  hiring: '<rect x="3" y="7" width="18" height="14" rx="2"/><path d="M8 7V5a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2M3 13h18m-9-1v3"/>',
  expense: '<path d="M5 3h14v18l-3-2-4 2-4-2-3 2zM9 8h6m-6 4h6m-6 4h3"/>',
  goal: '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1"/>',
  shield: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>',
  audit: '<rect x="5" y="4" width="14" height="17" rx="2"/><path d="M9 4V2h6v2m-6 6h6m-6 4h6m-6 4h4"/>',
  key: '<circle cx="8" cy="15" r="4"/><path d="m11 12 8-8m-2 2 3 3m-5-1 2 2"/>',
  search: '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 4 4"/>',
  page: '<rect x="5" y="3" width="14" height="18" rx="2"/><path d="M9 8h6m-6 4h6m-6 4h4"/>',

}
const itemIcons = {
  '/dashboard': 'dashboard', '/company-details': 'organization', '/my': 'home',
  '/my/leaves': 'calendar', '/my/attendance': 'clock', '/my/expenses': 'expense',
  '/my/goals': 'goal', '/my/appraisals': 'goal', '/my/payslips': 'payroll',
  '/payroll-runs': 'payroll',
  '/platform/control-tower': 'shield', '/platform/companies': 'organization',
  '/platform/workspace': 'hiring', '/platform/audit': 'audit', '/platform/access': 'key',
}
const sectionIcons = {
  Overview: 'dashboard', 'My space': 'home', 'Core HR': 'people', Leave: 'calendar',
  Attendance: 'clock', Payroll: 'payroll', Recruitment: 'hiring', Expenses: 'expense',
  Performance: 'goal', Workflows: 'audit', Administration: 'shield',
  'Master Data': 'organization',
}
const masterIcons = { Organization: 'organization', Attendance: 'clock', Leave: 'calendar', Payroll: 'payroll', Expenses: 'expense' }
const groupLabels = {
  Leave: 'Leave management', Attendance: 'Attendance', Recruitment: 'Hiring',
  Expenses: 'Expense management', Performance: 'Performance', Administration: 'User access & audit',
}
const branch = (id, title, icon, links) => ({ id, title, icon, links })
const sections = computed(() => props.groups.map(({ name, list }) => {
  const id = name.toLowerCase().replaceAll(' ', '-')
  const icon = sectionIcons[name]
  const direct = item => ({ ...item, id: item.path, icon: itemIcons[item.path] || icon })
  let items = list.map(direct)
  if (name === 'Core HR') {
    items = [
      branch('employees', 'Employees', 'people', list.filter(item => item.path === '/employees')
        .map(item => ({ ...item, title: 'All employees' }))),
      branch('organization', 'Organization', 'organization', list.filter(item => item.path !== '/employees')),
    ].filter(item => item.links.length)
  } else if (name === 'Payroll') {
    const setup = list.filter(item => item.path !== '/payroll-runs')
    items = [...(setup.length ? [branch('salary-setup', 'Salary setup', 'payroll', setup)] : []),
      ...list.filter(item => item.path === '/payroll-runs').map(direct)]
  } else if (name === 'Master Data') {
    items = Object.entries(masterIcons).map(([category, icon]) =>
      branch('master-' + category.toLowerCase(), category + ' masters', icon,
        list.filter(item => item.masterCategory === category)))
      .filter(item => item.links.length)
  } else if (groupLabels[name]) {
    items = [branch(id, groupLabels[name], icon, list)]
  }
  return { id, name, icon, items }
}))

const matches = computed(() => query.value.trim().toLowerCase())
const filtered = computed(() => {
  if (!matches.value) return sections.value
  const hasText = text => text.toLowerCase().includes(matches.value)
  return sections.value.map(section => ({
    ...section,
    items: section.items.flatMap(item => {
      if (hasText(section.name) || hasText(item.title)) return [item]
      const links = item.links?.filter(link => hasText(link.title))
      return links?.length ? [{ ...item, links }] : []
    }),
  })).filter(section => section.items.length)
})
const railModules = computed(() => sections.value.flatMap(section =>
  props.platform || (section.items.length === 1 && !section.items[0].links)
    ? section.items.map(item => ({ id: item.id, title: item.title, icon: item.icon, links: [item] }))
    : [{ id: section.id, title: section.name, icon: section.icon, links: section.items.flatMap(item => item.links || [item]) }],
))

function isCurrent(item) {
  const destination = props.path(item.path)
  return route.path === destination || (['/employees', '/platform/workspace'].includes(item.path)
    && route.path.startsWith(destination + '/'))
}
const isActive = item => item.links ? item.links.some(isCurrent) : isCurrent(item)
const branches = computed(() => sections.value.flatMap(section => section.items).filter(item => item.links))
const activeBranchId = computed(() => branches.value.find(isActive)?.id ?? null)
const isExpanded = item => expandedId.value === item.id
const clearSearch = () => { query.value = '' }
const navigate = () => { closePreview(); closeRailPanel(false); clearSearch(); emit('navigate') }

const cancelPreviewClose = () => clearTimeout(previewDismissTimer)

function closePreview(restoreFocus = false) {
  cancelPreviewClose()
  preview.value = null
  if (restoreFocus) previewTrigger?.focus()
}

function schedulePreviewClose() {
  cancelPreviewClose()
  if (preview.value?.pinned) return
  previewDismissTimer = setTimeout(() => {
    if (!previewPanel.value?.contains(document.activeElement)) closePreview()
  }, 180)
}

async function showPreview(event, module) {
  const pinned = event.type !== 'pointerenter'
  if (!pinned && (event.pointerType === 'touch' || railPanelOpen.value || preview.value?.pinned)) return
  if (event.type === 'click' && preview.value?.pinned && preview.value.id === module.id) {
    closePreview(true)
    return
  }
  closeRailPanel(false)
  cancelPreviewClose()
  const trigger = event.currentTarget
  const anchor = trigger.getBoundingClientRect()
  const left = nav.value.getBoundingClientRect().right
  const top = anchor.bottom + 4
  previewTrigger = trigger
  preview.value = { ...module, pinned, left, top }
  await nextTick()
  if (previewTrigger !== trigger || !previewPanel.value) return
  if (pinned) {
    const panel = previewPanel.value
    const target = panel.querySelector('a[aria-current="page"]') || panel.querySelector('a')
    target?.focus({ preventScroll: true })
  }
}

function leavePreviewFocus(event) {
  if (event.relatedTarget !== previewTrigger && !event.currentTarget.contains(event.relatedTarget)) closePreview()
}

function dismissPreviewOutside(event) {
  if (!preview.value || previewTrigger?.contains(event.target) || previewPanel.value?.contains(event.target)) return
  closePreview()
}

function toggleBranch(item) {
  expandedId.value = isExpanded(item) ? null : item.id
}

function closeRailPanel(restoreFocus = true) {
  if (!railPanelOpen.value) return
  railPanelOpen.value = false
  clearSearch()
  if (restoreFocus) railPanelTrigger?.focus()
}

watch([() => route.path, activeBranchId], ([, id]) => {
  if (id) expandedId.value = id
}, { immediate: true })

// Keep the page you are on visible, however far down the menu it sits.
async function revealCurrent() {
  await nextTick()
  nav.value?.querySelector('a[aria-current="page"]')?.scrollIntoView({ block: 'nearest' })
}
watch([() => route.path, rail, sections], revealCurrent)
onMounted(revealCurrent)

watch([rail, sections, () => route.path], () => closePreview())
watch([rail, () => route.path], () => closeRailPanel(false))

watch(branches, available => {
  if (!available.some(isExpanded)) expandedId.value = null
})

watch(matches, term => {
  if (!term || rail.value) return
  const results = filtered.value.flatMap(section => section.items).filter(item => item.links)
  if (results.length && !results.some(isExpanded)) expandedId.value = results[0].id
})

async function focusNavigation() {
  await nextTick()
  const selected = nav.value?.querySelector('a[aria-current="page"]') || nav.value?.querySelector('.rail-button.nav-active')
  const first = selected || nav.value?.querySelector('a, button')
  first?.focus()
}

async function toggleRail() {
  clearSearch()
  collapsed.value = !collapsed.value
  localStorage.setItem(preference, String(collapsed.value))
  await nextTick()
  toggle.value?.focus()
}

async function focusSearch() {
  closePreview()
  if (rail.value) {
    if (!railPanelOpen.value) railPanelTrigger = document.activeElement
    railSearchTop.value = (railSearchButton.value?.getBoundingClientRect().bottom ?? 0) + 4
    railPanelOpen.value = true
    await nextTick()
    railSearch.value?.focus()
    return
  }
  if (mobile.value) emit('open')
  await nextTick()
  search.value?.focus()
  search.value?.select()
}

function handleShortcut(event) {
  if (event.defaultPrevented || !((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k')) return
  if (document.querySelector('dialog[open]')) return
  event.preventDefault()
  focusSearch()
}

function escapeSearch(event) {
  if (!query.value) return
  event.preventDefault()
  event.stopPropagation()
  clearSearch()
}

function selectSearchResult() {
  const item = filtered.value[0]?.items[0]
  const link = item?.links ? item.links[0] : item
  if (!matches.value || !link) return
  router.push(props.path(link.path))
  navigate()
}

function trapDrawerFocus(event) {
  if (!mobile.value || !props.open) return
  const controls = [...event.currentTarget.querySelectorAll('a[href], button, input')].filter(element =>
    !element.disabled && element.getClientRects().length && element.tabIndex >= 0)
  const first = controls[0]
  const last = controls.at(-1)
  if ((event.shiftKey && document.activeElement === first) || (!event.shiftKey && document.activeElement === last)) {
    event.preventDefault()
    const target = event.shiftKey ? last : first
    target?.focus()
  }
}

function syncViewport() {
  mobile.value = viewport.matches
  tablet.value = tabletViewport.matches
  if (!mobile.value && props.open) emit('close')
}
onMounted(() => {
  viewport.addEventListener('change', syncViewport)
  tabletViewport.addEventListener('change', syncViewport)
  window.addEventListener('keydown', handleShortcut)
  window.addEventListener('resize', closePreviewOnResize)
  document.addEventListener('pointerdown', dismissPreviewOutside)
})
onUnmounted(() => {
  viewport.removeEventListener('change', syncViewport)
  tabletViewport.removeEventListener('change', syncViewport)
  window.removeEventListener('keydown', handleShortcut)
  window.removeEventListener('resize', closePreviewOnResize)
  document.removeEventListener('pointerdown', dismissPreviewOutside)
  closePreview()
})
function closePreviewOnResize() { closePreview() }
defineExpose({ focusNavigation, clearSearch })
</script>

<template>
  <aside class="sidebar hr-sidebar" :class="{ open, 'is-collapsed': rail, 'is-tablet': tablet }" @keydown.tab="trapDrawerFocus">
    <div class="sidebar-brand">
      <img src="/hrms-icon.svg?v=3" :alt="rail ? 'HRMS Human Resources' : ''" width="44" height="44" />
      <span v-if="!rail" class="sidebar-wordmark"><strong>HRMS</strong><small>Human Resources</small></span>
      <button v-if="!tablet" ref="toggle" type="button" class="sidebar-icon-button sidebar-collapse"
        :aria-label="rail ? 'Expand sidebar' : 'Collapse sidebar'"
        :title="rail ? 'Expand sidebar' : 'Collapse sidebar'" :aria-expanded="!rail" :aria-controls="navId" @click="toggleRail">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>
          <path :d="rail ? 'm13 9 3 3-3 3' : 'm16 9-3 3 3 3'"/>
        </svg>
        <svg class="collapse-chevron" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4"
          stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m9 6 6 6-6 6"/></svg>
      </button>
      <button type="button" class="sidebar-icon-button sidebar-close" aria-label="Close navigation menu" @click="emit('close')">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true">
          <path d="m6 6 12 12M18 6 6 18"/>
        </svg>
      </button>
    </div>

    <div class="sidebar-search-area">
      <button v-if="rail" ref="railSearchButton" type="button" class="sidebar-icon-button rail-button"
        aria-label="Search menu" aria-keyshortcuts="Control+k Meta+k" title="Search menu" @click="focusSearch">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"
          aria-hidden="true" v-html="icons.search"></svg>
      </button>
      <form v-else class="sidebar-search" role="search" aria-label="Navigation" @submit.prevent="selectSearchResult">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"
          aria-hidden="true" v-html="icons.search"></svg>
        <input ref="search" v-model="query" type="search" autocomplete="off" aria-label="Search menu"
          aria-keyshortcuts="Control+k Meta+k" placeholder="Search menu" @keydown.esc="escapeSearch" />
        <kbd v-if="!query" aria-hidden="true">{{ shortcut }}</kbd>
      </form>
    </div>

    <nav :id="navId" ref="nav" :aria-label="platform ? 'Platform sidebar' : 'Workspace navigation'"
      @scroll="closePreview()" @keydown.esc="closePreview()">
      <div v-if="rail" class="sidebar-rail">
          <button v-for="module in railModules" :key="module.id" type="button" class="sidebar-icon-button rail-button"
            :class="{ 'nav-active': module.links.some(isCurrent) }" :aria-label="'Open ' + module.title + ' menu'"
            :aria-expanded="preview?.id === module.id" :aria-controls="preview?.id === module.id ? previewId : undefined"
            aria-keyshortcuts="ArrowRight" @pointerenter="showPreview($event, module)" @pointerleave="schedulePreviewClose"
            @keydown.right.prevent="showPreview($event, module)" @click="showPreview($event, module)">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"
              stroke-linejoin="round" aria-hidden="true" v-html="icons[module.icon] || icons.page"></svg>
          </button>
      </div>

      <template v-else>
        <p v-if="matches && !filtered.length" class="sidebar-empty" role="status">No matching pages</p>
        <div v-for="section in filtered" :id="navId + '-section-' + section.id" :key="section.id" class="sidebar-section">
          <h2 class="sidebar-section-title">{{ section.name }}</h2>
          <template v-for="item in section.items" :key="item.id">
            <template v-if="item.links">
              <button type="button" class="sidebar-row" :class="{ 'nav-active': isActive(item) }"
                :aria-expanded="isExpanded(item)" :aria-controls="navId + '-' + item.id"
                @click="toggleBranch(item)">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"
                  stroke-linejoin="round" aria-hidden="true" v-html="icons[item.icon]"></svg>
                <span class="sidebar-label">{{ item.title }}</span>
                <svg class="sidebar-chevron" :class="{ 'is-open': isExpanded(item) }" viewBox="0 0 24 24"
                  fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
                  <path d="m9 5 7 7-7 7" stroke-linecap="round" stroke-linejoin="round"/>
                </svg>
              </button>
              <ul v-show="isExpanded(item)" :id="navId + '-' + item.id" class="sidebar-submenu">
                <li v-for="link in item.links" :key="link.path">
                  <router-link :to="path(link.path)" class="sidebar-row sidebar-child"
                    :class="{ 'nav-active': isCurrent(link) }" :aria-current="isCurrent(link) ? 'page' : undefined"
                    @click="navigate">{{ link.title }}</router-link>
                </li>
              </ul>
            </template>
            <router-link v-else :to="path(item.path)" class="sidebar-row"
              :class="{ 'nav-active': isCurrent(item) }"
              :aria-current="isCurrent(item) ? 'page' : undefined" @click="navigate">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"
                stroke-linejoin="round" aria-hidden="true" v-html="icons[item.icon]"></svg>
              <span class="sidebar-label">{{ item.title }}</span>
            </router-link>
          </template>
        </div>
      </template>
    </nav>

    <div v-if="profile" class="sidebar-footer">
      <component :is="profile.accountLink ? 'router-link' : 'div'" class="sidebar-user-card"
        :to="profile.accountLink" :aria-label="profile.accountLink ? 'Account & security' : undefined"
        :title="profile.name" @click="profile.accountLink && navigate()">
        <span class="sidebar-avatar" :aria-hidden="!rail">{{ profile.initials }}</span>
        <span v-if="!rail" class="sidebar-user-meta">
          <strong>{{ profile.name }}</strong><span>{{ profile.role }}</span>
        </span>
      </component>
    </div>
  </aside>
  <Teleport to="body">
    <nav v-if="preview" :id="previewId" ref="previewPanel" class="rail-preview" :aria-label="preview.title + ' pages'"
      :style="{ left: preview.left + 'px', '--rail-preview-top': preview.top + 'px' }"
      @pointerenter="cancelPreviewClose" @pointerleave="schedulePreviewClose"
      @focusout="leavePreviewFocus" @keydown.esc.stop="closePreview(true)">
      <div class="rail-preview-surface">
        <header class="rail-preview-header">
          <span class="rail-preview-module-icon">
            <svg viewBox="0 0 24 24" aria-hidden="true" v-html="icons[preview.icon] || icons.page"></svg>
          </span>
          <h2>{{ preview.title }}</h2>
        </header>
        <div class="rail-preview-links">
          <router-link v-for="link in preview.links" :key="link.path" :to="path(link.path)"
            :aria-current="isCurrent(link) ? 'page' : undefined" @click="navigate">
            <svg class="rail-preview-page-icon" viewBox="0 0 24 24" aria-hidden="true"
              v-html="icons[itemIcons[link.path]] || icons.page"></svg>
            <span>{{ link.title }}</span>
            <svg class="rail-preview-arrow" viewBox="0 0 24 24" aria-hidden="true">
              <path d="m9 6 6 6-6 6"/>
            </svg>
          </router-link>
        </div>
      </div>
    </nav>
    <template v-if="rail && railPanelOpen">
      <div class="rail-nav-backdrop" aria-hidden="true" @click="closeRailPanel()"></div>
      <nav class="rail-nav-panel" aria-label="Navigation search"
        :style="{ '--rail-search-top': railSearchTop + 'px' }" @keydown.esc.stop="closeRailPanel()">
        <form class="sidebar-search" role="search" @submit.prevent="selectSearchResult">
          <input ref="railSearch" v-model="query" type="search" autocomplete="off" aria-label="Search menu"
            placeholder="Search menu" @keydown.esc="escapeSearch"/>
        </form>
        <p v-if="!filtered.length" class="sidebar-empty" role="status">No matching pages</p>
        <div v-for="section in filtered" :key="section.id" class="sidebar-section">
          <h2 class="sidebar-section-title">{{ section.name }}</h2>
          <router-link v-for="link in section.items.flatMap(item => item.links || [item])" :key="link.path"
            :to="path(link.path)" class="sidebar-row" :class="{ 'nav-active': isCurrent(link) }"
            :aria-current="isCurrent(link) ? 'page' : undefined" @click="navigate">
            {{ link.title }}
          </router-link>
        </div>
      </nav>
    </template>
  </Teleport>
</template>


<style scoped>
.hr-sidebar {
  width: 16.875rem;
  background: linear-gradient(180deg, var(--sb-bg-start), var(--sb-bg-mid), var(--sb-bg-end));
  border-color: var(--sb-border);
  color: var(--sb-text-2);
}
.hr-sidebar.is-collapsed { width: var(--sidebar-rail-width); z-index: 25; }
.sidebar-brand { display: flex; min-height: 64px; align-items: center; justify-content: space-between; gap: 8px; padding: 10px 14px; }
.sidebar-brand img { width: 128px; height: auto; }
.sidebar-search-area { padding: 0 12px 4px; }
.sidebar-search {
  display: flex; align-items: center; gap: 8px; min-height: 38px;
  padding: 0 10px; border: 1px solid var(--sb-border); border-radius: 9px; background: var(--sb-hover); color: var(--sb-muted);
}
.sidebar-search:focus-within { border-color: var(--sb-accent); }
.sidebar-search input {
  min-width: 0; width: 100%; padding: 0; height: 36px; border: 0;
  background: none; box-shadow: none; color: var(--sb-text); outline: none; font: inherit; font-size: 13px;
}
.sidebar-search input::placeholder { color: var(--sb-muted); }
.sidebar-search input::-webkit-search-cancel-button { filter: brightness(0) invert(1); }
.sidebar-search kbd {
  flex: 0 0 auto; padding: 0 5px; border: 1px solid var(--sb-border);
  border-radius: 5px; color: var(--sb-muted); font: inherit; font-size: 11px; line-height: 20px;
}
.hr-sidebar nav, .rail-nav-panel { scrollbar-width: thin; scrollbar-color: var(--sb-border) transparent; }
.hr-sidebar nav { padding: 8px 10px 16px; overscroll-behavior: contain; }
.hr-sidebar nav::-webkit-scrollbar-thumb { background-color: var(--sb-border); }
.sidebar-section + .sidebar-section { margin-top: 13px; }
.sidebar-section-title {
  margin: 0; padding: 4px 10px; color: var(--sb-muted);
  font-size: 10.5px; font-weight: 700; line-height: 1.5; letter-spacing: 0.09em; text-transform: uppercase;
}
.sidebar-row, .sidebar-icon-button {
  display: flex; align-items: center; border: 0; border-radius: 8px; background: transparent;
  color: var(--sb-text-2); font: inherit; text-decoration: none; text-align: left; cursor: pointer;
}
.hr-sidebar .sidebar-row { width: 100%; min-height: 37px; padding: 5px 10px; margin: 1px 0; gap: 8px; font-size: 13.5px; font-weight: 500; }
.sidebar-row:hover, .sidebar-icon-button:hover, .sidebar-user-card:hover { color: var(--sb-text); background: var(--sb-hover); }
.hr-sidebar .nav-active, .hr-sidebar .router-link-exact-active, .rail-nav-panel .nav-active {
  background: var(--sb-active-bg); color: var(--sb-accent);
  box-shadow: inset 0 0 0 1px var(--sb-active-border), inset 2px 0 var(--sb-accent);
}
.hr-sidebar .nav-active, .hr-sidebar .router-link-exact-active { font-weight: 650; }
.sidebar-row svg, .sidebar-icon-button svg, .sidebar-search svg {
  width: 18px; height: 18px; flex: 0 0 auto; color: var(--sb-muted);
}
.nav-active > svg, .router-link-exact-active > svg, .rail-button[aria-expanded="true"] > svg { color: var(--sb-accent); }
.sidebar-label { flex: 1; min-width: 0; overflow-wrap: anywhere; }
.sidebar-row .sidebar-chevron { width: 13px; height: 13px; }
.sidebar-chevron.is-open { transform: rotate(90deg); }
.sidebar-submenu { margin: 1px 0 5px 19px; padding: 0 0 0 10px; list-style: none; border-left: 1px solid var(--sb-border); }
.hr-sidebar .sidebar-child { min-height: 32px; font-size: 13px; }
.sidebar-child[aria-current="page"], .rail-nav-panel .nav-active { position: relative; }
.sidebar-child[aria-current="page"]::after, .rail-nav-panel .nav-active::after {
  content: ''; position: absolute; inset: 50% 7px auto auto; transform: translateY(-50%);
  width: 4px; height: 4px; border-radius: 50%; background: var(--sb-accent);
}
.sidebar-empty { padding: 8px 10px; margin: 0; color: var(--sb-muted); }
.hr-sidebar .sidebar-icon-button { width: 34px; height: 34px; padding: 0; margin: 0; justify-content: center; flex: 0 0 auto; }
.hr-sidebar .sidebar-collapse {
  width: 40px;
  height: 40px;
  border: 1px solid var(--sb-border);
  border-radius: var(--radius-sm);
  background: var(--sb-hover);
  color: var(--sb-muted);
}
.hr-sidebar .sidebar-collapse:hover { background: var(--sb-active-bg); border-color: var(--sb-active-border); }
.hr-sidebar .sidebar-close { display: none; }
.hr-sidebar .rail-button { width: 40px; height: 40px; }
.is-collapsed .sidebar-brand, .is-collapsed .sidebar-search-area { display: flex; justify-content: center; padding-inline: 0; }
.is-collapsed .sidebar-brand { flex-direction: column; flex-shrink: 0; }
.is-collapsed .sidebar-brand img { width: 34px; height: 34px; object-fit: cover; object-position: left; }
.is-collapsed nav { padding-inline: 0; }
.sidebar-rail { display: grid; justify-items: center; gap: 4px; }
.rail-preview {
  position: fixed; z-index: 26; width: min(21rem, calc(100vw - var(--sidebar-rail-width) - 12px));
  top: var(--rail-preview-top);
  padding-left: 8px; color: var(--sb-text);
}
.rail-preview::before {
  content: ''; position: absolute; z-index: -1; left: -22px;
  top: -16px; width: 32px; height: 36px;
}
.rail-preview::after {
  content: ''; position: absolute; left: 4px; top: 10px;
  width: 9px; height: 9px; transform: rotate(45deg); pointer-events: none;
  border-left: 1px solid var(--sb-active-border); border-bottom: 1px solid var(--sb-active-border);
  background: var(--sb-bg-mid);
}
.rail-preview-surface {
  max-height: max(0px, calc(100dvh - var(--rail-preview-top) - 8px));
  overflow-y: auto; overscroll-behavior: contain; scrollbar-width: thin; scrollbar-color: var(--sb-border) transparent;
  padding: 10px; border: 1px solid var(--sb-active-border); border-radius: 13px;
  background: var(--sb-bg-mid); box-shadow: var(--shadow-menu);
}
.rail-preview-header {
  display: flex; align-items: center; gap: 9px; padding: 1px 2px 9px;
  margin-bottom: 8px; border-bottom: 1px solid var(--sb-border);
}
.rail-preview h2 { margin: 0; color: var(--sb-text); font-size: 14px; font-weight: 700; }
.rail-preview svg {
  flex: 0 0 auto; width: 16px; height: 16px; fill: none; stroke: currentColor;
  stroke-width: 1.7; stroke-linecap: round; stroke-linejoin: round;
}
.rail-preview-module-icon {
  display: grid; place-items: center; flex: 0 0 auto; width: 28px; height: 28px;
  border: 1px solid var(--sb-border); border-radius: 7px; color: var(--sb-accent); background: var(--sb-hover);
}
.rail-preview-links {
  display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 6px; min-height: 0;
}
.rail-preview-links a {
  display: flex; align-items: center; gap: 7px; min-height: 41px; padding: 6px 8px;
  border: 1px solid var(--sb-border); border-radius: 8px; background: var(--sb-hover);
  color: var(--sb-text-2); font-size: 12.5px; font-weight: 600; line-height: 1.35; text-decoration: none;
}
.rail-preview-links a span { flex: 1; min-width: 0; overflow-wrap: anywhere; }
.rail-preview-links a:only-child { grid-column: 1 / -1; }
.rail-preview-page-icon, .rail-preview-arrow { color: var(--sb-muted); }
.rail-preview-links .rail-preview-arrow { width: 11px; height: 11px; }
.rail-preview-links a:hover, .rail-preview-links a[aria-current="page"] {
  color: var(--sb-text); border-color: var(--sb-active-border); background: var(--sb-active-bg);
}
.rail-preview-links a[aria-current="page"] { color: var(--sb-accent); box-shadow: inset 2px 0 var(--sb-accent); }
.rail-preview-links a[aria-current="page"] svg { color: var(--sb-accent); }
.rail-preview-links a:focus-visible { outline: 2px solid var(--sb-accent); outline-offset: -2px; }
@media (pointer: coarse) {
  .rail-preview-links a { min-height: var(--tap-target); }
}
.sidebar-footer {
  flex: 0 0 auto; display: flex; align-items: center; gap: 3px; margin: 0 12px;
  padding: 10px 0; border-top: 1px solid var(--sb-border);
}
.sidebar-user-card {
  display: flex; align-items: center; gap: 9px; min-width: 0; flex: 1;
  padding: 4px; border-radius: 8px; color: var(--sb-text); background: var(--sb-hover); text-decoration: none;
}
.sidebar-user-card:hover { background: var(--sb-active-bg); }
.sidebar-avatar {
  display: grid; place-items: center; flex: 0 0 auto; width: 34px; height: 34px;
  border-radius: 50%; background: var(--sb-avatar-bg); color: var(--sb-avatar-text); font-size: 12px; font-weight: 700;
}
.sidebar-user-meta { display: grid; min-width: 0; line-height: 1.4; }
.sidebar-user-meta > * { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.sidebar-user-meta strong { font-size: 13px; font-weight: 650; }
.sidebar-user-meta > span { font-size: 11.5px; color: var(--sb-muted); }
.is-collapsed .sidebar-footer { flex-direction: column; margin-inline: 8px; }
.hr-sidebar :is(a, button):focus-visible { outline: 2px solid var(--sb-accent); outline-offset: -2px; }
.rail-nav-backdrop { position: fixed; inset: 0; z-index: 23; }
.rail-nav-panel {
  position: fixed; z-index: 24; inset: var(--rail-search-top) auto auto calc(var(--sidebar-rail-width) + var(--space-8));
  width: min(17rem, calc(100% - var(--sidebar-rail-width) - var(--space-24)));
  max-height: calc(100dvh - var(--rail-search-top) - var(--space-16)); overflow-y: auto;
  padding: var(--space-12); border: 1px solid var(--sb-border);
  border-radius: var(--radius); background: var(--sb-bg-mid); box-shadow: var(--shadow-menu);
}
.rail-nav-panel .sidebar-row { min-height: var(--tap-target); padding: var(--space-8); overflow-wrap: anywhere; }
.rail-nav-panel a:focus-visible { outline-color: var(--sb-accent); outline-offset: -2px; }
.is-tablet :is(.sidebar-row, .sidebar-icon-button, .sidebar-user-card) { min-height: var(--tap-target); min-width: var(--tap-target); }
.is-tablet.is-collapsed .sidebar-brand { min-height: var(--space-16); }
@media (width < 768px) {
  .hr-sidebar .sidebar-collapse { display: none; }
  .hr-sidebar .sidebar-close { display: inline-flex; width: 44px; height: 44px; }
  .hr-sidebar :is(.sidebar-icon-button, .sidebar-user-card) { min-height: var(--tap-target); min-width: var(--tap-target); }
  .hr-sidebar :is(.sidebar-row, .sidebar-child) { min-height: 44px; }
  .sidebar-brand { min-height: 56px; }
  .sidebar-search input { font-size: 16px; }
}

/* Closed sidebar: the same pine and gold as the open menu, sized so every module stays in view. */
.collapse-chevron { display: none; }
.hr-sidebar.is-collapsed { overflow: visible; box-shadow: 6px 0 18px -12px rgb(3 26 23 / 60%); }
.is-collapsed .sidebar-brand {
  position: relative; min-height: 64px; justify-content: center; padding-block: 8px;
  border-bottom: 1px solid var(--sb-border);
}
.is-collapsed .sidebar-brand img {
  width: 44px; height: 44px; padding: 2px; object-fit: contain; object-position: center;
  border-radius: 50%; background: #fff; box-shadow: 0 0 0 2px var(--sb-accent);
}
.is-collapsed .sidebar-brand .sidebar-collapse {
  position: absolute; z-index: 2; top: 50%; right: -11px; translate: 0 -50%;
  width: 22px; height: 22px; min-width: 0; min-height: 0;
  border: 1px solid var(--sb-accent); border-radius: 50%; background: var(--sb-bg-mid); color: var(--sb-accent);
}
.is-collapsed .sidebar-collapse > svg:not(.collapse-chevron) { display: none; }
.is-collapsed .sidebar-collapse .collapse-chevron { display: block; width: 12px; height: 12px; color: inherit; }
.is-collapsed .sidebar-collapse:hover { background: var(--sb-accent); color: var(--sb-bg-mid); }
.is-collapsed .sidebar-search-area { padding-block: 8px 2px; }
.is-collapsed nav { display: flex; flex-direction: column; padding-block: 4px; scrollbar-width: none; }
/* Buttons share the height available and shrink on short screens instead of being cut off. */
.is-collapsed .sidebar-rail { display: flex; flex: 1; min-height: 0; flex-direction: column; align-items: center; gap: 3px; }
.hr-sidebar.is-collapsed .sidebar-rail .rail-button {
  position: relative; width: 44px; height: auto; min-height: 30px; flex: 0 1 42px; border-radius: 11px;
}
.hr-sidebar.is-collapsed .rail-button > svg { width: 20px; height: 20px; color: var(--sb-text-2); }
.hr-sidebar.is-collapsed .rail-button:is(:hover, [aria-expanded="true"]) > svg { color: var(--sb-accent); }
.hr-sidebar.is-collapsed .rail-button.nav-active { background: var(--sb-active-bg); box-shadow: inset 0 0 0 1px var(--sb-active-border); }
.hr-sidebar.is-collapsed .rail-button.nav-active > svg { color: var(--sb-accent); }
.hr-sidebar.is-collapsed .rail-button.nav-active::before {
  content: ''; position: absolute; left: -14px; top: 20%; bottom: 20%; width: 3px;
  border-radius: 0 3px 3px 0; background: var(--sb-accent);
}
.is-collapsed .sidebar-footer { margin-inline: 8px; padding-block: 8px; }
.is-collapsed .sidebar-user-card { justify-content: center; flex: 0 0 auto; padding: 2px; border-radius: 50%; }
.is-collapsed .sidebar-avatar { box-shadow: 0 0 0 2px var(--sb-accent); }

/* Open and closed menu: the brand row lines up with the top bar and shares its gold line. */
@media (width >= 768px) {
  .hr-sidebar .sidebar-brand { flex-shrink: 0; min-height: 64px; box-shadow: inset 0 -3px 0 var(--sb-accent); border-bottom: 0; }
  .hr-sidebar:not(.is-collapsed) { width: 16rem; border-right: 0; box-shadow: 6px 0 18px -12px rgb(3 26 23 / 60%); }
  .hr-sidebar:not(.is-collapsed) .sidebar-search-area { padding-top: 10px; }
  .hr-sidebar:not(.is-collapsed) .sidebar-collapse { width: 34px; height: 34px; border-radius: 10px; color: var(--sb-accent); }
  .hr-sidebar:not(.is-collapsed) .sidebar-avatar { background: #fff; color: #0d2b26; box-shadow: 0 0 0 2px var(--sb-accent); }
  .hr-sidebar:not(.is-collapsed) .sidebar-user-card { padding: 6px; border-radius: 12px; }
}
/* On shorter screens the headings give way to thin dividers, so more of the menu is in view. */
@media (width >= 768px) and (height < 860px) {
  .hr-sidebar:not(.is-collapsed) .sidebar-section-title {
    position: absolute; width: 1px; height: 1px; padding: 0; overflow: hidden; clip-path: inset(50%); white-space: nowrap;
  }
  .hr-sidebar:not(.is-collapsed) .sidebar-section + .sidebar-section {
    margin-top: 3px; padding-top: 3px; border-top: 1px solid rgb(255 255 255 / 9%);
  }
  .hr-sidebar:not(.is-collapsed) nav .sidebar-row { min-height: 33px; margin-block: 0; }
}

/* One badge for the open and closed menu. */
.hr-sidebar .sidebar-brand img {
  flex: none; width: 44px; height: 44px; padding: 2px; object-fit: contain; object-position: center;
  border-radius: 50%; background: #fff; box-shadow: 0 0 0 2px var(--sb-accent);
}
.sidebar-wordmark { display: grid; flex: 1; min-width: 0; margin-inline-start: 11px; line-height: 1.15; }
.sidebar-wordmark strong { font-family: var(--font-title); font-size: 1.25rem; letter-spacing: .06em; color: #fff; }
.sidebar-wordmark small {
  font-size: .5625rem; font-weight: 700; letter-spacing: .16em; text-transform: uppercase;
  white-space: nowrap; color: var(--sb-accent);
}

/* The page you are on inside a group is solid gold; its parent is only softly tinted. */
.hr-sidebar:not(.is-collapsed) button.sidebar-row.nav-active {
  border-color: rgb(255 255 255 / 14%); background: rgb(255 255 255 / 8%); color: #fff; box-shadow: none;
}
.hr-sidebar .sidebar-child.nav-active[aria-current="page"],
.hr-sidebar .sidebar-child.nav-active[aria-current="page"]:hover {
  border-color: #f3dfa6;
  background: linear-gradient(135deg, #f7e7b4 0%, #dfbb68 45%, #b98d3a 100%);
  color: #241a05; font-weight: 700;
  box-shadow: inset 0 1px 0 rgb(255 255 255 / 55%), 0 6px 14px -8px rgb(223 187 104 / 75%);
}
.hr-sidebar .sidebar-child[aria-current="page"]::after { background: #241a05; }
</style>
