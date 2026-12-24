<script setup>
import DatePicker from '@/shared/components/DatePicker.vue'
import { computed, onMounted, ref, watch } from 'vue'
import { auth, can, grants } from '@/shared/auth'
import api from '@/shared/api'
import { errorMessage } from '@/shared/utils'
import { confirmRun } from '@/shared/confirmation'
import { resources, selfResources } from '@/modules'
import PermissionTree from './PermissionTree.vue'
import { actionLabel, buildPermissionTree, moduleLabels as labels } from './permissionHierarchy'
import { canAccessPage, modulePermission, pagePath } from '@/shared/pageAccess'
import { masterCategories } from '@/shared/masterData'

const tabs = [['roles', 'Role permissions'], ['users', 'User access'], ['review', 'Access review']]
const templates = {
  'HR manager': ['dashboard:read', 'core:read', 'core:create', 'core:update', 'attendance:read', 'leave:read', 'leave:approve', 'leave:reject'],
  'Recruiter': ['recruitment:read', 'recruitment:create', 'recruitment:update', 'recruitment:hire'],
  'Payroll operator': ['payroll:read', 'payroll:create', 'payroll:update'],
  Employee: ['scope:self'],
}
const tab = ref('roles')
const roles = ref([])
const users = ref([])
const catalog = ref([])
const roleId = ref('')
const roleName = ref('')
const roleDescription = ref('')
const roleValues = ref([])
const originalRole = ref([])
const comparisonId = ref('')
const roleReason = ref('')
const userId = ref('')
const userAccess = ref(null)
const changes = ref({})
const reason = ref('')
const expiry = ref('')
const nextRoleId = ref('')
const assignmentReason = ref('')
const history = ref({ changes: [], roleChanges: [], activeOverrides: [], canReview: false })
const userFilter = ref('')
const userRoleFilter = ref('')
const statusFilter = ref('')
const filter = ref('')
const busy = ref(false)
const loadingUser = ref(false)
const confirming = ref(false)
const error = ref('')
const notice = ref('')
let userRequest = 0

const operations = computed(() => catalog.value.filter(permission =>
  !permission.startsWith('scope:') && !permission.endsWith('*')
  && (!permission.endsWith(':write') || permission.startsWith('employee-bank:'))
  && (!permission.endsWith(':approve') || modulePermission(permission)
    || ['leave:approve', 'expense:approve', 'sensitive:approve'].includes(permission))))
// payroll:approve and performance:approve are role grants without a user override.
const roleOperations = computed(() => [...new Set([
  ...operations.value,
  ...catalog.value.filter(permission => permission.endsWith(':approve') && !modulePermission(permission)),
])])
const permissionTree = computed(() => buildPermissionTree(resources, labels,
  tab.value === 'roles' ? roleOperations.value : operations.value, filter.value))
