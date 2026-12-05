<script setup>
defineProps({
  nodes: { type: Array, required: true },
  searching: Boolean,
})
</script>

<template>
  <ul class="permission-tree">
    <li v-for="node in nodes" :key="node.key">
      <details v-if="node.children" :open="searching || node.initiallyOpen">
        <summary>{{ node.title }}</summary>
        <div v-if="$slots['module-actions']" class="permission-module-actions">
          <slot name="module-actions" :module="node" />
        </div>
        <PermissionTree :nodes="node.children" :searching="searching">
          <template #actions="{ page }"><slot name="actions" :page="page" /></template>
        </PermissionTree>
      </details>
      <section v-else class="permission-page" :aria-label="node.title">
        <h3>{{ node.title }}</h3>
        <slot name="actions" :page="node" />
      </section>
    </li>
  </ul>
</template>

<style scoped>
.permission-tree { display: grid; gap: 8px; margin: 0; padding: 0; list-style: none; min-inline-size: 0; }
.permission-tree > li { min-inline-size: 0; }
.permission-tree details { border: 1px solid var(--border); border-radius: var(--radius-sm); }
.permission-tree summary {
  padding: 10px 12px; color: var(--primary); font-weight: 650; cursor: pointer;
  background: var(--table-head-bg); border-radius: inherit;
}
.permission-module-actions { display: flex; justify-content: flex-end; padding: 8px 10px 0; }
.permission-tree details > .permission-tree {
  margin: 8px 10px 10px 14px; padding-inline-start: 12px; border-inline-start: 1px solid var(--primary-tint-2);
}
.permission-page { padding: 10px 12px; border: 1px solid var(--border); border-radius: var(--radius-sm); }
.permission-page h3 { margin: 0 0 8px; font-size: .9rem; }
@media (width < 768px) {
  .permission-tree details > .permission-tree { margin-inline: 6px; padding-inline-start: 7px; }
  .permission-page { padding-inline: 8px; }
}
</style>
