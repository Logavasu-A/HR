import { auth, grants } from './auth'
import { canAccessMaster } from './masterData'

const pageModules = {
  '/employees': 'core',
  '/departments': 'core',
  '/designations': 'core',
  '/branches': 'core',
  '/attendance': 'attendance',
  '/shifts': 'attendance',
  '/attendance-summary': 'attendance',
  '/leave-applications': 'leave',
  '/leave-allocations': 'leave',
  '/leave-types': 'leave',
  '/holiday-lists': 'leave',
  '/expense-claims': 'expense',
  '/employee-advances': 'expense',
  '/expense-types': 'expense',
  '/salary-assignments': 'payroll',
  '/salary-structures': 'payroll',
  '/salary-components': 'payroll',
  '/payroll-runs': 'payroll',
  '/job-openings': 'recruitment',
  '/job-applicants': 'recruitment',
  '/interviews': 'recruitment',
  '/appraisals': 'performance',
  '/goals': 'performance',
  '/appraisal-cycles': 'performance',
}

export function pagePermission(path, action) {
  return pageModules[path] ? `page-${path.slice(1)}:${action}` : null
}

export function modulePermission(permission) {
  const [key, action] = permission.split(':')
  const module = key.startsWith('page-') && pageModules['/' + key.slice(5)]
  return module ? `${module}:${action}` : null
}

export function pagePath(permission) {
  return '/' + permission.slice(5, permission.indexOf(':'))
}

export const payrollPages = Object.keys(pageModules).filter(path => pageModules[path] === 'payroll')

export function canAccessPage(path, permission, permissions = auth.user?.permissions || []) {
  const [module, action] = permission.split(':')
  const specific = pagePermission(path, action)
  if (!canAccessMaster(path, action, permissions)) return false
  if (!specific) return grants(permissions, permission)
  if ([specific, permission, module + ':*'].some(value => permissions.includes('!' + value))) return false
  return permissions.includes(specific) || grants(permissions, permission)
}