const viewingOwnAccess = computed(() => userId.value !== '' && userId.value === String(auth.user?.id))
const userEditRestriction = computed(() => {
  if (viewingOwnAccess.value) return 'Another company administrator must change your access.'
  if (!can('admin:update')) return 'Your account can view access. Administration → Edit is required to change another user’s permissions.'
  return ''
})
const editUser = computed(() => Boolean(userAccess.value && !userEditRestriction.value))
const editRole = computed(() => roleId.value ? can('admin:update') : can('admin:create'))
const userSelection = computed(() => users.value.find(user => String(user.id) === userId.value))
function matchesSelects(user) {
  return (!userRoleFilter.value || String(user.role?.id) === userRoleFilter.value)
    && (!statusFilter.value || String(user.active) === statusFilter.value)
}
const availableUsers = computed(() => {
  const keyword = userFilter.value.trim().toLowerCase()
  return users.value.filter(user => String(user.id) === userId.value || (
    matchesSelects(user)
    && `${user.username} ${user.email || ''} ${user.employee?.fullName || ''}`.toLowerCase().includes(keyword)
  ))
})
// Suggestions shown under Find users; names that start with the typed text come first.
const userMatches = computed(() => {
  const keyword = userFilter.value.trim().toLowerCase()
  if (!keyword && !userRoleFilter.value && !statusFilter.value) return []
  const starts = user => [user.username, user.employee?.fullName]
    .some(value => value?.toLowerCase().startsWith(keyword))
  return users.value
    .filter(matchesSelects)
    .filter(user => `${user.username} ${user.email || ''} ${user.employee?.fullName || ''}`.toLowerCase().includes(keyword))
    .sort((first, second) => starts(second) - starts(first))
})
const filtering = computed(() => Boolean(userFilter.value.trim() || userRoleFilter.value || statusFilter.value))
// Do not leave a user selected who is excluded by the new filter, unless that would discard unsaved changes.
watch([userRoleFilter, statusFilter], () => {
  const selected = userSelection.value
  if (!selected || matchesSelects(selected) || userDelta.value.length || busy.value) return
  userId.value = ''
  chooseUser()
})
function pickUser(user) {
  if (!user || busy.value) return
  userId.value = String(user.id)
  userFilter.value = ''
  chooseUser()
}
const sensitiveRoles = computed(() => roles.value.map(role => ({
  name: role.name,
  grants: operations.value.filter(permission => (/^(admin|payroll|employee-bank|sensitive|recycle-bin|master-data|reports):/
    .test(modulePermission(permission) || permission) || (modulePermission(permission) && masterCategories[pagePath(permission)]))
    && !role.permissions.some(value => value.startsWith('scope:')) && held(role.permissions, permission)),
})).filter(role => role.grants.length))
const roleDelta = computed(() => ({
  added: roleValues.value.filter(permission => !originalRole.value.includes(permission)),
  removed: originalRole.value.filter(permission => !roleValues.value.includes(permission)),
}))
const userDelta = computed(() => Object.entries(changes.value).map(([permission, effect]) => ({ permission, effect })))
const affectedUsers = computed(() => users.value.filter(user => String(user.role?.id) === roleId.value).length)
const comparison = computed(() => {
  const other = roles.value.find(role => String(role.id) === comparisonId.value)
  if (!other) return []
  return operations.value.filter(permission => held(roleValues.value, permission) !== held(other.permissions, permission))
})
function inRecordScope(permission) {
  const scope = userAccess.value.recordScope
  if (scope === 'COMPANY') return true
  if (!['DEPARTMENT', 'BRANCH', 'DIRECT_REPORTS'].includes(scope)) return false
  if (permission === 'reports:print' || permission === 'master-data:read') return true
  const [module, action] = (modulePermission(permission) || permission).split(':')
  return (action === 'read' && ['core', 'attendance', 'leave', 'expense', 'performance'].includes(module))
    || (['approve', 'reject'].includes(action) && ['leave', 'expense'].includes(module))
}

const previewPermissions = computed(() => {
  if (!userAccess.value) return []
  const permissions = new Set(userAccess.value.effective)
  for (const [permission, effect] of Object.entries(changes.value)) {
    permissions.delete(permission)
    permissions.delete('!' + permission)
    if (effect === 'DENY') permissions.add('!' + permission)
    const role = userAccess.value.rolePermissions
    if (inRecordScope(permission) && (effect === 'ALLOW' || (effect === 'INHERIT'
      && (modulePermission(permission) ? role.includes(permission) : held(role, permission))))) {
      permissions.add(permission)
    }
  }
  return [...permissions]
})

const visiblePages = computed(() => {
  if (!userAccess.value) return []
  const visible = permission => held(previewPermissions.value, permission)
  return [
    ...(visible('dashboard:read') ? ['Dashboard'] : []),
    ...(userSelection.value?.employee?.id
      ? ['Home', ...selfResources.map(resource => resource.title), 'My payslips'] : []),
    ...resources.filter(resource => canAccessPage(resource.path, resource.perm + ':read', previewPermissions.value))
      .map(resource => resource.title),
    ...(canAccessPage('/attendance-summary', 'attendance:read', previewPermissions.value) ? ['Monthly summary'] : []),
    ...(canAccessPage('/payroll-runs', 'payroll:read', previewPermissions.value) ? ['Payroll runs'] : []),
    ...(auth.user?.workflows ? ['Approval inbox',
      ...(['core', 'attendance', 'leave', 'payroll'].some(module => visible(module + ':read')) ? ['Reports'] : []),
      ...(visible('core:read') ? ['Employee lifecycle'] : []),
    ] : []),
    ...(visible('admin:read') ? ['Access management'] : []),
    ...(visible('recycle-bin:read') ? ['Recycle Bin'] : []),
  ]
})

