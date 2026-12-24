<template>
  <CompactPicker :disabled="formation.placementActive.value" @step="step">
    <FormationDrawing :mode="formation.options.mode" :opponents="formation.opponents.value" :player="formation.playerParticipates.value" />
    <strong>{{ t(`race.formationValue.${formation.options.mode}`) }}</strong>
    <small>{{ formation.placementActive.value
      ? t('race.placementProgress', { completed: Number(formation.run.value.completed || 0), requested: Number(formation.run.value.requested || formation.run.value.total || 0) })
      : formation.readyToPlace.value ? t('race.summary.positioned', { count: formation.positioned.value, total: formation.readyToPlace.value }) : t('race.noneToPlace') }}</small>
  </CompactPicker>
  <div class="scr-actions">
    <button type="button" :aria-pressed="formation.previewActive.value" :disabled="!formation.canPreview.value" @click="formation.togglePreview">{{ t(formation.previewActive.value ? 'race.hidePreview' : 'race.showPreview') }}</button>
    <button v-if="formation.placementActive.value" type="button" @click="formation.cancel">{{ t('race.cancelPlacement') }}</button>
    <button v-else type="button" :class="{ 'is-hot': !formation.allPositioned.value }" :disabled="!formation.canPlace.value" @click="formation.place('all')">{{ t('race.placeAll') }}</button>
    <button v-if="formation.allPositioned.value" type="button" class="is-hot" @click="layout.raceStep = 'behavior'">{{ t('common.next') }}</button>
  </div>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import { useFormation } from "../../composables/useFormation.js"
import { RACE_FORMATION_CODES } from "../../services/raceProtocol.js"
import FormationDrawing from "../race/FormationDrawing.vue"
import CompactPicker from "./CompactPicker.vue"
const stores = useStores()
const layout = stores.uiLayout.state
const { t } = stores.i18n
const formation = useFormation(stores)
const step = delta => {
  const total = RACE_FORMATION_CODES.length
  formation.choose(RACE_FORMATION_CODES[(RACE_FORMATION_CODES.indexOf(formation.options.mode) + delta + total) % total])
}
</script>
