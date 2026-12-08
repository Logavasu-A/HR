import { auth } from './auth'

export const masterCategories = {
  '/branches': 'Organization', '/departments': 'Organization', '/designations': 'Organization',
  '/shifts': 'Attendance', '/holiday-lists': 'Attendance',
  '/leave-types': 'Leave', '/salary-components': 'Payroll', '/salary-structures': 'Payroll',
  '/expense-types': 'Expenses',
}

export function canAccessMaster(path, action, permissions = auth.user?.permissions || []) {
  if (!masterCategories[path]) return true
  const permission = 'master-data:' + action
  if (permissions.includes('!' + permission)) return false
  return permissions.includes(permission) || !['read', 'create', 'update', 'delete']
    .some(operation => permissions.includes('master-data:' + operation))
}