function chooseRole() {
  const role = roles.value.find(row => String(row.id) === roleId.value)
  roleName.value = role?.name || ''
  roleDescription.value = role?.description || ''
  originalRole.value = [...(role?.permissions || [])]
  roleValues.value = [...originalRole.value]
  roleReason.value = ''
  confirming.value = false
}

function startRole(name, permissions, description = '') {
  roleId.value = ''
  chooseRole()
  roleName.value = name
  roleDescription.value = description
  roleValues.value = [...permissions]
}

async function chooseUser() {
  const revision = ++userRequest
  userAccess.value = null
  changes.value = {}
  nextRoleId.value = ''
  assignmentReason.value = ''
  reason.value = ''
  expiry.value = ''
  confirming.value = false
  if (!userId.value) { loadingUser.value = false; return }
  loadingUser.value = true
  try {
    const response = await api.get(`/admin/users/${userId.value}/access`)
    if (revision === userRequest) userAccess.value = response.data
  } catch (failure) {
    if (revision === userRequest) error.value = errorMessage(failure)
  } finally {
    if (revision === userRequest) loadingUser.value = false
  }
}

function normalizeRoleGroup(permission) {
  const module = permission.split(':')[0]
  const legacy = [module + ':write', module + ':approve', module + ':*']
  if (!legacy.some(value => roleValues.value.includes(value))) return
  const explicit = roleOperations.value.filter(value => value.startsWith(module + ':') && grants(roleValues.value, value))
  roleValues.value = [...new Set([...roleValues.value.filter(value => !legacy.includes(value)), ...explicit])]
}

function toggleRolePermission(permission, selected) {
  normalizeRoleGroup(permission)
  const values = new Set(roleValues.value)
  if (selected) values.add(permission)
  else values.delete(permission)
  roleValues.value = [...values]
  confirming.value = false
}

function setScope(value) {
  roleValues.value = roleValues.value.filter(permission => !permission.startsWith('scope:'))
  if (value) roleValues.value.push(value)
  confirming.value = false
}

function expandWildcard() {
  roleValues.value = [...new Set([
    ...roleValues.value.filter(permission => permission !== '*'),
    ...roleOperations.value.filter(permission => !modulePermission(permission)
      && !/^(employee-bank|recycle-bin|reports|master-data):/.test(permission)
      && permission !== 'sensitive:approve'),
  ])]
}

const activeOverride = permission => userAccess.value?.overrides.find(row => row.permission === permission)
const overrideChoice = permission => changes.value[permission] || activeOverride(permission)?.effect || 'INHERIT'
const modulePermissions = key => operations.value.filter(permission => permission.startsWith(key + ':'))

function allowModule(key) {
  if (!editUser.value || busy.value) return
  const next = { ...changes.value }
  for (const permission of modulePermissions(key).filter(inRecordScope)) {
    if (activeOverride(permission)?.effect === 'ALLOW') delete next[permission]
    else next[permission] = 'ALLOW'
  }
  changes.value = next
  confirming.value = false
}

function selectOverride(permission, effect) {
  const current = activeOverride(permission)?.effect || 'INHERIT'
  const next = { ...changes.value }
  if (effect === current) delete next[permission]
  else next[permission] = effect
  changes.value = next
  confirming.value = false
}

function held(values, permission) {
  const parent = modulePermission(permission)
  if (parent) return canAccessPage(pagePath(permission), parent, values)
  return (permission.startsWith('employee-bank:') || permission === 'sensitive:approve')
    ? values.includes(permission) && !values.includes('!' + permission)
    : grants(values, permission)
}

function effective(permission) { return held(previewPermissions.value, permission) }

function roleChecked(permission) {
  return modulePermission(permission) ? roleValues.value.includes(permission) : held(roleValues.value, permission)
}

async function run(action) {
  if (busy.value) return
  error.value = ''
  notice.value = ''
  busy.value = true
  try { await action() }
  catch (failure) { error.value = errorMessage(failure) }
  finally { busy.value = false }
}

async function loadHistory() {
  history.value = (await api.get('/admin/access')).data
}

function openTab(value) {
  if (busy.value) return
  tab.value = value
  confirming.value = false
  filter.value = ''
  if (value === 'review') run(loadHistory)
}

