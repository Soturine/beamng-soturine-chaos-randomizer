<template>
  <section class="scr-race-step">
    <div class="scr-form-grid">
      <NumericInput :model-value="race.totalVehicles.value" :label="t('race.totalVehicles')" :min="2" :max="32" @update:model-value="value => race.update('count', value)" />
      <ScrSelect :model-value="options.participationMode" :label="t('race.participation')" :items="participationItems" @update:model-value="value => race.update('participationMode', value)" />
      <ScrSelect class="is-wide" :model-value="options.preset" :label="t('race.preset')" :items="presetItems" @update:model-value="value => race.update('preset', value)" />
    </div>

    <StatusBanner v-if="race.conflict.value" tone="error">{{ t('race.policyConflict') }}</StatusBanner>
    <div class="scr-race-summary" role="status" aria-live="polite">
      <strong>{{ race.configurationSummary.value }}</strong>
      <span v-if="race.generating.value">{{ t('race.generatingSummary', { current: summary.generationReady || 0, total: planned }) }}</span>
      <template v-else-if="current">
        <span>{{ t('race.summary.generated', { count: summary.generationReady || 0, total: planned }) }}</span>
        <span>{{ t('race.summary.drivable', { count: summary.drivable || 0, total: planned }) }}</span>
        <span v-if="summary.failed > 0" class="is-warning">{{ t('race.failedSummary', { count: summary.failed }) }}</span>
      </template>
    </div>
    <div v-if="persistence?.status === 'warning'" class="scr-banner is-warning" role="status">
      <strong>{{ t(`result.${persistence.errorCode || 'lineup_storage_storage'}`) }}</strong>
      <span>{{ t('race.storageMemorySafe') }}</span>
      <button v-if="persistence.recoverable" type="button" :disabled="core.busy" @click="stores.command.send('retryLineupPersistence')">{{ t('race.retryStorage') }}</button>
    </div>

    <CompetitorList v-if="current?.competitors?.length" />

    <div class="scr-actions">
      <button v-if="race.generating.value" type="button" @click="race.cancel">{{ t('race.cancelGeneration') }}</button>
      <template v-else>
        <button type="button" :class="{ 'is-hot': !race.ready.value }" :disabled="race.conflict.value || core.busy" @click="race.generate">{{ t(current ? 'race.regenerate' : 'race.generate') }}</button>
        <button v-if="race.ready.value" type="button" class="is-hot" @click="layout.raceStep = 'formation'">{{ t('race.continueToFormation') }}</button>
      </template>
    </div>

    <details class="scr-card scr-progressive">
      <summary>{{ t('race.advancedOptions') }}</summary>
      <section class="scr-policy-group">
        <label class="scr-field"><span>{{ t('race.episodeSeed') }}</span><input :value="options.episodeSeed" maxlength="64" :placeholder="t('race.seedAutomatic')" @change="race.update('episodeSeed', $event.target.value)" /></label>
        <span v-if="current?.episodeSeed" class="scr-seed-inline">{{ t('race.usedSeed') }} <code>{{ current.episodeSeed }}</code> <button type="button" @click="copySeed">{{ t('race.copySeed') }}</button></span>
        <button type="button" :disabled="race.conflict.value || core.busy || !current?.episodeSeed" @click="race.repeat">{{ t('race.repeatGeneration') }}</button>
      </section>
      <RacePolicyPanel />
      <section class="scr-policy-group">
        <h4>{{ t('race.generationArea') }}</h4>
        <small class="scr-field-help">{{ t('race.generationAreaHelp') }}</small>
        <div class="scr-form-grid">
          <ScrSelect :model-value="options.previewOrigin" :label="t('race.previewOrigin')" :items="originItems" @update:model-value="value => race.update('previewOrigin', value)" />
          <NumericInput :model-value="Number(options.safetyMargin)" :label="t('race.safetyMargin')" :min="0.25" :max="10" :step="0.25" @update:model-value="value => race.update('safetyMargin', value)" />
          <template v-if="options.previewOrigin === 'custom'">
            <NumericInput v-for="axis in ['X', 'Y', 'Z']" :key="axis" :model-value="Number(options[`customPoint${axis}`] || 0)" :label="t(`race.customPoint${axis}`)" @update:model-value="value => race.update(`customPoint${axis}`, value)" />
          </template>
        </div>
      </section>
      <div class="scr-actions">
        <button type="button" @click="stores.command.send('exportChaosLineup')">{{ t('common.export') }}</button>
        <button type="button" @click="stores.command.send('importChaosLineup')">{{ t('common.import') }}</button>
      </div>
    </details>
  </section>
</template>

<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import NumericInput from "../common/NumericInput.vue"
import ScrSelect from "../common/ScrSelect.vue"
import StatusBanner from "../common/StatusBanner.vue"
import RacePolicyPanel from "./RacePolicyPanel.vue"
import CompetitorList from "./CompetitorList.vue"
import { copyText } from "../../services/clipboard.js"
import { RACE_PRESETS } from "../../services/racePolicy.js"
import { PREVIEW_ORIGIN_CODES } from "../../services/raceProtocol.js"
import { useRaceGeneration } from "../../composables/useRaceGeneration.js"

const stores = useStores()
const core = stores.core.state
const layout = stores.uiLayout.state
const { t } = stores.i18n
const race = useRaceGeneration(stores)
const { options, current, summary, plannedOpponents: planned } = race
const persistence = computed(() => current.value?.persistence)
const participationItems = computed(() => [
  { value: "player", label: t("race.player") },
  { value: "spectator", label: t("race.spectator") },
])
// Presets only select a policy; Custom's own policy is never overwritten.
const presetItems = computed(() => RACE_PRESETS.map(value => ({ value, label: t(`race.presetValue.${value}`) })))
const originItems = computed(() => PREVIEW_ORIGIN_CODES
  .map(value => ({ value, label: t(`race.previewOriginValue.${value}`) })))

async function copySeed() {
  const copied = await copyText(current.value?.episodeSeed || "")
  stores.diagnostics.state.status = copied ? "diagnostics_copied" : "diagnostics_copy_failed"
}
</script>
