import { reactive } from 'vue'

function readUser() {
  try {
    return JSON.parse(localStorage.getItem('hrms_user') || 'null')
  } catch {
    return null
  }
}

export const auth = reactive({
  token: localStorage.getItem('hrms_token') || '',
  user: readUser(),
})

export function setSession(token, user) {
  auth.token = token
  auth.user = user
  localStorage.setItem('hrms_token', token)
  localStorage.setItem('hrms_user', JSON.stringify(user))
}

export function setUser(user) {
  auth.user = user
  localStorage.setItem('hrms_user', JSON.stringify(user))
}

export function clearSession() {
  auth.token = ''
  auth.user = null
  localStorage.removeItem('hrms_token')
  localStorage.removeItem('hrms_user')
}

/** can('leave:approve') — true when the user's role grants it ("*" and "leave:*" also count). */
export function can(permission) {
  if (!permission) return true
  return grants(auth.user?.permissions || [], permission)
}

export function grants(perms, permission) {
  if (perms.includes(`!${permission}`)) return false
  if (/^(recycle-bin|reports|master-data):/.test(permission)) return perms.includes(permission)
  if (perms.includes('*') || perms.includes(permission) || perms.includes(`@${permission}`)) return true
  const [module, action] = permission.split(':')
  if (perms.includes(`${module}:*`)) return true
  const legacy = ['create', 'update', 'delete', 'cancel', 'hire'].includes(action) ? `${module}:write`
    : ['reject', 'submit', 'pay'].includes(action) ? `${module}:approve` : null
  return legacy != null && perms.includes(legacy) && !perms.includes(`!${legacy}`)
}

export function isEmployee() {
  return auth.user?.employeeId != null
}

export function companyHomePath() {
  if (can('dashboard:read')) return '/dashboard'
  return isEmployee() ? '/my' : '/change-password'
}