function saveRole() {
  run(async () => {
    const values = { name: roleName.value.trim(), description: roleDescription.value, permissions: roleValues.value }
    const { data } = await api.post('/admin/access/roles', {
      roleId: roleId.value ? Number(roleId.value) : null, values, reason: roleReason.value.trim(),
    })
    if (data.pending) {
      confirming.value = false
      notice.value = 'Sensitive role grants are awaiting a second reviewer.'
      return
    }
    roles.value = (await api.get('/admin/roles')).data
    roleId.value = String(data.roleId)
    chooseRole()
    notice.value = 'Role saved.'
  })
}

function saveOverrides() {
  run(async () => {
    const expiresAt = expiry.value ? new Date(expiry.value).toISOString() : null
    await api.post(`/admin/users/${userId.value}/access`, {
      reason: reason.value.trim(),
      changes: userDelta.value.map(change => ({ ...change, expiresAt: change.effect === 'INHERIT' ? null : expiresAt })),
    })
    await chooseUser()
    notice.value = 'Access changes submitted. Sensitive requests may need a second reviewer.'
  })
}

function assignRole() {
  const person = users.value.find(user => String(user.id) === String(userId.value))?.username || 'this user'
  const role = roles.value.find(item => String(item.id) === String(nextRoleId.value))?.name || 'the selected role'
  confirmRun({
    title: 'Change role?',
    message: person + ' will get the role "' + role + '". Sensitive roles wait for a second reviewer first.',
    confirmLabel: 'Request assignment',
  }, { run, error, notice }, async () => {
    const selected = userId.value
    const { data } = await api.post(`/admin/users/${selected}/access/role`, {
      roleId: Number(nextRoleId.value), reason: assignmentReason.value.trim(),
    })
    users.value = (await api.get('/admin/users')).data
    if (userId.value === selected) await chooseUser()
    notice.value = data.pending ? 'The role assignment is awaiting a second reviewer.' : 'Role assigned.'
  })
}

function decide(id, approved, kind = 'user') {
  confirmRun({
    title: approved ? 'Approve access request?' : 'Reject access request?',
    message: approved ? 'The requested access will take effect.' : 'The request will be closed and no access will change.',
    confirmLabel: approved ? 'Approve' : 'Reject', danger: !approved,
  }, { run, error, notice }, async () => {
    const path = kind === 'role' ? `/admin/access/roles/${id}/decision` : `/admin/access/${id}/decision`
    await api.post(path, { approved })
    if (kind === 'role' && approved) {
      const [roleResponse, userResponse] = await Promise.all([api.get('/admin/roles'), api.get('/admin/users')])
      roles.value = roleResponse.data
      users.value = userResponse.data
    }
    await loadHistory()
    notice.value = approved ? 'Access request approved.' : 'Access request rejected.'
  })
}

function expiryLabel(value) {
  return value ? new Date(value).toLocaleString() : ''
}

onMounted(() => run(async () => {
  const [roleResponse, userResponse, permissionResponse] = await Promise.all([
    api.get('/admin/roles'), api.get('/admin/users'), api.get('/admin/permissions'),
  ])
  roles.value = roleResponse.data
  users.value = userResponse.data
  catalog.value = permissionResponse.data
}))
</script>

