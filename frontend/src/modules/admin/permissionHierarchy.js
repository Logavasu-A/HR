import { pagePermission } from '@/shared/pageAccess'

export const moduleLabels = {
  dashboard: 'Overview', core: 'Core HR', attendance: 'Attendance', leave: 'Leave',
  payroll: 'Payroll', recruitment: 'Recruitment', expense: 'Expenses',
  performance: 'Performance', admin: 'Administration', 'employee-bank': 'Employee banking',
  sensitive: 'Financial approvals',
  'recycle-bin': 'Recycle Bin',
  'master-data': 'Master Data management',
  reports: 'Report printing',
}

const pageActions = {
  '/leave-applications': ['leave:approve', 'leave:reject', 'leave:cancel'],
  '/expense-claims': ['expense:approve', 'expense:reject', 'expense:pay'],
  '/employee-advances': ['expense:approve', 'expense:reject', 'expense:pay'],
  '/job-applicants': ['recruitment:hire'],
  '/appraisals': ['performance:submit'],
}

const sectionBranches = {
  Leave: 'Leave management',
  Attendance: 'Attendance pages',
  Recruitment: 'Hiring',
  Expenses: 'Expense management',
  Performance: 'Performance management',
  Administration: 'User access & audit',
}

export function actionLabel(permission) {
  if (permission === 'reports:print') return 'Print reports'
  if (permission === 'reports:payroll-print') return 'Print payroll reports'
  const action = permission.split(':')[1]
  return { read: 'View', update: 'Edit', write: 'Edit', submit: 'Submit', pay: 'Mark paid' }[action]
    || action.replace(/^./, letter => letter.toUpperCase())
}

function page(key, title, permissions) {
  return { key, title, permissions }
}

function branch(key, title, children, initiallyOpen = false) {
  return { key, title, children, initiallyOpen }
}

function resourcePage(resource) {
  const { path, title, perm } = resource
  return page(path, title, [
    perm + ':read',
    ...(resource.create !== false ? [perm + ':create'] : []),
    ...(resource.edit !== false ? [perm + ':update'] : []),
    ...(resource.remove !== false ? [perm + ':delete'] : []),
    ...(pageActions[path] || []),
  ].map(permission => pagePermission(path, permission.split(':')[1]) || permission))
}

export function buildPermissionTree(resources, labels, operations, filter) {
  const catalog = new Set(operations)
  const keyword = filter.trim().toLowerCase()
  const pages = group => resources.filter(resource => resource.group === group).map(resourcePage)
  const covered = new Set()

  function matching(node, ancestors = '') {
    const trail = `${ancestors} ${node.title}`.trim()
    if (node.children) {
      const children = node.children.map(child => matching(child, trail)).filter(Boolean)
      return children.length ? { ...node, children } : null
    }
    const permissions = node.permissions.filter(permission => {
      if (!catalog.has(permission)) return false
      covered.add(permission)
      return `${trail} ${permission} ${actionLabel(permission)}`.toLowerCase().includes(keyword)
    })
    return permissions.length ? { ...node, permissions } : null
  }

  return Object.entries(labels).map(([key, title]) => {
    const list = pages(title)
    let children = list
    if (key === 'dashboard') children = [page('/dashboard', 'Dashboard', ['dashboard:read'])]
    if (key === 'core') children = [
      ...list.filter(item => item.key === '/employees'),
      branch('organization', 'Organization', list.filter(item => item.key !== '/employees'), true),
    ]
    if (key === 'attendance') children = [...list, page('/attendance-summary', 'Monthly summary', ['page-attendance-summary:read'])]
    if (key === 'payroll') children = [
      branch('salary-setup', 'Salary setup', list),
      page('/payroll-runs', 'Payroll runs', ['page-payroll-runs:read', 'page-payroll-runs:create',
        'page-payroll-runs:submit', 'page-payroll-runs:delete']),
    ]
    if (key === 'admin') children = [...list, page('/access-management', 'Access management', ['admin:read', 'admin:create', 'admin:update'])]
    if (sectionBranches[title]) children = [branch(key + '-pages', sectionBranches[title], children, true)]

    const visible = children.map(child => matching(child, title)).filter(Boolean)
    const remaining = operations.filter(permission => permission.startsWith(key + ':') && !covered.has(permission))
    if (remaining.length) {
      const other = matching(page(key + '-actions', list.length ? 'Whole module' : title, remaining), title)
      if (other) visible.push(other)
    }
    return visible.length ? branch(key, title, visible, key === 'dashboard' || key === 'core') : null
  }).filter(Boolean)
}
