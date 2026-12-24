<script setup>
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { levelTilt, tilt } from '@/modules/auth/tilt'

const router = useRouter()
const username = ref('')
const password = ref('')
const showPassword = ref(false)
const capsOn = ref(false)
const remember = ref(false)
const loading = ref(false)
const error = ref('')
const rememberKey = 'hrms_platform_username'

onMounted(() => {
  try {
    username.value = localStorage.getItem(rememberKey) || ''
    remember.value = Boolean(username.value)
  } catch {}
})

function checkCapsLock(event) {
  if (typeof event.getModifierState === 'function') {
    capsOn.value = event.getModifierState('CapsLock')
  }
}

async function signIn() {
  if (loading.value) return
  error.value = ''
  loading.value = true
  try {
    const response = await fetch('/api/platform/auth/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ username: username.value, password: password.value }),
    })
    const data = await response.json().catch(() => ({}))
    if (!response.ok || !data.token) {
      error.value = response.status === 401
        ? 'Username or password is incorrect, or sign-in is temporarily locked.'
        : 'Sign-in is unavailable. Try again shortly.'
      return
    }
    const session = await fetch('/api/platform/session', {
      cache: 'no-store',
      headers: { Authorization: 'Bearer ' + data.token },
    })
    if (!session.ok) {
      error.value = 'Your platform session could not be opened.'
      return
    }
    const { role, controlTower } = await session.json()
    try {
      if (remember.value) localStorage.setItem(rememberKey, username.value)
      else localStorage.removeItem(rememberKey)
    } catch {}
    sessionStorage.setItem('hrms_platform_token', data.token)
    await router.replace(role === 'SECURITY_ADMINISTRATOR' ? '/platform/access'
      : controlTower ? '/platform/control-tower' : '/platform/companies')
  } catch {
    error.value = 'Could not connect to the platform. Try again.'
  } finally {
    password.value = ''
    showPassword.value = false
    capsOn.value = false
    loading.value = false
  }
}
</script>

<template>
  <main class="company-sign-in" @pointermove="tilt" @pointerleave="levelTilt">
    <div class="floor" aria-hidden="true"></div>

    <div class="scene">
      <section class="sign-in-content" aria-labelledby="platform-sign-in-title">
        <img class="company-logo" src="/hrms-icon.svg?v=3" alt="HRMS Human Resources" width="96" height="96" />

        <div class="sign-in-card">
          <nav class="sign-in-switch" aria-label="Sign-in type">
            <router-link to="/login">Company</router-link>
            <router-link to="/platform/login" aria-current="page">Platform</router-link>
          </nav>
          <h1 id="platform-sign-in-title">Sign in</h1>

          <form class="auth-form" :aria-busy="loading" @submit.prevent="signIn">
            <p v-if="error" class="alert" role="alert">{{ error }}</p>
            <div class="sign-in-fields">
              <div class="field">
                <label for="owner-username">Username</label>
                <div class="input-icon-wrap">
                <span class="input-icon">
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <circle cx="12" cy="8" r="4" />
                    <path d="M4 21a8 8 0 0 1 16 0" />
                  </svg>
                </span>
                  <input id="owner-username" v-model.trim="username" type="text" autocomplete="username"
                    autocapitalize="none" spellcheck="false" maxlength="80" :disabled="loading" required />
                </div>
              </div>

              <div class="field">
                <label for="owner-password">Password</label>
                <div class="input-icon-wrap has-trailing">
                <span class="input-icon">
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <rect x="5" y="11" width="14" height="9" rx="2" />
                    <path d="M8 11V8a4 4 0 0 1 8 0v3" />
                  </svg>
                </span>
                  <input id="owner-password" v-model="password" :type="showPassword ? 'text' : 'password'"
                    autocomplete="current-password" maxlength="72" :disabled="loading" required
                    @keydown="checkCapsLock" @keyup="checkCapsLock" @blur="capsOn = false" />
                  <button type="button" class="password-toggle" :aria-pressed="showPassword" :disabled="loading"
                    :aria-label="showPassword ? 'Hide password' : 'Show password'" @click="showPassword = !showPassword">
                    {{ showPassword ? 'Hide' : 'Show' }}
                  </button>
                </div>
                <small v-if="capsOn" class="caps-warning" role="status">Caps Lock is on.</small>
              </div>
            </div>

            <div class="sign-in-options">
              <label class="remember-login">
                <input v-model="remember" type="checkbox" :disabled="loading" />
                Remember my username
              </label>
            </div>

            <button type="submit" class="btn primary sign-in-submit" :disabled="loading">
              {{ loading ? 'Signing in…' : 'Sign in' }}
            </button>
          </form>
        </div>
      </section>
    </div>
  </main>
</template>

<style scoped src="../auth/signIn.css"></style>
