<template>
  <article class="scr-dna-card" :class="{ 'is-selected': selected }" bng-nav-item>
    <button type="button" class="scr-card-main" :aria-label="`${title} — ${t('common.details')}`" @click="$emit('select', entry)">
      <ThumbnailViewer :entry="entry" />
      <strong>{{ title }}</strong><small>{{ summary }}</small>
    </button>
    <button type="button" class="scr-star is-icon" :class="{ 'is-on': entry.favorite === true }" :aria-label="t('garage.favorite')" :title="t('garage.favorite')" :aria-pressed="entry.favorite === true" :disabled="busy" @click="$emit('favorite', entry)">★</button>
    <button type="button" class="scr-use" :disabled="busy" @click="$emit('use', entry)">{{ t('garage.use') }}</button>
  </article>
</template>
<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import { vehicleDisplayName, vehicleSummary } from "../../services/humanLabels.js"
import ThumbnailViewer from "./ThumbnailViewer.vue"
const props = defineProps({ entry: { type: Object, required: true }, selected: Boolean, busy: Boolean })
defineEmits(["select", "use", "favorite"])
const { i18n: { t } } = useStores()
const title = computed(() => vehicleDisplayName(props.entry, t))
const summary = computed(() => vehicleSummary(props.entry, t))
</script>
