<template>
  <div class="scr-race-summary" :class="{ 'is-blocked': blocked || !behavior }" role="status">
    <strong>{{ blocked ? t('race.noneToPlace') : behavior ? t(`race.aiPreset.${behavior}`) : t('race.behaviorNotChosen') }}</strong>
    <span>{{ t('race.summary.aiReady', { count: aiReady, total: plannedOpponents }) }}</span>
  </div>
  <div class="scr-actions">
    <button v-if="blocked || !behavior" type="button" @click="layout.raceStep = blocked ? 'setup' : 'behavior'">{{ t(blocked ? 'race.fixGeneration' : 'race.chooseBehavior') }}</button>
    <button v-else-if="!running" type="button" class="is-hot" :disabled="!canStart" @click="start">{{ t('race.startEvent') }}</button>
    <button v-if="canPause" type="button" @click="send('pauseManagedAI')">{{ t('race.pauseAll') }}</button>
    <button v-if="canResume" type="button" class="is-hot" @click="send('resumeManagedAI')">{{ t('race.resumeAll') }}</button>
    <button v-if="running" type="button" @click="send('stopManagedAI')">{{ t('race.stopAll') }}</button>
  </div>
</template>
<script setup>
import { useStores } from "../../stores/index.js"
import { useRaceStart } from "../../composables/useRaceStart.js"
const stores = useStores()
const layout = stores.uiLayout.state
const { t } = stores.i18n
const { blocked, aiReady, plannedOpponents, running, canPause, canResume, behavior, canStart, start, send } = useRaceStart(stores)
</script>
