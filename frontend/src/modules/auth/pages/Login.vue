<script setup>
import { onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { login as loginRequest } from '../services/authService'
import { setSession } from '@/shared/auth'
import { errorMessage } from '@/shared/utils'
import { levelTilt, tilt } from '../tilt'

const router = useRouter()
const route = useRoute()
const companyCode = ref(typeof route.query.company === 'string' ? route.query.company.toUpperCase() : 'INITIAL')
const username = ref('')
const password = ref('')
const showPassword = ref(false)
const capsLockOn = ref(false)
const rememberMe = ref(true)
const error = ref('')
const busy = ref(false)

onMounted(() => {
  const saved = localStorage.getItem('hrms_remember_login')
  if (saved) {
    try {
      const parsed = JSON.parse(saved)
      if (typeof parsed.companyCode === 'string' && parsed.companyCode) companyCode.value = parsed.companyCode.toUpperCase()
      if (parsed.username) username.value = parsed.username
    } catch {}
  }
})

function checkCapsLock(e) {
  if (e && typeof e.getModifierState === 'function') {
    capsLockOn.value = e.getModifierState('CapsLock')
  }
}

async function login() {
  busy.value = true
  error.value = ''
  try {
    const code = companyCode.value.trim() || 'INITIAL'
    const user = username.value?.trim() || ''

    if (rememberMe.value) {
      localStorage.setItem('hrms_remember_login', JSON.stringify({ companyCode: code, username: user }))
    } else {
      localStorage.removeItem('hrms_remember_login')
    }

    const data = await loginRequest(code, user, password.value)
    setSession(data.token, data.user)
    router.push('/')
  } catch (e) {
    error.value = errorMessage(e)
  } finally {
    busy.value = false
  }
}


</script>

<template>
  <main class="company-sign-in" @pointermove="tilt" @pointerleave="levelTilt">
    <div class="floor" aria-hidden="true"></div>

    <div class="scene">
      <section class="sign-in-content" aria-labelledby="company-sign-in-title">
        <img class="company-logo" src="/hrms-icon.svg?v=3" alt="HRMS Human Resources" width="96" height="96" />

        <div class="sign-in-card">
          <nav class="sign-in-switch" aria-label="Sign-in type">
            <router-link to="/login" aria-current="page">Company</router-link>
            <router-link to="/platform/login">Platform</router-link>
          </nav>
          <h1 id="company-sign-in-title">Sign in</h1>

        <form class="auth-form" :aria-busy="busy" @submit.prevent="login">
          <p v-if="error" class="alert" role="alert">{{ error }}</p>
          <div class="sign-in-fields">
            <div class="field">
              <label for="company-code">Company code</label>
              <div class="input-icon-wrap">
                <span class="input-icon">
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <rect x="4" y="3" width="16" height="18" rx="2" />
                    <path d="M9 8h2m2 0h2m-6 4h2m2 0h2m-5 9v-4h4v4" />
                  </svg>
                </span>
                <input id="company-code" :value="companyCode" type="text" autocomplete="organization"
                  @input="companyCode = $event.target.value = $event.target.value.toUpperCase()"
                  placeholder="e.g. INITIAL" maxlength="40" required />
              </div>
            </div>

            <div class="field">
              <label for="username">Email or username</label>
              <div class="input-icon-wrap">
                <span class="input-icon">
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <circle cx="12" cy="8" r="4" />
                    <path d="M4 21a8 8 0 0 1 16 0" />
                  </svg>
                </span>
                <input id="username" v-model="username" type="text" autocomplete="username" required />
              </div>
            </div>

            <div class="field">
              <label for="password">Password</label>
              <div class="input-icon-wrap has-trailing">
                <span class="input-icon">
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <rect x="5" y="11" width="14" height="9" rx="2" />
                    <path d="M8 11V8a4 4 0 0 1 8 0v3" />
                  </svg>
                </span>
                <input id="password" v-model="password" :type="showPassword ? 'text' : 'password'"
                  autocomplete="current-password" required @keydown="checkCapsLock" @keyup="checkCapsLock"
                  @blur="capsLockOn = false" />
                <button class="password-toggle" type="button" :aria-pressed="showPassword"
                  :aria-label="showPassword ? 'Hide password' : 'Show password'" @click="showPassword = !showPassword">
                  {{ showPassword ? 'Hide' : 'Show' }}
                </button>
              </div>
              <small v-if="capsLockOn" class="caps-warning" role="status">Caps Lock is on.</small>
            </div>
          </div>

          <div class="sign-in-options">
            <label class="remember-login">
              <input v-model="rememberMe" type="checkbox" />
              Remember company and user
            </label>
            <details class="password-help">
              <summary>Forgot password?</summary>
              <p>Ask your company administrator to reset your password.</p>
            </details>
          </div>

          <button type="submit" class="btn primary sign-in-submit" :disabled="busy">
            {{ busy ? 'Signing in…' : 'Sign in' }}
          </button>
        </form>
        </div>
      </section>
    </div>
  </main>
</template>

<style scoped src="../signIn.css"></style>
