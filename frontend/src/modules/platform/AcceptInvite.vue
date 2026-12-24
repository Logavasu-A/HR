<script setup>
import { computed, ref } from 'vue'
import { levelTilt, tilt } from '@/modules/auth/tilt'

const token = window.location.hash.slice(1)
if (token) history.replaceState(history.state, '', window.location.pathname + window.location.search)
const password = ref('')
const repeat = ref('')
const companyCode = ref('')
const error = ref('')
const busy = ref(false)

const showPassword = ref(false)
const checks = computed(() => [
  { label: 'At least 12 characters', met: password.value.length >= 12 },
  { label: 'Both passwords match', met: password.value !== '' && password.value === repeat.value },
])
const fields = [
  { id: 'invite-password', label: 'Password', model: password, min: 12 },
  { id: 'invite-repeat', label: 'Confirm password', model: repeat },
]

async function accept() {
  error.value = ''
  if (password.value !== repeat.value) {
    error.value = 'Passwords must match.'
    return
  }
  if (new TextEncoder().encode(password.value).length > 72) {
    error.value = 'The password must be at most 72 UTF-8 bytes.'
    return
  }
  busy.value = true
  try {
    const response = await fetch('/api/auth/accept-admin-invite', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token, password: password.value }),
    })
    const data = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(data.message || 'This invitation could not be accepted.')
    companyCode.value = data.companyCode
    password.value = ''
    repeat.value = ''
  } catch (e) {
    error.value = e.message
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <main class="company-sign-in" @pointermove="tilt" @pointerleave="levelTilt">
    <div class="floor" aria-hidden="true"></div>

    <div class="scene">
      <section class="sign-in-content" aria-labelledby="invite-title">
        <img class="company-logo" src="/hrms-icon.svg?v=3" alt="HRMS Human Resources" width="96" height="96" />

        <div class="sign-in-card">
          <div>
            <h1 id="invite-title">{{ companyCode ? 'You are all set' : 'Set up your admin account' }}</h1>
            <p v-if="!companyCode" class="invite-lead">Set a password to activate your company and sign in as its first administrator.</p>
          </div>

          <template v-if="companyCode">
            <p class="invite-done" role="status">
              Your company is active. Sign in with your invitation email and this company code:
              <strong>{{ companyCode }}</strong>
            </p>
            <router-link class="btn primary sign-in-submit invite-link" :to="{ path: '/login', query: { company: companyCode } }">Sign in</router-link>
          </template>

          <form v-else-if="token" class="auth-form" :aria-busy="busy" @submit.prevent="accept">
            <p v-if="error" class="alert" role="alert">{{ error }}</p>
            <div class="sign-in-fields">
              <div v-for="field in fields" :key="field.id" class="field">
                <label :for="field.id">{{ field.label }}</label>
                <div class="input-icon-wrap has-trailing">
                  <span class="input-icon">
                    <svg viewBox="0 0 24 24" aria-hidden="true">
                      <rect x="5" y="11" width="14" height="9" rx="2" />
                      <path d="M8 11V8a4 4 0 0 1 8 0v3" />
                    </svg>
                  </span>
                  <input :id="field.id" v-model="field.model.value" :type="showPassword ? 'text' : 'password'"
                    :minlength="field.min" maxlength="72" autocomplete="new-password" :disabled="busy" required />
                  <button type="button" class="password-toggle" :aria-pressed="showPassword" :disabled="busy"
                    :aria-label="showPassword ? 'Hide passwords' : 'Show passwords'" @click="showPassword = !showPassword">
                    {{ showPassword ? 'Hide' : 'Show' }}
                  </button>
                </div>
              </div>
            </div>
            <ul class="invite-checks" aria-live="polite">
              <li v-for="check in checks" :key="check.label" :class="{ met: check.met }">
                {{ check.label }}<span class="sr-only">{{ check.met ? ' (done)' : ' (not yet)' }}</span>
              </li>
            </ul>
            <button type="submit" class="btn primary sign-in-submit" :disabled="busy">{{ busy ? 'Setting up…' : 'Accept invitation' }}</button>
          </form>

          <p v-else class="alert" role="alert">Open the invitation link from your email to continue.</p>

          <router-link v-if="!companyCode" class="invite-back" to="/login">Company sign-in</router-link>
        </div>
      </section>
    </div>
  </main>
</template>

<style scoped src="../auth/signIn.css"></style>
<style scoped>
.sign-in-card p { margin: 0; }
.sign-in-card .invite-lead { margin-block-start: 6px; color: var(--text-muted); font-size: 14px; }
.invite-done strong {
  display: block;
  margin-block-start: 12px;
  padding: 12px;
  border: 1px dashed var(--gold-strong);
  border-radius: 10px;
  text-align: center;
  font-size: 20px;
  letter-spacing: .08em;
  overflow-wrap: anywhere;
}
.invite-link { display: grid; place-items: center; text-decoration: none; }
.invite-checks { display: grid; gap: 6px; margin: 0; padding: 0; list-style: none; }
.invite-checks li { display: flex; align-items: center; gap: 9px; color: var(--text-muted); font-size: 13px; }
.invite-checks li::before {
  content: '';
  inline-size: 14px;
  block-size: 14px;
  flex: none;
  border: 1.5px solid var(--sign-in-input-border);
  border-radius: 50%;
}
.invite-checks li.met { color: var(--sign-in-pine); font-weight: 600; }
.invite-checks li.met::before { border-color: var(--sign-in-pine); background: var(--sign-in-pine); box-shadow: inset 0 0 0 3px #fff; }
.invite-back { justify-self: center; color: var(--sign-in-pine); }
.sr-only { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
</style>
