<template>
  <details class="scr-card scr-progressive scr-section" :open="open">
    <summary bng-nav-item><strong>{{ title }}</strong><small v-if="summary">{{ summary }}</small></summary>
    <div class="scr-section-body"><slot /></div>
  </details>
</template>
<script setup>defineProps({ title: { type: String, required: true }, summary: { type: String, default: "" }, open: Boolean })</script>
