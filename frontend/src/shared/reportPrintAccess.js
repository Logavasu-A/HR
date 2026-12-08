import { auth } from './auth'

export function canPrintReport(module, workspace) {
  if (!module) return false
  if (workspace.owner) return workspace.can(module + ':read')
  const permission = module === 'payroll' ? 'reports:payroll-print' : 'reports:print'
  const permissions = auth.user?.permissions || []
  return workspace.can(module + ':read') && permissions.includes(permission) && !permissions.includes('!' + permission)
}

export async function authorizeReportPrint(module, workspace) {
  const { data } = await workspace.api.get(`/${module}/print-preview`)
  if (data?.ready !== true) throw new Error('Print preview could not be authorized.')
}
