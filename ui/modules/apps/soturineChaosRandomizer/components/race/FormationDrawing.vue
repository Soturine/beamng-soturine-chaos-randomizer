<template>
  <svg class="scr-formation-drawing" :viewBox="drawing.viewBox" aria-hidden="true">
    <path :d="drawing.cars" /><path class="is-origin" :class="{ 'is-outline': !player }" :d="drawing.origin" />
  </svg>
</template>
<script setup>
import { computed } from "vue"
import { formationDrawing } from "../../services/formationLayout.js"
const props = defineProps({ mode: { type: String, required: true }, opponents: { type: Number, default: 3 }, player: Boolean })
const drawing = computed(() => formationDrawing(props.mode, props.opponents))
</script>
