<script setup>
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { getProfile } from '@/modules/selfservice/services/selfService'
import { auth, isEmployee } from '@/shared/auth'
import { changePassword, logout } from '../services/authService'
import { errorMessage, pretty } from '@/shared/utils'

const router = useRouter()
const profile = ref(null)
const profileError = ref('')
const now = ref(Date.now())
let clock

const name = computed(() => profile.value?.fullName || auth.user?.employeeName || auth.user?.username || 'Account')
const initials = computed(() => name.value.trim().split(/\s+/).slice(0, 2).map((word) => word[0]).join('').toUpperCase())
const contact = computed(() => [
  ['Username', auth.user?.username],
  ['Work email', profile.value?.email || auth.user?.email],
  ['Phone', profile.value?.phone],
  ['Employee code', profile.value?.employeeCode || auth.user?.employeeCode],
].filter(([, value]) => value))
const organization = computed(() => [
  ['Department', profile.value?.department?.name],
  ['Designation', profile.value?.designation?.name],
  ['Branch', profile.value?.branch?.name],
  ['Reports to', profile.value?.reportsTo?.fullName],
  ['Date joined', profile.value?.dateOfJoining],
  ['Holiday calendar', profile.value?.holidayList?.name],
])
const session = computed(() => {
  try {
    const payload = auth.token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')
    const { iat, exp } = JSON.parse(atob(payload))
    if (!Number.isFinite(iat) || !Number.isFinite(exp) || exp <= iat) return null
    const issued = iat * 1000
    const expires = exp * 1000
    return { issued, expires, remaining: Math.min(1, Math.max(0, (expires - now.value) / (expires - issued))) }
  } catch {
    return null
  }
})
const timeLeft = computed(() => {
  const minutes = Math.ceil(((session.value?.expires || 0) - now.value) / 60000)
  if (minutes <= 0) return 'Session expired'
  const hours = Math.floor(minutes / 60)
  return (hours ? `${hours} h ` : '') + `${minutes % 60} min left`
})
const dateTime = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' })

async function signOut() {
  await logout().catch(() => {}) // Local sign-out also works when the server is unreachable.
  router.replace('/login')
}

onMounted(async () => {
  clock = setInterval(() => { now.value = Date.now() }, 1000)
  if (!isEmployee()) return
  try {
    const { data } = await getProfile()
    profile.value = data
  } catch (e) {
    profileError.value = errorMessage(e)
  }
})
onUnmounted(() => clearInterval(clock))

const currentPassword = ref('')
const newPassword = ref('')
const repeat = ref('')
const error = ref('')
const done = ref(false)
const busy = ref(false)
const visible = ref({})
const passwordFields = [
  { key: 'current', label: 'Current password', value: currentPassword, placeholder: 'Enter current password' },
  { key: 'new', label: 'New password', value: newPassword, placeholder: 'At least 8 characters' },
  { key: 'repeat', label: 'Confirm new password', value: repeat, placeholder: 'Re-enter new password' },
]

const checks = computed(() => [
  { label: 'At least 8 characters', met: newPassword.value.length >= 8 },
  { label: 'Both new passwords match', met: newPassword.value !== '' && newPassword.value === repeat.value },
])

