<template>
  <section class="scr-race-step">
    <FormationPicker :model-value="options.mode" :opponents="formation.opponents.value" :player="formation.playerParticipates.value" @update:model-value="formation.choose" />

    <div class="scr-race-summary" :class="{ 'is-blocked': blocked }" role="status" aria-live="polite">
      <strong v-if="placementActive">{{ t('race.placementProgress', { completed: Number(run.completed || 0), requested: Number(run.requested || run.total || 0) }) }}</strong>
      <strong v-else-if="blocked">{{ t('race.noneToPlace') }}</strong>
      <strong v-else>{{ t('race.summary.positioned', { count: formation.positioned.value, total: readyToPlace }) }}</strong>
      <span v-if="previewLabel">{{ previewLabel }}</span>
      <template v-if="!placementActive">
        <span v-if="lastResult?.failed > 0" class="is-warning">{{ t('race.summary.placementFailed', { count: lastResult.failed }) }}</span>
        <span v-for="reason in failureReasons" :key="reason">{{ reason }}</span>
      </template>
      <button v-if="blocked" type="button" @click="layout.raceStep = 'setup'">{{ t('race.fixGeneration') }}</button>
    </div>

    <div class="scr-actions">
      <button type="button" :aria-pressed="previewActive" :disabled="!formation.canPreview.value" @click="formation.togglePreview">{{ t(previewActive ? 'race.hidePreview' : 'race.showPreview') }}</button>
      <button v-if="placementActive" type="button" @click="formation.cancel">{{ t('race.cancelPlacement') }}</button>
      <button v-else type="button" :class="{ 'is-hot': !formation.allPositioned.value }" :disabled="!canPlace" @click="formation.place('all')">{{ t('race.placeAll') }}</button>
      <button v-if="formation.positioned.value > 0 && !placementActive" type="button" :class="{ 'is-hot': formation.allPositioned.value }" @click="layout.raceStep = 'behavior'">{{ t('race.continueToBehavior') }}</button>
    </div>

    <details class="scr-card scr-progressive">
      <summary>{{ t('race.advancedOptions') }}</summary>
      <div class="scr-form-grid">
        <ScrSelect v-model="options.formationOrigin" :label="t('race.formationOrigin')" :items="originItems" @change="changed('formationOrigin', options.formationOrigin)" />
        <ScrSelect v-model="options.headingMode" :label="t('race.headingMode')" :items="headingItems" @change="changed('headingMode', options.headingMode)" />
        <small class="scr-field-help is-wide">{{ t(`race.formationOriginHelp.${options.formationOrigin || 'automatic'}`) }}</small>
        <ScrSelect v-model="options.spacingMode" :label="t('race.spacingMode')" :items="spacingItems" @change="changed('spacingMode', options.spacingMode)" />
        <NumericInput v-model="options.safetyMargin" :label="t('race.safetyMargin')" :min="0" :max="10" :step="0.25" @update:model-value="value => changed('safetyMargin', value, true)" />
        <template v-if="options.spacingMode === 'manual'">
          <NumericInput v-model="options.longitudinalSpacing" :label="t('race.longitudinal')" :min="2" :max="50" :step="0.5" @update:model-value="value => changed('longitudinalSpacing', value, true)" />
          <NumericInput v-model="options.lateralSpacing" :label="t('race.lateral')" :min="1" :max="25" :step="0.5" @update:model-value="value => changed('lateralSpacing', value, true)" />
        </template>
        <template v-if="options.formationOrigin === 'custom'">
          <NumericInput v-for="axis in ['X', 'Y', 'Z']" :key="axis" v-model="options[`customPoint${axis}`]" :label="t(`race.customPoint${axis}`)" @update:model-value="() => changed(null, null, true)" />
        </template>
      </div>
      <div class="scr-actions">
        <button type="button" :disabled="!canPlace" @click="formation.place('one')">{{ t('race.placeOne') }}</button>
        <button type="button" :disabled="!canPlace" @click="formation.place('next')">{{ t('race.placeNext') }}</button>
      </div>
      <ManagedVehicleControls />
      <details v-if="previewSlots.length" class="scr-technical-details">
        <summary>{{ t('race.previewCoordinates') }}</summary>
        <div class="scr-tech-grid">
          <span v-if="preview?.state"><code>{{ preview.state }}</code></span>
          <span v-for="item in previewSlots" :key="item.slotId || item.slot"><code>{{ item.slotId || item.slot }}</code>: {{ coordinates(item.transform?.position) }}</span>
        </div>
      </details>
    </details>
  </section>
</template>

<script setup>
import { computed } from "vue"
import { useStores } from "../../stores/index.js"
import NumericInput from "../common/NumericInput.vue"
import ScrSelect from "../common/ScrSelect.vue"
import FormationPicker from "./FormationPicker.vue"
import ManagedVehicleControls from "./ManagedVehicleControls.vue"
import { FORMATION_ORIGIN_CODES, failureLabels, PLACEMENT_HEADING_MODE_CODES, previewFailed, previewStatusKey, SPACING_MODE_CODES } from "../../services/raceProtocol.js"
import { normalizePreviewSlots } from "../../services/stateNormalizer.js"
import { useFormation } from "../../composables/useFormation.js"

const stores = useStores()
const layout = stores.uiLayout.state
const { t, resultLabel } = stores.i18n
const formation = useFormation(stores)
const { options, run, placementActive, readyToPlace, previewActive, canPlace, changed } = formation
const blocked = computed(() => readyToPlace.value === 0 && !placementActive.value)
const lastResult = computed(() => formation.director.value.lastResult)
const failureReasons = computed(() => failureLabels(lastResult.value?.failures, resultLabel))
const preview = computed(() => stores.race.state.racePreview || null)
const previewLabel = computed(() => {
  if (!previewActive.value) return ""
  if (previewFailed(preview.value)) return t(previewStatusKey(preview.value))
  return t(preview.value?.quality === "estimated" ? "race.previewActiveEstimated" : "race.previewActive")
})
const previewSlots = computed(() => normalizePreviewSlots(preview.value?.slots).filter(item => Number(item.slot) > 0))
const originItems = computed(() => FORMATION_ORIGIN_CODES.map(value => ({ value, label: t(`race.formationOriginValue.${value}`) })))
const spacingItems = computed(() => SPACING_MODE_CODES.map(value => ({ value, label: t(value === "automatic" ? "race.automatic" : "race.manual") })))
const headingItems = computed(() => PLACEMENT_HEADING_MODE_CODES.map(value => ({
  value, label: t(`race.heading${value[0].toUpperCase()}${value.slice(1)}`),
})))
const coordinates = position => [position?.x, position?.y, position?.z].map(value => Number(value || 0).toFixed(1)).join(", ")
</script>