<template>
  <div class="access-management">
    <header class="page-head">
      <h1>Access management</h1>
    </header>
    <nav class="access-tabs" aria-label="Access management">
      <button v-for="[id, title] in tabs" :key="id" type="button" class="btn"
        :aria-pressed="tab === id" :disabled="busy" @click="openTab(id)">{{ title }}</button>
    </nav>
    <p v-if="error" class="access-message" role="alert">{{ error }}</p>
    <p v-if="notice" role="status">{{ notice }}</p>

    <section v-if="tab === 'roles'" class="card access-panel" aria-label="Role permissions">
      <div class="access-controls">
        <label>Role
          <select v-model="roleId" :disabled="busy" @change="chooseRole">
            <option value="">New role</option>
            <option v-for="role in roles" :key="role.id" :value="String(role.id)">{{ role.name }}</option>
          </select>
        </label>
        <label v-if="!roleId && can('admin:create')">Start from a template
          <select :value="''" :disabled="busy" @change="startRole($event.target.value, templates[$event.target.value] || [])">
            <option value="">Choose a template</option>
            <option v-for="name in Object.keys(templates)" :key="name">{{ name }}</option>
          </select>
        </label>
        <label>Role name<input v-model="roleName" :disabled="!editRole || busy" /></label>
        <label>Description<input v-model="roleDescription" :disabled="!editRole || busy" /></label>
        <label>Record scope
          <select :value="roleValues.find(value => value.startsWith('scope:')) || ''" :disabled="!editRole || busy"
            @change="setScope($event.target.value)">
            <option value="">Whole company</option>
            <option v-for="scope in catalog.filter(value => value.startsWith('scope:'))" :key="scope" :value="scope">
              {{ { 'scope:department': 'Department', 'scope:branch': 'Branch', 'scope:direct-reports': 'Direct reports', 'scope:self': 'Self' }[scope] }}
            </option>
          </select>
        </label>
      </div>
      <div v-if="roleId" class="access-controls">
        <button v-if="can('admin:create')" type="button" class="btn small" :disabled="busy"
          @click="startRole(roleName + ' copy', roleValues, roleDescription)">Copy as new role</button>
        <label>Compare with
          <select v-model="comparisonId">
            <option value="">Select another role</option>
            <option v-for="role in roles.filter(item => String(item.id) !== roleId)" :key="role.id" :value="String(role.id)">{{ role.name }}</option>
          </select>
        </label>
        <p v-if="comparisonId">{{ comparison.length }} differences<span v-if="comparison.length"> · {{ comparison.join(', ') }}</span></p>
      </div>
      <div v-if="roleValues.includes('*')" class="access-controls access-notice">
        <span>This role has wildcard access.</span>
        <button type="button" class="btn small" :disabled="!editRole || busy" @click="expandWildcard">Convert to individual permissions</button>
      </div>
      <label class="access-filter">Filter actions<input v-model="filter" type="search" placeholder="Page, module, or action" /></label>
      <p class="permission-note">Select individual page actions for a limited role. Use Whole module for shared grants. Master Data rules also apply to master records.</p>
      <p v-if="filter.trim() && !permissionTree.length" role="status">No matching pages or actions.</p>
      <PermissionTree :nodes="permissionTree" :searching="Boolean(filter.trim())">
        <template #actions="{ page }">
          <div class="access-options">
          <label v-for="permission in page.permissions" :key="permission" class="access-chip" :title="permission">
            <input type="checkbox" :checked="roleChecked(permission)"
              :aria-label="page.title + ' ' + actionLabel(permission)"
              :disabled="!editRole || busy || roleValues.includes('*')"
              @change="toggleRolePermission(permission, $event.target.checked)" />
            {{ actionLabel(permission) }}<small v-if="modulePermission(permission) && !roleChecked(permission) && held(roleValues, permission)"> · From module</small>
          </label>
          </div>
        </template>
      </PermissionTree>
      <div v-if="editRole" class="access-save">
        <template v-if="confirming">
          <p>{{ roleDelta.added.length }} grants added · {{ roleDelta.removed.length }} removed</p>
          <p>{{ affectedUsers }} users currently assigned to this role</p>
          <p v-if="roleDelta.added.length">Added: {{ roleDelta.added.join(', ') }}</p>
          <p v-if="roleDelta.removed.length">Removed: {{ roleDelta.removed.join(', ') }}</p>
          <label class="access-filter">Reason for sensitive grants<input v-model="roleReason" maxlength="300" /></label>
          <button class="btn primary" type="button" :disabled="busy || !roleName.trim()" @click="saveRole">Save role</button>
        </template>
        <button v-else class="btn primary" type="button" :disabled="busy || !roleName.trim()" @click="confirming = true">Review role changes</button>
      </div>
    </section>

    <section v-else-if="tab === 'users'" class="card access-panel" aria-label="User access">
      <div class="access-controls">
        <label>Find users<input v-model="userFilter" type="search" placeholder="Name or email"
          @keydown.enter.prevent="pickUser(userMatches[0])" /></label>
        <label>Role filter
          <select v-model="userRoleFilter">
            <option value="">All roles</option>
            <option v-for="role in roles" :key="role.id" :value="String(role.id)">{{ role.name }}</option>
          </select>
        </label>
        <label>Account status
          <select v-model="statusFilter">
            <option value="">All accounts</option><option value="true">Active</option><option value="false">Inactive</option>
          </select>
        </label>
        <label>Company user
          <select v-model="userId" :disabled="busy" @change="chooseUser">
            <option value="">Select a user</option>
            <option v-for="user in availableUsers" :key="user.id" :value="String(user.id)">{{ user.username }} · {{ user.role?.name }}</option>
          </select>
        </label>
        <label v-if="userAccess">Filter actions<input v-model="filter" type="search" placeholder="Page, module, or action" /></label>
      </div>
      <template v-if="filtering">
        <ul v-if="userMatches.length" class="user-matches" aria-label="Matching users">
          <li v-for="user in userMatches.slice(0, 8)" :key="user.id">
            <button type="button" class="btn small" :disabled="busy" @click="pickUser(user)">
              {{ user.username }}<template v-if="user.employee?.fullName"> · {{ user.employee.fullName }}</template> · {{ user.role?.name }}
            </button>
          </li>
          <li v-if="userMatches.length > 8">{{ userMatches.length - 8 }} more. Keep typing to narrow the list.</li>
        </ul>
        <p v-else role="status">No users match these filters.</p>
      </template>
      <p v-if="loadingUser" role="status">Loading access…</p>
      <p v-else-if="!userAccess">Select a company user to view their effective access.</p>
      <template v-else>
        <p>{{ userSelection?.role?.name }} · {{ userAccess.recordScope.replaceAll('_', ' ').toLowerCase() }} scope</p>
        <p v-if="userEditRestriction" id="user-access-edit-restriction" class="access-read-only" role="status">
          {{ userEditRestriction }}
        </p>
        <details v-if="editUser" class="access-group">
          <summary>Change assigned role</summary>
          <div class="access-options access-controls">
            <label>New role
              <select v-model="nextRoleId" :disabled="busy">
                <option value="">Select a role</option>
                <option v-for="role in roles.filter(item => item.id !== userSelection?.role?.id)" :key="role.id" :value="String(role.id)">{{ role.name }}</option>
              </select>
            </label>
            <label>Reason<input v-model="assignmentReason" maxlength="300" :disabled="busy" /></label>
            <button type="button" class="btn" :disabled="busy || !nextRoleId || !assignmentReason.trim()" @click="assignRole">Request role assignment</button>
          </div>
        </details>
        <details class="access-group">
          <summary>Workspace page preview</summary>
          <ul class="access-options access-page-list">
            <li v-for="page in visiblePages" :key="page">{{ page }}</li>
            <li v-if="!visiblePages.length">No role-controlled workspace pages.</li>
          </ul>
        </details>
        <p class="permission-note">Set Allow or Deny on individual page actions. Allow entire module stages module-wide grants. Existing page denials and the user’s record scope still apply.</p>
        <p v-if="userAccess.recordScope !== 'COMPANY'" class="access-read-only" role="status">
          {{ userAccess.recordScope === 'SELF'
            ? 'This role has self scope, so module pages stay blocked and Allow is unavailable.'
            : 'This role has a limited record scope. Allow is unavailable for actions outside it.' }}
          To give more access, assign another role or change this role’s record scope.
        </p>
        <p v-if="filter.trim() && !permissionTree.length" role="status">No matching pages or actions.</p>
        <PermissionTree :nodes="permissionTree" :searching="Boolean(filter.trim())">
          <template #module-actions="{ module }">
            <button v-if="editUser && !['recycle-bin', 'reports', 'master-data'].includes(module.key)" type="button" class="btn small tonal"
              :aria-label="'Allow entire ' + module.title + ' module'"
              :disabled="busy || modulePermissions(module.key).filter(inRecordScope).every(permission => overrideChoice(permission) === 'ALLOW')"
              @click="allowModule(module.key)">Allow entire module</button>
          </template>
          <template #actions="{ page }">
            <div class="permission-action-grid">
              <div v-for="permission in page.permissions" :key="permission" class="permission-action">
                <div class="permission-action-heading">
                  <strong :title="permission">{{ actionLabel(permission) }}</strong>
                  <span class="permission-status" :class="{ allowed: effective(permission) }">
                    {{ effective(permission) ? 'Allowed' : 'Blocked' }}
                  </span>
                </div>
                <select :aria-label="page.title + ' ' + actionLabel(permission)"
                  :aria-describedby="userEditRestriction ? 'user-access-edit-restriction' : undefined"
                  :value="overrideChoice(permission)"
                  :disabled="!editUser || busy" @change="selectOverride(permission, $event.target.value)">
                  <option value="INHERIT">Inherit role</option>
                  <option value="ALLOW" :disabled="!inRecordScope(permission)">{{ inRecordScope(permission) ? 'Allow' : 'Allow (outside scope)' }}</option>
                  <option value="DENY">Deny</option>
                </select>
                <small v-if="changes[permission]">Unsaved change</small>
                <small v-else-if="activeOverride(permission)?.expires_at">
                  Override until {{ expiryLabel(activeOverride(permission).expires_at) }}
                </small>
                <small v-else>{{ activeOverride(permission) ? 'User override' : 'Role and scope' }}</small>
                <button v-if="editUser && activeOverride(permission) && !changes[permission]" type="button"
                  class="btn small" :disabled="busy"
                  @click="changes = { ...changes, [permission]: activeOverride(permission).effect }; confirming = false">
                  Change expiry
                </button>
              </div>
            </div>
          </template>
        </PermissionTree>
        <div v-if="editUser && userDelta.length" class="access-save">
          <div class="access-controls">
            <label for="access-override-reason">Reason
              <input id="access-override-reason" v-model="reason" maxlength="300" required />
            </label>
            <label for="access-override-expiry">Expires at (optional)
              <DatePicker id="access-override-expiry" v-model="expiry" type="datetime-local" />
            </label>
          </div>
          <template v-if="confirming">
            <ul><li v-for="change in userDelta" :key="change.permission">{{ change.permission }} · {{ change.effect }}</li></ul>
            <button type="button" class="btn primary" :disabled="busy || !reason.trim()" @click="saveOverrides">Submit access changes</button>
          </template>
          <button v-else type="button" class="btn primary" :disabled="busy || !reason.trim()" @click="confirming = true">Review access changes</button>
        </div>
      </template>
    </section>

    <section v-else class="card access-panel" aria-label="Access review and history">
      <details class="access-group">
        <summary>Active user overrides · {{ history.activeOverrides.length }}</summary>
        <div v-for="entry in history.activeOverrides" :key="entry.username + ':' + entry.permission" class="access-row">
          <div><strong>{{ entry.username }} · {{ entry.permission }}</strong>
            <small>{{ entry.effect }}<template v-if="entry.expires_at"> · Until {{ expiryLabel(entry.expires_at) }}</template></small>
          </div>
          <p>{{ entry.reason }}</p>
        </div>
      </details>
      <details class="access-group">
        <summary>Roles with sensitive access · {{ sensitiveRoles.length }}</summary>
        <div v-for="role in sensitiveRoles" :key="role.name" class="access-row">
          <div><strong>{{ role.name }}</strong><small>{{ role.grants.join(', ') }}</small></div>
        </div>
      </details>
      <p v-if="!history.changes.length && !history.roleChanges.length">No access changes to review.</p>
      <article v-for="entry in history.roleChanges" :key="'role-' + entry.id" class="access-row">
        <div>
          <strong>{{ entry.target_user_id ? 'Role assignment' : 'Role' }} · {{ entry.role_name }}</strong>
          <small>{{ entry.status }} · {{ entry.requester_name }} · {{ expiryLabel(entry.requested_at) }}</small>
          <p>{{ entry.reason }}</p>
          <details>
            <summary>Proposed permissions</summary>
            <p>{{ JSON.parse(entry.proposed).permissions.join(', ') }}</p>
          </details>
        </div>
        <div v-if="entry.status === 'PENDING' && history.canReview && entry.requester_id !== history.actorId
          && entry.target_user_id !== history.actorId && (entry.target_user_id || entry.role_id !== history.actorRoleId)"
          class="access-options">
          <button type="button" class="btn small primary" :disabled="busy" @click="decide(entry.id, true, 'role')">Approve</button>
          <button type="button" class="btn small" :disabled="busy" @click="decide(entry.id, false, 'role')">Reject</button>
        </div>
      </article>
      <article v-for="entry in history.changes" :key="entry.id" class="access-row">
        <div>
          <strong>{{ entry.username }} · {{ entry.permission }}</strong>
          <small>{{ entry.effect }} · {{ entry.status }} · {{ entry.requester_name }} · {{ expiryLabel(entry.requested_at) }}</small>
          <p>{{ entry.reason }}</p>
        </div>
        <div v-if="entry.status === 'PENDING' && history.canReview && entry.requester_id !== history.actorId && entry.user_id !== history.actorId"
          class="access-options">
          <button type="button" class="btn small primary" :disabled="busy" @click="decide(entry.id, true)">Approve</button>
          <button type="button" class="btn small" :disabled="busy" @click="decide(entry.id, false)">Reject</button>
        </div>
      </article>
    </section>
  </div>