async function save() {
  error.value = ''
  done.value = false
  if (newPassword.value !== repeat.value) {
    error.value = 'The two new passwords do not match'
    return
  }
  if (new TextEncoder().encode(newPassword.value).length > 72) {
    error.value = 'The new password must be at most 72 UTF-8 bytes.'
    return
  }
  busy.value = true
  try { 
    await changePassword(currentPassword.value, newPassword.value)
    done.value = true
    currentPassword.value = ''
    newPassword.value = ''
    repeat.value = ''
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <div class="account-page">
    <div class="page-head">
      <h1>Account &amp; security</h1>
      <div class="account-actions">
        <router-link v-if="isEmployee()" class="btn small" to="/my">My space</router-link>
        
      </div>
    </div>

    <section class="card account-banner" aria-label="Account summary">
      <div class="account-identity">
        <span class="avatar account-avatar">{{ initials }}</span>
        <div>
          <div class="account-name">
            <h2>{{ name }}</h2>
            <span v-if="profile?.status" class="badge" :class="profile.status.toLowerCase()">{{ pretty(profile.status) }}</span>
            <span v-if="auth.user?.role" class="badge">{{ pretty(auth.user.role) }}</span>
          </div>
          <div class="muted">{{ [profile?.designation?.name, profile?.department?.name, profile?.branch?.name].filter(Boolean).join(' · ') || auth.user?.username }}</div>
        </div>
      </div>
      <dl v-if="profile" class="account-summary">
        <div v-if="profile.dateOfJoining"><dt>Joined</dt><dd>{{ profile.dateOfJoining }}</dd></div>
        <div v-if="profile.employmentType"><dt>Type</dt><dd>{{ pretty(profile.employmentType) }}</dd></div>
        <div v-if="profile.branch?.name"><dt>Branch</dt><dd>{{ profile.branch.name }}</dd></div>
      </dl>
    </section>

    <div class="account-grid">
      <div class="account-stack">
        <section class="card account-panel">
          <h2>Account information</h2>
          <p v-if="profileError" class="alert" role="status">{{ profileError }}</p>
          <h3 class="account-label">Contact details</h3>
          <dl class="account-details">
            <div v-for="[label, value] in contact" :key="label"><dt>{{ label }}</dt><dd>{{ value || '—' }}</dd></div>
          </dl>
          <template v-if="profile">
            <h3 class="account-label">Organization</h3>
            <dl class="account-details">
              <div v-for="[label, value] in organization" :key="label"><dt>{{ label }}</dt><dd>{{ value || '—' }}</dd></div>
            </dl>
          </template>
        </section>


        <section class="card account-panel">
          <div class="account-panel-heading">
            <h2>Current session</h2>
            <span v-if="session" class="badge" :class="session.remaining ? 'active' : 'closed'">{{ session.remaining ? 'Active' : 'Expired' }}</span>
          </div>
          <template v-if="session">
            <progress class="session-progress" :value="session.remaining" max="1" aria-label="Session time remaining"></progress>
            <p class="session-left">{{ timeLeft }}</p>
            <dl class="session-details">
              <dt>Signed in as</dt><dd>{{ auth.user?.username }}</dd>
              <dt>Signed in</dt><dd>{{ dateTime.format(session.issued) }}</dd>
              <dt>Expires</dt><dd>{{ dateTime.format(session.expires) }}</dd>
            </dl>
          </template>
          <p v-else class="muted">Session timing is unavailable.</p>
        </section>
      </div>

      <div class="account-stack">
        <form class="card account-panel" @submit.prevent="save">
          <h2>Change password</h2>
          <p class="account-hint">Use a password you do not use anywhere else.</p>
          <div v-if="error" class="alert">{{ error }}</div>
          <div v-if="done" class="alert ok">Password changed. Any other signed-in devices have been signed out.</div>
          <div class="form-grid">
            <div v-for="field in passwordFields" :key="field.key" class="field wide">
              <label :for="`cp-${field.key}`">{{ field.label }} <span class="req">*</span></label>
              <div class="password-input">
                <input
                  :id="`cp-${field.key}`" v-model="field.value.value"
                  :type="visible[field.key] ? 'text' : 'password'"
                  :autocomplete="field.key === 'current' ? 'current-password' : 'new-password'"
                  :minlength="field.key === 'current' ? undefined : 8" :placeholder="field.placeholder" required
                />
                <button type="button" class="password-toggle" :aria-label="`${visible[field.key] ? 'Hide' : 'Show'} ${field.label.toLowerCase()}`" @click="visible[field.key] = !visible[field.key]">
                  {{ visible[field.key] ? 'Hide' : 'Show' }}
                </button>
              </div>
            </div>
          </div>
          <ul class="password-checks" aria-live="polite">
            <li v-for="check in checks" :key="check.label" :class="{ met: check.met }">
              {{ check.label }}<span class="sr-only">{{ check.met ? ' (done)' : ' (not yet)' }}</span>
            </li>
          </ul>
          <div class="account-actions password-submit">
            <button class="btn small primary" type="submit" :disabled="busy">{{ busy ? 'Saving…' : 'Update password' }}</button>
          </div>
        </form>
      </div>
    </div>
  </div>
</template>

<style scoped>
.account-page .page-head,
.account-banner,
.account-panel-heading {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.account-actions, .account-name {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.account-actions a { text-decoration: none; }
.account-banner {
  flex-wrap: wrap;
  padding: 20px;
  margin-bottom: 16px;
  background: linear-gradient(110deg, var(--primary-tint), var(--panel) 55%, var(--primary-tint));
}
.account-identity { display: flex; align-items: center; gap: 14px; min-width: 0; overflow-wrap: anywhere; }
.account-avatar { width: 52px; height: 52px; font-size: 18px; }
.account-name h2, .account-panel-heading h2 { margin: 0; }
.account-summary, .account-details { display: grid; gap: 8px; margin: 0; }
.account-summary { display: flex; flex-wrap: wrap; }
.account-summary > div, .account-details > div {
  min-width: 0;
  padding: 9px 12px;
  border: 1px solid var(--line);
  border-radius: var(--radius-sm);
  background: var(--bg);
}
.account-summary > div { background: var(--panel); }
.account-grid { display: grid; grid-template-columns: minmax(0, 1.28fr) minmax(0, 1fr); gap: 16px; align-items: start; }
.account-stack { display: grid; gap: 16px; min-width: 0; }
.account-panel { padding: 18px; min-width: 0; }
.account-panel-heading, .account-panel > h2 {
  margin-bottom: 14px;
  padding-bottom: 12px;
  border-bottom: 1px solid var(--line);
}
.account-label { font-size: 12px; color: var(--muted); margin: 14px 0 8px; }
.account-details { grid-template-columns: repeat(auto-fit, minmax(min(12rem, 100%), 1fr)); }
dt { color: var(--muted); font-size: 12px; }
dd { margin: 2px 0 0; font-weight: 600; overflow-wrap: anywhere; }
.password-input { position: relative; }
.password-input input { padding-right: 64px; }
.password-toggle {
  position: absolute;
  inset: 3px 4px 3px auto;
  border: 0;
  border-radius: 5px;
  padding: 0 8px;
  background: transparent;
  color: var(--primary-dark);
  font: inherit;
  font-size: 12px;
  cursor: pointer;
}
.password-toggle:hover { background: var(--primary-soft); }
.password-submit { justify-content: flex-end; border-top: 1px solid var(--line); margin-top: var(--space-16); padding-top: 12px; }
.session-progress { display: block; width: 100%; height: 8px; accent-color: var(--primary); }
.session-details { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 5px 18px; margin: 12px 0 0; }
.session-details dd { margin: 0; }

/* Banner */
.account-banner {
  position: relative;
  overflow: hidden;
  padding: clamp(18px, 3vw, 28px);
  border: 0;
  border-radius: 20px;
  color: var(--sb-text);
  background: linear-gradient(120deg, var(--sb-bg-start), var(--sb-bg-mid) 60%, var(--sb-bg-end));
  box-shadow: 0 18px 34px -18px rgb(3 26 23 / 60%);
}
.account-banner::after {
  content: '';
  position: absolute;
  inline-size: 24rem;
  block-size: 24rem;
  inset: -13rem -6rem auto auto;
  border-radius: 50%;
  pointer-events: none;
  background: radial-gradient(circle, rgb(242 203 124 / 34%), transparent 68%);
}
.account-banner > * { position: relative; z-index: 1; }
.account-avatar {
  width: 68px;
  height: 68px;
  font-size: 24px;
  color: var(--sb-badge-text);
  background: var(--gold-on-dark);
  box-shadow: 0 0 0 4px var(--gold-tint-on-dark), 0 0 0 5px var(--gold-border-on-dark);
}
.account-name h2 { color: inherit; font-family: var(--font-title); font-size: clamp(1.2rem, 2.4vw, 1.6rem); }
.account-identity .muted { color: var(--sb-text-2); }
.account-name .badge { background: var(--gold-tint-on-dark); color: var(--gold-on-dark); }
.account-summary > div { background: rgb(255 255 255 / 7%); border-color: var(--gold-border-on-dark); }
.account-summary dt { color: var(--sb-text-2); }

/* Panels */
.account-panel { padding: 22px; box-shadow: var(--shadow-card); }
.account-panel h2 { display: flex; align-items: center; gap: 10px; font-family: var(--font-title); }
.account-panel h2::before {
  content: '';
  inline-size: 4px;
  block-size: 1.1em;
  border-radius: 4px;
  background: linear-gradient(var(--gold), var(--gold-strong));
}
.account-details > div { padding: 11px 14px; border-inline-start: 3px solid var(--primary-tint-2); }
.account-details > div { transition: background-color .2s ease, border-color .2s ease; }
.account-details > div:hover { border-inline-start-color: var(--gold-strong); background: var(--panel); }

/* Password and session */
.password-submit .btn { padding-inline: 20px; }
.session-progress {
  appearance: none;
  height: 10px;
  border: 0;
  border-radius: 999px;
  overflow: hidden;
  background: var(--primary-tint);
}
.session-progress::-webkit-progress-bar { background: var(--primary-tint); }
.session-progress::-webkit-progress-value { background: linear-gradient(90deg, var(--primary), var(--gold)); border-radius: 999px; }
.session-progress::-moz-progress-bar { background: var(--primary); border-radius: 999px; }
.session-left { margin: 8px 0 0; color: var(--primary); font-weight: 700; text-align: right; }

/* Layout */
.sr-only { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.account-page { max-inline-size: 72rem; margin-inline: auto; }
.account-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 20px; }
.account-stack { gap: 20px; }
.account-banner { margin-bottom: 20px; }
.account-panel { border-radius: 16px; }
.account-label:first-of-type { margin-top: 0; }
.account-hint { margin: -4px 0 14px; color: var(--muted); font-size: 13px; }
.password-checks { display: grid; gap: 6px; margin: 14px 0 0; padding: 12px 14px; list-style: none; border-radius: 12px; background: var(--bg); }
.password-checks li { display: flex; align-items: center; gap: 9px; color: var(--muted); font-size: 13px; }
.password-checks li::before {
  content: '';
  inline-size: 14px;
  block-size: 14px;
  flex: none;
  border: 1.5px solid var(--border-strong);
  border-radius: 50%;
}
.password-checks li.met { color: var(--primary); font-weight: 600; }
.password-checks li.met::before { border-color: var(--primary); background: var(--primary); box-shadow: inset 0 0 0 3px var(--card-bg); }

@media (prefers-reduced-motion: no-preference) {
  .account-banner, .account-stack > * { animation: rise-in .5s cubic-bezier(.16, 1, .3, 1) backwards; }
  .account-stack > :nth-child(2) { animation-delay: 90ms; }
  .password-checks li, .password-checks li::before { transition: color .2s ease, background-color .2s ease; }
}

@media (width < 1025px) {
  .account-grid { grid-template-columns: minmax(0, 1fr); }
  .password-toggle { inset-block: 0; min-inline-size: var(--tap-target); min-block-size: var(--tap-target); }
}

@media (max-width: 430px) {
  .account-details { grid-template-columns: minmax(0, 1fr); }
  .account-panel, .account-banner { padding: 14px; }
  .account-avatar { width: 52px; height: 52px; font-size: 18px; }
  .password-submit .btn { width: 100%; }
}
</style>
