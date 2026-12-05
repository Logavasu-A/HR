<script setup>
import { computed, nextTick, ref, useId } from 'vue'

defineOptions({ inheritAttrs: false })
const props = defineProps({
  type: { type: String, default: 'date' },
  min: { type: String, default: '' },
  max: { type: String, default: '' },
  disabled: Boolean,
  readonly: Boolean,
})
const value = defineModel({ default: '' })
const pickerId = useId()
const panel = ref(null)
const trigger = ref(null)
const visible = ref(false)
const viewed = ref(new Date())
const focusedDay = ref('')
const monthLabel = new Intl.DateTimeFormat('en', { month: 'long', year: 'numeric' })
const dayLabel = new Intl.DateTimeFormat('en', { dateStyle: 'full' })
const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

function dateKey(date) {
  return [String(date.getFullYear()).padStart(4, '0'), String(date.getMonth() + 1).padStart(2, '0'),
    String(date.getDate()).padStart(2, '0')].join('-')
}

const selected = computed(() => String(value.value || '').split('T')[0])
const today = computed(() => dateKey(new Date()))
const allowed = key => (!props.min || key >= props.min.split('T')[0])
  && (!props.max || key <= props.max.split('T')[0])
const days = computed(() => {
  const year = viewed.value.getFullYear()
  const month = viewed.value.getMonth()
  const weekday = new Date(year, month, 1).getDay()
  return Array.from({ length: 42 }, (_, index) => {
    const date = new Date(year, month, index - weekday + 1)
    return { date, key: dateKey(date), outside: date.getMonth() !== month }
  })
})

function focusDay() {
  panel.value?.querySelector(`[data-day="${focusedDay.value}"]`)?.focus()
}

async function prepare(event) {
  if (event.newState !== 'open') return
  const key = selected.value || today.value
  viewed.value = new Date(key + 'T12:00:00')
  focusedDay.value = key
  await nextTick()
  focusDay()
}

function moveMonth(delta) {
  viewed.value = new Date(viewed.value.getFullYear(), viewed.value.getMonth() + delta, 1)
  focusedDay.value = dateKey(viewed.value)
}

async function moveDay(event, day) {
  const offset = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 }[event.key]
  if (!offset) return
  event.preventDefault()
  const date = new Date(day.date)
  date.setDate(date.getDate() + offset)
  viewed.value = date
  focusedDay.value = dateKey(date)
  await nextTick()
  focusDay()
}

function choose(key) {
  if (key && !allowed(key)) return
  const time = String(value.value || '').split('T')[1] || '00:00'
  value.value = key && props.type === 'datetime-local' ? `${key}T${time}` : key
  panel.value.hidePopover()
  trigger.value.focus()
}
</script>

<template>
  <span class="date-picker">
    <input v-bind="$attrs" :type="type" :value="value" :min="min || undefined" :max="max || undefined"
      :disabled="disabled" :readonly="readonly" @input="value = $event.target.value"
      @keydown.alt.down.prevent="trigger?.click()" />
    <button :id="pickerId + '-trigger'" ref="trigger" type="button" class="input-trailing-btn"
      :popovertarget="pickerId" :aria-expanded="visible" aria-haspopup="dialog" aria-label="Choose date"
      :disabled="disabled || readonly">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true">
        <rect x="3" y="5" width="18" height="16" rx="2" /><path d="M7 3v4m10-4v4M3 10h18" />
      </svg>
    </button>
    <div :id="pickerId" ref="panel" class="calendar" popover="auto" role="dialog" aria-label="Choose date"
      @beforetoggle="prepare" @toggle="visible = $event.newState === 'open'">
      <div class="calendar-bar">
        <button type="button" aria-label="Previous month" @click="moveMonth(-1)">‹</button>
        <strong aria-live="polite">{{ monthLabel.format(viewed) }}</strong>
        <button type="button" aria-label="Next month" @click="moveMonth(1)">›</button>
      </div>
      <div class="calendar-days">
        <span v-for="day in weekdays" :key="day" aria-hidden="true">{{ day }}</span>
        <button v-for="day in days" :key="day.key" type="button" :data-day="day.key"
          :aria-label="dayLabel.format(day.date)" :aria-pressed="day.key === selected"
          :aria-current="day.key === today ? 'date' : undefined" :aria-disabled="!allowed(day.key)"
          :tabindex="day.key === focusedDay ? 0 : -1" :class="{ outside: day.outside }"
          @focus="focusedDay = day.key" @keydown="moveDay($event, day)" @click="choose(day.key)">
          {{ day.date.getDate() }}
        </button>
      </div>
      <div class="calendar-bar">
        <button type="button" @click="choose('')">Clear</button>
        <button type="button" :disabled="!allowed(today)" @click="choose(today)">Today</button>
      </div>
    </div>
  </span>
</template>

<style scoped>
.date-picker { display: block; position: relative; min-inline-size: 0; }
.date-picker input { padding-inline-end: 2.5rem; }
.date-picker input::-webkit-calendar-picker-indicator { display: none; }
.date-picker > button { color: var(--primary); }
.calendar {
  position-area: block-end span-inline-start;
  position-try-fallbacks: flip-inline;
  justify-self: end;
  inline-size: min(19rem, calc(100vw - 16px));
  max-block-size: 100%;
  margin: 4px 0;
  padding: 8px;
  overflow: auto;
  border: 1px solid var(--border-strong);
  border-radius: var(--radius-sm);
  background: var(--card-bg);
  color: var(--text);
  box-shadow: var(--shadow-menu);
}
.calendar-bar { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.calendar-days { display: grid; grid-template-columns: repeat(7, minmax(0, 1fr)); gap: 2px; margin-block: 4px; text-align: center; }
.calendar-days span { color: var(--text-muted); font-size: 0.75rem; }
.calendar button { min-block-size: 2rem; padding: 4px; border: 0; border-radius: 5px; background: transparent; color: var(--primary); font: inherit; cursor: pointer; }
.calendar-bar button { padding-inline: 9px; font-weight: 600; }
.calendar button:hover { background: var(--primary-tint); }
.calendar button.outside { color: var(--text-muted); }
.calendar button[aria-current="date"] { box-shadow: inset 0 0 0 1px var(--primary); }
.calendar button[aria-pressed="true"] { background: var(--primary); color: var(--card-bg); }
.calendar button[aria-disabled="true"], .calendar button:disabled { opacity: 0.55; cursor: default; }
</style>
