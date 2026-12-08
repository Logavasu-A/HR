import { createRouter, createWebHistory } from 'vue-router'
import api from '@/shared/api'
import { auth, companyHomePath, isEmployee, setUser } from '@/shared/auth'
import { resources, selfResources, featureRoutes } from '@/modules'
import CrudPage from '@/shared/components/CrudPage.vue'
import { canAccessPage } from '@/shared/pageAccess'

const companyRoutes = resources.map((r) => ({
  path: r.path, component: CrudPage, props: { config: r }, meta: { perm: `${r.perm}:read` },
}))
const ownerPages = new Set(['/dashboard', '/attendance-summary', '/payroll-runs', '/employees/:id/bank-details'])
const ownerChildren = [...companyRoutes, ...featureRoutes.filter((route) => ownerPages.has(route.path))]
  .map(({ path, component, props }) => ({ path: path.slice(1), component, props }))

const routes = [
  { path: '/', redirect: () => companyHomePath() },
  ...featureRoutes,
  { path: '/approval-inbox', component: () => import('@/modules/workflow/ApprovalInbox.vue'), meta: { workflows: true } },
  { path: '/reports', component: () => import('@/modules/workflow/Reports.vue'), meta: { workflows: true } },
  { path: '/employee-lifecycle', component: () => import('@/modules/workflow/EmployeeLifecycle.vue'), meta: { perm: 'core:read', workflows: true } },
  { path: '/recycle-bin', component: () => import('@/modules/admin/MasterRecycleBin.vue'), meta: { perm: 'recycle-bin:read' } },
  {
    path: '/access-management', component: () => import('@/modules/admin/AccessManagement.vue'),
    meta: { perm: 'admin:read', accessManagement: true, title: 'Access management' },
  },
  { path: '/platform/login', component: () => import('@/modules/platform/OwnerLogin.vue'), meta: { bare: true, open: true } },
  { path: '/platform', redirect: '/platform/control-tower' },
  { path: '/platform/control-tower', component: () => import('@/modules/platform/ControlTower.vue'), meta: { bare: true, open: true } },
  { path: '/platform/companies', component: () => import('@/modules/platform/Companies.vue'), meta: { bare: true, open: true } },
  { path: '/platform/access', component: () => import('@/modules/platform/AccessCenter.vue'), meta: { bare: true, open: true } },
  { path: '/platform/audit', component: () => import('@/modules/platform/AuditCenter.vue'), meta: { bare: true, open: true } },
  {
    path: '/platform/workspace',
    component: () => import('@/modules/platform/OwnerWorkspace.vue'),
    meta: { bare: true, open: true },
    children: [
      { path: '', redirect: (to) => ({ path: '/platform/workspace/dashboard', query: to.query }) },
      { path: 'company-details', component: () => import('@/modules/platform/WorkspaceCompanyDetails.vue') },
      ...ownerChildren,
    ],
  },
  { path: '/accept-admin-invite', component: () => import('@/modules/platform/AcceptInvite.vue'), meta: { bare: true, open: true } },
  ...companyRoutes,
  ...selfResources.map((r) => ({ path: r.path, component: CrudPage, props: { config: r }, meta: { self: true } })),
  { path: '/:pathMatch(.*)*', redirect: '/' },
]

const router = createRouter({ history: createWebHistory(), routes })

router.beforeEach(async (to) => {
  if (to.meta.open) return true
  if (!auth.token) return '/login'

  // Re-read effective access before entering a page because overrides can change or expire.
  const token = auth.token
  try {
    const { data } = await api.get('/auth/me')
    if (auth.token !== token) return '/login'
    setUser(data)
  } catch {
    return '/login'
  }

  if (to.meta.perm && !canAccessPage(to.path, to.meta.perm)) return companyHomePath()
  if (to.meta.accessManagement && !auth.user?.accessManagement) return companyHomePath()
  if (to.meta.workflows && !auth.user?.workflows) return companyHomePath()
  if (to.meta.self && !isEmployee()) return companyHomePath()
  return true
})

export default router
