<template>
  <CompactPicker :disabled="!presets.length" @step="step">
    <strong>{{ selected ? t(`race.aiPreset.${selected}`) : t('race.behaviorNotChosen') }}</strong>
    <small v-if="selected">{{ t(`race.aiPresetHelp.${selected}`) }}</small>
  </CompactPicker>
  <button type="button" class="is-hot" :disabled="!selected" @click="layout.raceStep = 'start'">{{ t('race.continueToStart') }}</button>
</template>
<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import CompactPicker from "./CompactPicker.vue"
const stores = useStores()
const layout = stores.uiLayout.state
const { t } = stores.i18n
const options = stores.race.state.aiOptions
const presets = computed(() => stores.race.state.aiDirector?.capabilities?.quickPresets || [])
const selected = computed(() => options.behaviorPreset || "")
function step(delta) {
  const list = presets.value
  const from = list.indexOf(selected.value)
  options.behaviorPreset = list[from < 0 ? 0 : (from + delta + list.length) % list.length]
}
</script>