</template>

<style scoped>
.access-tabs, .access-controls, .access-options { display: flex; flex-wrap: wrap; gap: 10px; }
.access-tabs { margin-bottom: 16px; }
.access-tabs [aria-pressed='true'] { border-color: var(--gold-strong); color: var(--primary); background: var(--primary-tint); }
.access-panel { padding: clamp(14px, 2vw, 24px); }
.access-controls { align-items: flex-end; margin-bottom: 16px; }
.access-controls label, .access-filter { display: grid; gap: 5px; font-weight: 600; font-size: .875rem; }
.access-filter { max-width: 22rem; margin-bottom: 14px; }
.access-notice { align-items: center; }
.access-group { border: 1px solid var(--border); border-radius: var(--radius-sm); margin-bottom: 9px; }
.access-group summary { cursor: pointer; padding: 11px 14px; font-weight: 650; color: var(--primary); }
.access-group .access-options { padding: 0 14px 13px; }
.access-chip { display: inline-flex; gap: 7px; align-items: center; padding: 6px 10px; border-radius: 6px; background: var(--primary-tint); }
.access-row { display: flex; justify-content: space-between; align-items: center; gap: 10px; padding: 10px 14px; border-top: 1px solid var(--border); }
.access-row select { width: auto; }
.access-row small { display: block; color: var(--muted); }
.access-row p { margin: 5px 0 0; }
.access-save { padding-top: 12px; }
.access-message { color: var(--danger); }
.access-read-only {
  padding: 10px 14px; border: 1px solid var(--border); border-inline-start: 3px solid var(--gold);
  border-radius: var(--radius-sm); background: var(--page-bg); color: var(--text-2);
}
.access-page-list { list-style: none; margin: 0; }
.user-matches { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin: 0 0 14px; padding: 0; list-style: none; }
.permission-note { margin: 0 0 12px; color: var(--muted); font-size: .875rem; }
.permission-action-grid {
  display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 10rem), 1fr)); gap: 8px;
}
.permission-action {
  display: grid; align-content: start; gap: 6px; min-inline-size: 0; padding: 8px;
  border: 1px solid var(--border); border-radius: var(--radius-sm); background: var(--page-bg);
}
.permission-action-heading { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 4px; }
.permission-action small { color: var(--muted); }
.permission-action .btn { justify-self: start; }
.permission-status {
  padding: 2px 6px; border-radius: 1rem; font-size: .75rem; color: var(--idle-text); background: var(--idle-bg);
}
.permission-status.allowed { color: var(--ok-text); background: var(--ok-bg); }

