<template>
  <CompactPicker :disabled="race.generating.value" @step="count">
    <strong>{{ race.configurationSummary.value }}</strong>
    <small v-if="race.generating.value">{{ t('race.generatingSummary', { current: summary.generationReady || 0, total: planned }) }}</small>
    <small v-else-if="race.current.value">{{ t('race.summary.generated', { count: summary.generationReady || 0, total: planned }) }}<template v-if="summary.failed > 0">, {{ t('race.failedSummary', { count: summary.failed }) }}</template></small>
  </CompactPicker>
  <div class="scr-actions">
    <button v-if="race.generating.value" type="button" @click="race.cancel">{{ t('race.cancelGeneration') }}</button>
    <template v-else>
      <button type="button" :class="{ 'is-hot': !race.ready.value }" :disabled="race.conflict.value || core.busy" @click="race.generate">{{ t(race.current.value ? 'race.regenerate' : 'race.generate') }}</button>
      <button v-if="race.ready.value" type="button" class="is-hot" @click="layout.raceStep = 'formation'">{{ t('common.next') }}</button>
    </template>
  </div>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import { useRaceGeneration } from "../../composables/useRaceGeneration.js"
import CompactPicker from "./CompactPicker.vue"
const stores = useStores()
const core = stores.core.state
const layout = stores.uiLayout.state
const { t } = stores.i18n
const race = useRaceGeneration(stores)
const { summary, plannedOpponents: planned } = race
const count = delta => race.update("count", Math.max(2, Math.min(32, race.totalVehicles.value + delta)))
</script>
