<script setup>
defineProps({
  title: { type: String, required: true },
  subtitle: { type: String, default: '' },
})
</script>

<template>
  <header class="platform-page-header">
    <div class="platform-page-copy">
      <p class="eyebrow">Platform console</p>
      <h1>{{ title }}</h1>
      <p v-if="subtitle" class="subtitle">{{ subtitle }}</p>
    </div>
    <div v-if="$slots.default || $slots.back" class="platform-page-actions">
      <slot name="back" />
      <slot />
    </div>
  </header>
</template>

<style scoped>
/* The same banner the company dashboard uses. */
.platform-page-header {
  position: relative; overflow: hidden; display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between;
  gap: var(--space-16) var(--space-24); min-width: 0; margin-bottom: var(--space-16); padding: clamp(18px, 3vw, 28px);
  border-radius: 20px; color: var(--sb-text);
  background: linear-gradient(120deg, var(--sb-bg-start), var(--sb-bg-mid) 60%, var(--sb-bg-end));
  box-shadow: 0 18px 34px -18px rgb(3 26 23 / 60%);
}
.platform-page-header::after {
  content: ''; position: absolute; inline-size: 22rem; block-size: 22rem; inset: -13rem 10% auto auto; border-radius: 50%;
  background: radial-gradient(circle, rgb(242 203 124 / 34%), transparent 68%); pointer-events: none;
}
.platform-page-header > * { position: relative; z-index: 1; }
.platform-page-copy { flex: 1 1 19rem; min-width: 0; }
.platform-page-copy h1 { margin: 2px 0 0; color: inherit; font-family: var(--font-title); font-size: var(--platform-title-size); letter-spacing: -.02em; line-height: 1.15; overflow-wrap: anywhere; }
.platform-page-copy h1::after { display: none; }
.eyebrow { margin: 0; color: var(--gold-on-dark); font-size: 12px; font-weight: 700; letter-spacing: .1em; text-transform: uppercase; }
.subtitle { margin: 6px 0 0; opacity: .85; font-size: var(--platform-body-size); }
.platform-page-actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-8); min-width: 0; }
.platform-page-actions :deep(.btn), .platform-page-actions :deep(a) {
  display: inline-flex; align-items: center; min-height: var(--platform-control-default); padding-inline: 16px;
  border: 1px solid var(--gold-border-on-dark); border-radius: 999px; background: rgb(255 255 255 / 7%);
  color: var(--sb-text); font-weight: 600; text-decoration: none;
}
.platform-page-actions :deep(.btn:hover:not(:disabled)), .platform-page-actions :deep(a:hover) { background: rgb(255 255 255 / 16%); }
.platform-page-actions :deep(.btn.primary), .platform-page-actions :deep(.btn.primary:hover:not(:disabled)) {
  border-color: var(--gold-on-dark); background: var(--gold-on-dark); color: var(--sb-badge-text);
}
.platform-page-actions :deep(.btn:disabled) { opacity: .55; }
.platform-page-actions :deep(:focus-visible) { outline: 2px solid var(--gold-on-dark); outline-offset: 2px; }
</style>