/* Motion. "backwards" leaves no transform behind, so date pickers and menus are not clipped or re-layered. */
@media (prefers-reduced-motion: no-preference) {
  .access-panel { animation: rise .35s cubic-bezier(.16, 1, .3, 1) backwards; }
  .access-controls > * { animation: rise .4s cubic-bezier(.16, 1, .3, 1) backwards; }
  .access-controls > :nth-child(2) { animation-delay: 50ms; }
  .access-controls > :nth-child(3) { animation-delay: 100ms; }
  .access-controls > :nth-child(4) { animation-delay: 150ms; }
  .access-controls > :nth-child(n+5) { animation-delay: 200ms; }
  .access-filter, .access-group, .access-row { animation: rise .4s cubic-bezier(.16, 1, .3, 1) 120ms backwards; }
  .access-save, .access-message, .access-read-only, [role='status'] { animation: rise .25s ease-out backwards; }
  /* Plays each time a section is opened. */
  .access-panel :deep(details[open] > :not(summary)) { animation: rise .25s ease-out backwards; }
  .access-panel :deep(summary) { transition: background-color .2s ease, color .2s ease; }
  .access-panel :deep(input:not([type='checkbox'])), .access-panel select {
    transition: border-color .2s ease, box-shadow .2s ease;
  }
  .permission-action, .access-chip { transition: border-color .2s ease, box-shadow .2s ease, transform .2s ease; }
  .permission-action:hover, .access-chip:hover {
    transform: translateY(-1px); box-shadow: 0 4px 12px rgb(0 0 0 / .07);
  }
  .permission-status { transition: color .25s ease, background-color .25s ease; }
}
@keyframes rise { from { opacity: 0; transform: translateY(8px); } }
</style>
