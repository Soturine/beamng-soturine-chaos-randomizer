<template>
  <div class="scr-thumbnail" :style="fallbackStyle">
    <img v-if="url" :src="url" :alt="t('a11y.thumbnail', { name: entry?.name || '' })" @error="failed = true" />
    <svg v-else viewBox="0 0 64 26" aria-hidden="true"><path d="M4 18v-5c0-2 1-3 3-3.400l9-1.600 7-5.500C24.500 1.300 26 1 28 1h11c2 0 3.500.500 5 1.800L50 8l7 1.400c2.500.500 4 2 4 4.600v4c0 1.200-.800 2-2 2h-3.300a6 6 0 0 0-11.900 0H20.200a6 6 0 0 0-11.900 0H6c-1.200 0-2-.800-2-2Zm10.200-2.500a5 5 0 1 0 0 10 5 5 0 0 0 0-10Zm35.500 0a5 5 0 1 0 0 10 5 5 0 0 0 0-10Z" /></svg>
    <small v-if="entry?.thumbnail?.exact === false">{{ t('garage.nonExact') }}</small>
  </div>
</template>
<script setup>
import { computed, ref } from "vue"
import { useStores } from "../../stores/index.js"
const props = defineProps({ entry: { type: Object, default: null } })
const failed = ref(false)
const { i18n: { t } } = useStores()
const url = computed(() => {
  const id = props.entry?.thumbnail?.kind === "managed" ? String(props.entry.thumbnail.managedId || "") : ""
  return !failed.value && /^[A-Za-z0-9_-]{1,96}$/.test(id) ? `/settings/soturineChaosRandomizer/vehicleDNA/thumbnails/${id}.png` : ""
})
const fallbackStyle = computed(() => {
  const color = props.entry?.thumbnail?.color
  if (!Array.isArray(color) || color.length < 3) return {}
  return { backgroundColor: `rgb(${color.slice(0, 3).map(value => Math.max(0, Math.min(255, Math.round(Number(value) * 255)))).join(",")})` }
})
</script>
