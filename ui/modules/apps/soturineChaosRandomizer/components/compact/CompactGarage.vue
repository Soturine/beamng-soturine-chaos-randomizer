<template>
  <div v-if="!entries.length" class="scr-race-summary"><span>{{ t('garage.emptySaved') }}</span></div>
  <template v-else>
    <CompactPicker :disabled="entries.length < 2" @step="step">
      <ThumbnailViewer :key="current.id" :entry="current" />
      <strong>{{ nameOf(current) }}</strong>
      <small>{{ index + 1 }} / {{ entries.length }}</small>
    </CompactPicker>
    <button type="button" class="is-hot" :disabled="core.busy" @click="restore(current)">{{ t('garage.use') }}</button>
  </template>
  <button type="button" :disabled="core.busy" @click="stores.command.send('saveVehicleDNA', [DEFAULT_SAVED_NAME])">{{ t('garage.saveCurrent') }}</button>
</template>
<script setup>
import { computed, ref } from "vue"
import { useStores } from "../../stores/index.js"
import { DEFAULT_SAVED_NAME } from "../../services/humanLabels.js"
import { useGarage } from "../../composables/useGarage.js"
import ThumbnailViewer from "../garage/ThumbnailViewer.vue"
import CompactPicker from "./CompactPicker.vue"
const stores = useStores()
const core = stores.core.state
const { t } = stores.i18n
const { entries, nameOf, restore } = useGarage(stores)
const chosen = ref(0)
const index = computed(() => Math.min(chosen.value, Math.max(0, entries.value.length - 1)))
const current = computed(() => entries.value[index.value])
const step = delta => { chosen.value = (index.value + delta + entries.value.length) % entries.value.length }
</script>
